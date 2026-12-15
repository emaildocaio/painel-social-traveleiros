"""Baixa os .mp4 dos Reels a partir de um arquivo de fontes (video_id -> source).

O `source` é o link temporário da Graph API (campo `source` do vídeo), obtido pelo
lado do servidor (pg_net), para o token nunca sair do banco. O link EXPIRA, então
baixamos logo após obtê-lo. Salva em audio/<video_id>.mp4 (pasta fora do git).

Uso: .venv/bin/python src/baixar.py <fontes.json>
"""
from __future__ import annotations

import json
import sys
import time
import urllib.request
from pathlib import Path

RAIZ = Path(__file__).resolve().parent.parent
AUDIO = RAIZ / "audio"

# Um User-Agent de navegador: a CDN do Facebook às vezes recusa clientes "vazios".
UA = ("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/125.0 Safari/537.36")


def baixar_um(video_id: str, source: str) -> dict:
    destino = AUDIO / f"{video_id}.mp4"
    if destino.exists() and destino.stat().st_size > 0:
        return {"video_id": video_id, "status": "ja_existe", "bytes": destino.stat().st_size}
    req = urllib.request.Request(source, headers={"User-Agent": UA})
    t0 = time.time()
    with urllib.request.urlopen(req, timeout=120) as resp:
        dados = resp.read()
    destino.write_bytes(dados)
    return {"video_id": video_id, "status": "baixado",
            "bytes": len(dados), "segundos": round(time.time() - t0, 1)}


def main() -> None:
    AUDIO.mkdir(exist_ok=True)
    fontes = json.loads(Path(sys.argv[1]).read_text())
    for item in fontes:
        try:
            r = baixar_um(item["video_id"], item["source"])
            mb = r["bytes"] / 1_000_000
            print(f"  [{item.get('ord','?'):>2}] {r['video_id']:>18}  {r['status']:>9}  "
                  f"{mb:6.2f} MB  {item.get('dur_s','?')}s", flush=True)
        except Exception as e:  # noqa: BLE001 — registra e segue
            print(f"  [{item.get('ord','?'):>2}] {item['video_id']:>18}  FALHA: {str(e)[:120]}", flush=True)


if __name__ == "__main__":
    main()
