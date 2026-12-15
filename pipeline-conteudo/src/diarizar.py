"""Diarização (quem fala quando) com pyannote speaker-diarization-community-1.

Para cada vídeo com classe=="fala":
  - roda o pyannote → trechos por voz (SPEAKER_00, SPEAKER_01, ...);
  - junta transcrição + diarização: cada palavra recebe o falante cujo trecho mais
    se sobrepõe no tempo; palavras seguidas do mesmo falante viram um segmento;
  - salva os embeddings de voz (resumo numérico de cada voz) LOCALMENTE — biometria,
    nunca vai ao banco nem ao git (saida/ e perfis_de_voz/ ficam fora do git).

Saída por vídeo em saida/<video_id>/:
  - diarizacao.json  : trechos por voz + duração falada por voz + embeddings
  - segmentos.json   : segmentos finais (inicio_s, fim_s, texto, rotulo)

Incremental: pula vídeo que já tem diarizacao.json.

Uso: .venv/bin/python src/diarizar.py [video_id ...]
"""
from __future__ import annotations

import json
import sys
import time
import warnings
from pathlib import Path

import numpy as np
import torch

from comum import AUDIO, MODELO_PYANNOTE, SAIDA, TAXA, carregar_audio_16k

warnings.filterwarnings("ignore")


def carregar_pipeline():
    from pyannote.audio import Pipeline
    pipe = Pipeline.from_pretrained(MODELO_PYANNOTE)
    dev = "cpu"
    if torch.backends.mps.is_available():
        try:
            pipe.to(torch.device("mps"))
            dev = "mps"
        except Exception:
            pipe.to(torch.device("cpu"))
    return pipe, dev


def _falante_da_palavra(w_ini: float, w_fim: float, turnos: list[dict]) -> str | None:
    """Falante cujo trecho tem maior sobreposição temporal com a palavra."""
    melhor, melhor_ov = None, 0.0
    for t in turnos:
        ov = max(0.0, min(w_fim, t["fim_s"]) - max(w_ini, t["inicio_s"]))
        if ov > melhor_ov:
            melhor_ov, melhor = ov, t["rotulo"]
    return melhor


def _agrupar(palavras_rotuladas: list[dict]) -> list[dict]:
    """Palavras seguidas do mesmo falante viram um segmento."""
    segs: list[dict] = []
    for p in palavras_rotuladas:
        if segs and segs[-1]["rotulo"] == p["rotulo"]:
            segs[-1]["fim_s"] = p["fim_s"]
            segs[-1]["texto"] += (" " + p["palavra"])
        else:
            segs.append({"inicio_s": p["inicio_s"], "fim_s": p["fim_s"],
                         "texto": p["palavra"], "rotulo": p["rotulo"]})
    for s in segs:
        s["texto"] = s["texto"].strip()
        s["inicio_s"] = round(s["inicio_s"], 2)
        s["fim_s"] = round(s["fim_s"], 2)
    return segs


def diarizar_um(pipe, dev: str, vid: str) -> dict:
    destino = SAIDA / vid
    if (destino / "diarizacao.json").exists():
        return {"video_id": vid, "status": "ja_feito"}
    tj = json.loads((destino / "transcricao.json").read_text())
    if tj["classe"] != "fala":
        return {"video_id": vid, "status": "pulado", "classe": tj["classe"]}

    audio = carregar_audio_16k(AUDIO / f"{vid}.mp4")
    wav = torch.from_numpy(audio.copy()).unsqueeze(0)
    t0 = time.time()
    out = pipe({"waveform": wav, "sample_rate": TAXA}, return_embeddings=True)
    t_diar = time.time() - t0
    # community-1 devolve um DiarizeOutput: .speaker_diarization (Annotation) e
    # .speaker_embeddings (ndarray [n_vozes, 256], alinhado a diar.labels()).
    diar = out.speaker_diarization
    emb = getattr(out, "speaker_embeddings", None)

    turnos = [{"inicio_s": round(s.start, 2), "fim_s": round(s.end, 2), "rotulo": lab}
              for s, _, lab in diar.itertracks(yield_label=True)]
    labels = list(diar.labels())
    dur_por_voz = {lab: round(sum(t["fim_s"] - t["inicio_s"]
                                  for t in turnos if t["rotulo"] == lab), 2)
                   for lab in labels}
    embeddings = {}
    if emb is not None:
        arr = np.asarray(emb)
        for i, lab in enumerate(labels):
            if i < len(arr) and not np.any(np.isnan(arr[i])):
                embeddings[lab] = [round(float(x), 6) for x in arr[i]]

    # junta transcrição (palavras confiáveis) + diarização
    conf_idx = tj.get("segmentos_confiaveis_ordem", [])
    palavras = []
    for i in conf_idx:
        for w in tj["segmentos"][i]["palavras"]:
            rot = _falante_da_palavra(w["inicio_s"], w["fim_s"], turnos) or (labels[0] if labels else "SPEAKER_00")
            palavras.append({**w, "rotulo": rot})
    segmentos = _agrupar(palavras)

    (destino / "diarizacao.json").write_text(json.dumps({
        "video_id": vid, "modelo": MODELO_PYANNOTE, "device": dev,
        "segundos_diarizacao": round(t_diar, 1),
        "n_vozes": len(labels), "duracao_por_voz": dur_por_voz,
        "turnos": turnos, "embeddings": embeddings,
    }, ensure_ascii=False, indent=2))
    (destino / "segmentos.json").write_text(json.dumps({
        "video_id": vid, "segmentos": segmentos,
    }, ensure_ascii=False, indent=2))

    return {"video_id": vid, "status": "ok", "n_vozes": len(labels),
            "t_diar": round(t_diar, 1), "dur_por_voz": dur_por_voz,
            "tem_emb": bool(embeddings)}


def main() -> None:
    ids = sys.argv[1:] or sorted(p.name for p in SAIDA.iterdir()
                                 if p.is_dir() and not p.name.startswith("._"))
    pipe, dev = carregar_pipeline()
    print(f"pipeline carregado em {dev}", flush=True)
    for vid in ids:
        try:
            r = diarizar_um(pipe, dev, vid)
            if r["status"] == "ok":
                print(f"  {vid:>18}  {r['n_vozes']} voz(es)  diar {r['t_diar']}s  "
                      f"emb={'sim' if r['tem_emb'] else 'NAO'}  {r['dur_por_voz']}", flush=True)
            else:
                print(f"  {vid:>18}  {r['status']} {r.get('classe','')}", flush=True)
        except Exception as e:  # noqa: BLE001
            print(f"  {vid:>18}  FALHA: {type(e).__name__}: {str(e)[:200]}", flush=True)


if __name__ == "__main__":
    main()
