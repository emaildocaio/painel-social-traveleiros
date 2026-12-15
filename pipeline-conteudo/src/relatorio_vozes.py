"""Relatório final do piloto COM os falantes marcados (Voz 1 / Voz 2 / Voz ?).

Os nomes reais (Renan/Laís) só entram depois que o Caio identificar as vozes.
Lê o mapa de vozes (saida/_identificacao/mapa_vozes.json) e os segmentos de cada vídeo.
Saída: saida/piloto_com_vozes.md
"""
from __future__ import annotations

import json
from pathlib import Path

RAIZ = Path(__file__).resolve().parent.parent
SAIDA = RAIZ / "saida"

META = {  # video_id -> (ord, dur, data, tema curto)
    "913238211117473": (1, 11, "2026-02-17", "clipe viral curto (sem fala)"),
    "1792364028109382": (2, 13, "2026-02-25", "clipe (só música)"),
    "1325712355993566": (3, 14, "2026-08-08", "clipe (só música)"),
    "895990889816755": (4, 24, "2026-02-14", "diálogo do casal"),
    "789823207225400": (5, 27, "2025-11-01", "bife Wellington (NZ)"),
    "1888181718780541": (6, 34, "2025-11-06", "bungee jump (NZ)"),
    "1285898940344601": (7, 41, "2026-05-20", "almoço no motorhome"),
    "903672325631154": (8, 65, "2026-03-12", "banho fora do motorhome"),
    "1891578508475107": (9, 69, "2026-09-08", "teste de gravidez"),
    "1216908273951242": (10, 90, "2026-02-16", "revelação do novo motorhome"),
}


def main() -> None:
    mapa = json.loads((SAIDA / "_identificacao" / "mapa_vozes.json").read_text())
    L = ["# Piloto — transcrições COM os falantes", "",
         "Agora com separação de vozes (pyannote). As vozes estão como **Voz 1 / Voz 2**",
         "— os nomes reais entram só depois que você identificar quem é cada uma.", ""]
    for vid, (ordem, dur, data, tema) in sorted(META.items(), key=lambda kv: kv[1][0]):
        tj = json.loads((SAIDA / vid / "transcricao.json").read_text())
        L.append(f"## {ordem}. {tema} — {dur}s — {data}")
        L.append(f"🔗 https://www.facebook.com/reel/{vid}/  (`{vid}`)")
        L.append("")
        if tj["classe"] != "fala":
            rot = "só música" if tj["classe"] == "so_musica" else "sem fala"
            L.append(f"_{rot} — sem transcrição (guarda de alucinação)._")
            L.append("")
            continue
        seg = json.loads((SAIDA / vid / "segmentos.json").read_text())["segmentos"]
        mv = mapa.get(vid, {})
        for s in seg:
            voz = mv.get(s["rotulo"], s["rotulo"])
            L.append(f"- **[{s['inicio_s']:.0f}–{s['fim_s']:.0f}s] {voz}:** {s['texto']}")
        L.append("")
    (SAIDA / "piloto_com_vozes.md").write_text("\n".join(L) + "\n")
    print("gerado:", SAIDA / "piloto_com_vozes.md")


if __name__ == "__main__":
    main()
