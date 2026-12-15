"""Transcreve os Reels baixados com mlx-whisper large-v3 (português, tempo por palavra).

Marca `so_musica`/`sem_fala` em vez de gravar texto alucinado (o Whisper inventa frases
em trechos só com música ou silêncio). Saída por vídeo em saida/<video_id>/:
  - transcricao.json : segmentos (inicio_s, fim_s, texto, palavras, no_speech_prob, avg_logprob)
  - transcricao.md   : leitura humana
  - metadados.json   : modelo, versão, classe, tempos, confiança

Incremental: pula o vídeo que já tem metadados.json.

Uso: .venv/bin/python src/transcrever.py [video_id ...]   (sem argumento = todos de audio/)
"""
from __future__ import annotations

import json
import sys
import time
from pathlib import Path

import mlx_whisper

from comum import AUDIO, IDIOMA, MODELO_WHISPER, SAIDA, carregar_audio_16k

# Alucinações comuns do Whisper em pt sobre música/silêncio — se um segmento for só isto
# (e vier com baixa confiança), tratamos como não-fala.
LIXO = (
    "legendas pela comunidade amara.org", "amara.org", "inscreva-se no canal",
    "obrigado por assistir", "obrigado pela audiência", "legendado por",
    "subscribe", "tchau tchau", "♪", "🎶", "🎵",
    # Créditos de legenda que o Whisper "inventa" sobre música/silêncio:
    "transcrição", "transcription", "legendas", "legendado", "subtitles",
    "pedro negri",
)

# Limiares para separar fala de música/silêncio (ajustáveis no piloto).
NO_SPEECH_MAX = 0.6     # acima disto o modelo acha que o trecho não tem fala
LOGPROB_MIN = -1.0      # abaixo disto a transcrição é pouco confiável
FRACAO_FALA_MIN = 0.10  # fala confiável precisa cobrir ao menos 10% do áudio


def _eh_lixo(texto: str) -> bool:
    t = texto.strip().lower()
    return any(j in t for j in LIXO) and len(t) < 60


def classificar(segmentos: list[dict], dur_audio: float) -> tuple[str, list[dict]]:
    """Devolve (classe, segmentos_confiaveis). classe ∈ {fala, so_musica, sem_fala}."""
    confiaveis = [
        s for s in segmentos
        if s["no_speech_prob"] < NO_SPEECH_MAX
        and s["avg_logprob"] > LOGPROB_MIN
        and not _eh_lixo(s["texto"])
        and s["texto"].strip()
    ]
    dur_fala = sum(s["fim_s"] - s["inicio_s"] for s in confiaveis)
    tem_algum_texto = any(s["texto"].strip() for s in segmentos)
    if dur_audio > 0 and dur_fala / dur_audio >= FRACAO_FALA_MIN and confiaveis:
        return "fala", confiaveis
    # Sem fala confiável: só música (se o modelo chegou a captar algo) ou silêncio.
    return ("so_musica" if tem_algum_texto else "sem_fala"), []


