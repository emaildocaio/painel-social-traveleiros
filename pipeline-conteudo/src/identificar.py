"""Agrupa as vozes do piloto (sem nome ainda) e prepara trechos para o Caio ouvir.

Passos:
  1. junta os embeddings de voz de todos os vídeos (cada vídeo tem SPEAKER_00/01...);
  2. agrupa por semelhança de cosseno → "vozes globais" (a mesma pessoa em vídeos
     diferentes cai no mesmo grupo);
  3. ordena por tempo total de fala (voz mais frequente primeiro);
  4. corta 3–4 trechos limpos (uma voz só) das vozes mais frequentes, em .wav, para o
     Caio ouvir e dizer QUEM É — nenhum nome é inventado aqui.

Saída: saida/_identificacao/ (proposta.md + trechos .wav). Biometria fica local.

Uso: .venv/bin/python src/identificar.py
"""
from __future__ import annotations

import json
import subprocess
from pathlib import Path

import numpy as np
from sklearn.cluster import AgglomerativeClustering

from comum import AUDIO, FFMPEG, SAIDA

SAIDA_ID = SAIDA / "_identificacao"
LIMIAR_DISTANCIA = 0.5   # distância de cosseno; abaixo disto = mesma voz (ajustável)
DUR_MIN_CLIPE, DUR_MAX_CLIPE = 2.5, 7.0
MIN_DUR_VOZ_LOCAL = 1.5  # ignora "vozes" com < 1,5s num vídeo (quase sempre ruído)


def coletar() -> list[dict]:
    vozes = []
    for d in sorted(SAIDA.iterdir()):
        dj = d / "diarizacao.json"
        if not dj.exists():
            continue
        data = json.loads(dj.read_text())
        for lab, emb in data.get("embeddings", {}).items():
            dur = data["duracao_por_voz"].get(lab, 0.0)
            vozes.append({"video_id": data["video_id"], "rotulo_local": lab,
                          "dur": dur, "emb": np.asarray(emb, dtype=np.float32)})
    return vozes


def agrupar(vozes: list[dict]) -> int:
    uteis = [v for v in vozes if v["dur"] >= MIN_DUR_VOZ_LOCAL]
    if len(uteis) < 2:
        for i, v in enumerate(uteis):
            v["grupo"] = i
        for v in vozes:
            v.setdefault("grupo", -1)
        return len(uteis)
    M = np.vstack([v["emb"] for v in uteis])
    M = M / np.linalg.norm(M, axis=1, keepdims=True)
    cl = AgglomerativeClustering(n_clusters=None, metric="cosine",
                                 linkage="average", distance_threshold=LIMIAR_DISTANCIA)
    rotulos = cl.fit_predict(M)
    for v, g in zip(uteis, rotulos):
        v["grupo"] = int(g)
    # vozes curtas (ruído) ficam fora dos grupos
    for v in vozes:
        v.setdefault("grupo", -1)
    # matriz de semelhança (para auditoria)
    S = M @ M.T
    print("Semelhança entre vozes úteis (quanto mais perto de 1, mais parecidas):")
    etiquetas = [f"{v['video_id'][-4:]}/{v['rotulo_local'][-2:]}" for v in uteis]
    print("        " + "  ".join(etiquetas))
    for i, e in enumerate(etiquetas):
        print(f"  {e}  " + "  ".join(f"{S[i,j]:+.2f}" for j in range(len(etiquetas))))
    return len(set(rotulos))


def melhores_turnos(video_id: str, rotulo_local: str, n: int = 2) -> list[dict]:
    turnos = json.loads((SAIDA / video_id / "diarizacao.json").read_text())["turnos"]
    cand = [t for t in turnos if t["rotulo"] == rotulo_local
            and DUR_MIN_CLIPE <= (t["fim_s"] - t["inicio_s"]) <= DUR_MAX_CLIPE]
    cand += [t for t in turnos if t["rotulo"] == rotulo_local
             and (t["fim_s"] - t["inicio_s"]) > DUR_MAX_CLIPE]  # fallback: cortar os longos
    cand.sort(key=lambda t: t["fim_s"] - t["inicio_s"], reverse=True)
    return cand[:n]


