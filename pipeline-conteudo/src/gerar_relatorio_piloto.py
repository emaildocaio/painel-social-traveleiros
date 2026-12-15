"""Gera um relatório único e legível do piloto (saida/piloto_transcricoes.md),
juntando cada transcrição com os dados do vídeo (data, legenda, reproduções, link).
Os dados do vídeo vêm do banco (passados aqui como constante, para o relatório
não depender de conexão)."""
from __future__ import annotations

import json
from pathlib import Path

RAIZ = Path(__file__).resolve().parent.parent
SAIDA = RAIZ / "saida"

# ord, video_id, dur_s, data, legenda?, len_legenda, reproducoes
META = [
    (1, "913238211117473", 11, "2026-02-17", False, 0, 73924),
    (2, "1792364028109382", 13, "2026-02-25", True, 84, 81528),
    (3, "1325712355993566", 14, "2026-08-08", True, 215, 3545),
    (4, "895990889816755", 24, "2026-02-14", True, 246, 32286),
    (5, "789823207225400", 27, "2025-11-01", True, 198, 8900),
    (6, "1888181718780541", 34, "2025-11-06", True, 92, 8526),
    (7, "1285898940344601", 41, "2026-05-20", True, 14, 16158),
    (8, "903672325631154", 65, "2026-03-12", True, 70, 93804),
    (9, "1891578508475107", 69, "2026-09-08", True, 305, 44530),
    (10, "1216908273951242", 90, "2026-02-16", False, 0, 133468),
]
CLASSE_ROTULO = {"fala": "fala", "so_musica": "só música", "sem_fala": "sem fala"}


def main() -> None:
    L = ["# Piloto de transcrição — Traveleiros (10 Reels)", "",
         "Transcrição automática (Whisper large-v3, no Mac). Ainda **sem** separação de",
         "quem fala — isso vem depois, com o token do Hugging Face. Confira o texto a olho.", "",
         "## Resumo", "",
         "| # | Vídeo | Dur | Data | Legenda | Reproduções | Resultado |",
         "|--:|---|--:|---|:-:|--:|---|"]
    for ord_, vid, dur, data, tem_leg, _, rep in META:
        d = json.loads((SAIDA / vid / "transcricao.json").read_text())
        leg = "sim" if tem_leg else "não"
        reps = f"{rep:,}".replace(",", ".") if rep else "—"
        L.append(f"| {ord_} | `{vid}` | {dur}s | {data} | {leg} | {reps} | "
                 f"**{CLASSE_ROTULO[d['classe']]}** |")
    L += ["", "## Transcrições", ""]
    for ord_, vid, dur, data, tem_leg, _, rep in META:
        d = json.loads((SAIDA / vid / "transcricao.json").read_text())
        L.append(f"### {ord_}. Reel {vid} — {dur}s — {data} — "
                 f"{CLASSE_ROTULO[d['classe']]}")
        L.append(f"🔗 https://www.facebook.com/reel/{vid}/")
        L.append("")
        conf = d.get("segmentos_confiaveis_ordem", [])
        if d["classe"] == "fala":
            for i in conf:
                s = d["segmentos"][i]
                L.append(f"- **[{s['inicio_s']:.0f}–{s['fim_s']:.0f}s]** {s['texto']}")
        else:
            motivo = ("só música de fundo, sem ninguém falando"
                      if d["classe"] == "so_musica" else "áudio sem fala (silêncio/ruído)")
            L.append(f"_Marcado como **{CLASSE_ROTULO[d['classe']]}** — {motivo}. "
                     "Não gravamos texto porque o Whisper inventa frases em cima de música._")
        L.append("")
    (SAIDA / "piloto_transcricoes.md").write_text("\n".join(L) + "\n")
    print("gerado:", SAIDA / "piloto_transcricoes.md")


if __name__ == "__main__":
    main()