def transcrever_um(video_id: str) -> dict:
    mp4 = AUDIO / f"{video_id}.mp4"
    destino = SAIDA / video_id
    meta_path = destino / "metadados.json"
    if meta_path.exists():
        return {"video_id": video_id, "status": "ja_feito"}

    audio = carregar_audio_16k(mp4)
    dur_audio = len(audio) / 16000.0
    t0 = time.time()
    r = mlx_whisper.transcribe(
        audio, path_or_hf_repo=MODELO_WHISPER, language=IDIOMA,
        word_timestamps=True, condition_on_previous_text=False,
    )
    t_transc = time.time() - t0

    segmentos = []
    for s in r.get("segments", []):
        segmentos.append({
            "inicio_s": round(float(s["start"]), 2),
            "fim_s": round(float(s["end"]), 2),
            "texto": s["text"].strip(),
            "no_speech_prob": round(float(s.get("no_speech_prob", 0.0)), 3),
            "avg_logprob": round(float(s.get("avg_logprob", 0.0)), 3),
            "palavras": [
                {"inicio_s": round(float(w["start"]), 2),
                 "fim_s": round(float(w["end"]), 2),
                 "palavra": w["word"].strip(),
                 "prob": round(float(w.get("probability", 0.0)), 3)}
                for w in s.get("words", []) if "start" in w and "end" in w
            ],
        })

    classe, confiaveis = classificar(segmentos, dur_audio)
    conf_media = (round(sum(s["avg_logprob"] for s in confiaveis) / len(confiaveis), 3)
                  if confiaveis else None)
    texto_completo = " ".join(s["texto"] for s in confiaveis).strip() if classe == "fala" else ""

    destino.mkdir(parents=True, exist_ok=True)
    (destino / "transcricao.json").write_text(json.dumps({
        "video_id": video_id, "classe": classe, "idioma": IDIOMA,
        "duracao_audio_s": round(dur_audio, 2),
        "texto_completo": texto_completo,
        "segmentos": segmentos,  # todos (inclusive os filtrados), para auditoria
        "segmentos_confiaveis_ordem": [segmentos.index(s) for s in confiaveis],
    }, ensure_ascii=False, indent=2))

    linhas_md = [f"# Transcrição — vídeo {video_id}", "",
                 f"- Classe: **{classe}**",
                 f"- Duração do áudio: {dur_audio:.1f}s",
                 f"- Modelo: {MODELO_WHISPER}", ""]
    if classe == "fala":
        linhas_md.append("## Fala (transcrição bruta, antes da diarização)\n")
        for s in confiaveis:
            linhas_md.append(f"- **[{s['inicio_s']:.1f}–{s['fim_s']:.1f}s]** {s['texto']}")
    else:
        linhas_md.append(f"_Sem fala confiável — marcado como `{classe}` "
                         "(não gravamos texto, porque o Whisper alucina em música/silêncio)._")
    (destino / "transcricao.md").write_text("\n".join(linhas_md) + "\n")

    (destino / "metadados.json").write_text(json.dumps({
        "video_id": video_id, "modelo_whisper": MODELO_WHISPER,
        "mlx_whisper_versao": getattr(mlx_whisper, "__version__", "0.4.3"),
        "idioma": IDIOMA, "classe": classe, "confianca_media": conf_media,
        "duracao_audio_s": round(dur_audio, 2),
        "segundos_transcricao": round(t_transc, 1),
        "fator_tempo_real": round(dur_audio / t_transc, 2) if t_transc else None,
        "n_segmentos_brutos": len(segmentos),
        "n_segmentos_confiaveis": len(confiaveis),
        "limiares": {"no_speech_max": NO_SPEECH_MAX, "logprob_min": LOGPROB_MIN,
                     "fracao_fala_min": FRACAO_FALA_MIN},
    }, ensure_ascii=False, indent=2))

    return {"video_id": video_id, "status": "ok", "classe": classe,
            "dur_s": round(dur_audio, 1), "t_transc": round(t_transc, 1),
            "n_conf": len(confiaveis)}


def main() -> None:
    ids = sys.argv[1:] or sorted(
        p.stem for p in AUDIO.glob("*.mp4") if not p.name.startswith("._"))
    for vid in ids:
        try:
            r = transcrever_um(vid)
            if r["status"] == "ja_feito":
                print(f"  {vid:>18}  (já feito, pulado)", flush=True)
            else:
                print(f"  {vid:>18}  {r['classe']:>9}  dur {r['dur_s']:>5}s  "
                      f"transc {r['t_transc']:>5}s  segs_fala {r['n_conf']}", flush=True)
        except Exception as e:  # noqa: BLE001
            print(f"  {vid:>18}  FALHA: {str(e)[:160]}", flush=True)


if __name__ == "__main__":
    main()