def cortar(video_id: str, ini: float, fim: float, destino: Path) -> None:
    dur = min(fim - ini, DUR_MAX_CLIPE)
    cmd = [FFMPEG, "-nostdin", "-y", "-ss", str(ini), "-t", str(dur),
           "-i", str(AUDIO / f"{video_id}.mp4"), "-vn", "-ac", "1", "-ar", "16000",
           str(destino)]
    subprocess.run(cmd, capture_output=True, check=True)


def main() -> None:
    SAIDA_ID.mkdir(parents=True, exist_ok=True)
    vozes = coletar()
    n_grupos = agrupar(vozes)
    # tempo total por grupo
    grupos: dict[int, dict] = {}
    for v in vozes:
        g = v["grupo"]
        if g < 0:
            continue
        grupos.setdefault(g, {"dur_total": 0.0, "membros": []})
        grupos[g]["dur_total"] += v["dur"]
        grupos[g]["membros"].append(v)
    ordenados = sorted(grupos.items(), key=lambda kv: kv[1]["dur_total"], reverse=True)

    # Mapa (video_id, rótulo local) -> "Voz N" (maior grupo = Voz 1). Ruído = "Voz ?".
    grupo_para_voz = {g: f"Voz {i}" for i, (g, _) in enumerate(ordenados, 1)}
    mapa: dict[str, dict[str, str]] = {}
    for v in vozes:
        mapa.setdefault(v["video_id"], {})[v["rotulo_local"]] = \
            grupo_para_voz.get(v["grupo"], "Voz ?")
    (SAIDA_ID / "mapa_vozes.json").write_text(json.dumps(mapa, ensure_ascii=False, indent=2))

    L = ["# Identificação de vozes — piloto (quem é quem?)", "",
         "Agrupei as vozes dos 7 vídeos com fala por semelhança. Cada **voz** abaixo é,",
         "provavelmente, uma pessoa. Ouça os trechos e me diga **quem é cada voz**",
         "(ex.: Renan, Laís, ou 'não sei'). Só depois disso eu cadastro — nunca chuto nome.", ""]
    print(f"\n{len(ordenados)} voz(es) recorrentes (de {n_grupos} grupos):")
    for idx, (g, info) in enumerate(ordenados, 1):
        vids = ", ".join(f"{m['video_id']} ({m['dur']:.0f}s)" for m in info["membros"])
        print(f"  VOZ {idx}: {info['dur_total']:.0f}s total — em {len(info['membros'])} vídeo(s): {vids}")
        L.append(f"## Voz {idx} — aparece em {len(info['membros'])} vídeo(s), "
                 f"{info['dur_total']:.0f}s de fala no total")
        # escolhe clipes dos membros mais "falantes"
        membros = sorted(info["membros"], key=lambda m: m["dur"], reverse=True)
        k = 0
        for m in membros:
            for t in melhores_turnos(m["video_id"], m["rotulo_local"], n=2):
                if k >= 4:
                    break
                k += 1
                nome = f"voz{idx}_trecho{k}_{m['video_id']}.wav"
                cortar(m["video_id"], t["inicio_s"], t["fim_s"], SAIDA_ID / nome)
                L.append(f"- Trecho {k}: `{nome}`  (vídeo {m['video_id']}, "
                         f"{t['inicio_s']:.0f}–{t['fim_s']:.0f}s)")
            if k >= 4:
                break
        L.append("")
    (SAIDA_ID / "proposta.md").write_text("\n".join(L) + "\n")
    print("\nproposta + trechos em:", SAIDA_ID)


if __name__ == "__main__":
    main()
