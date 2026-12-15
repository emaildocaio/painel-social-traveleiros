"""Config e utilidades compartilhadas do pipeline de conteúdo da Traveleiros.

Espelha o desenho do pipeline do Pedro Emanuel (Soccer Bureau), adaptado para:
  - origem Facebook (link `source` da Graph API) em vez de YouTube/yt-dlp;
  - roda localmente no Mac M3 (MLX), venv no SSD.
"""
from __future__ import annotations

import subprocess
from pathlib import Path

import numpy as np

RAIZ = Path(__file__).resolve().parent.parent
AUDIO = RAIZ / "audio"
SAIDA = RAIZ / "saida"
PERFIS = RAIZ / "perfis_de_voz"

# ffmpeg deste Mac (binário do imageio-ffmpeg v7.1); ffprobe pelo Homebrew.
FFMPEG = str(Path.home() / "bin" / "ffmpeg")

# Modelos (iguais ao pipeline de referência).
MODELO_WHISPER = "mlx-community/whisper-large-v3-mlx"
MODELO_PYANNOTE = "pyannote/speaker-diarization-community-1"
IDIOMA = "pt"
TAXA = 16000  # 16 kHz mono, formato que os modelos esperam.


def carregar_audio_16k(caminho_mp4: Path) -> np.ndarray:
    """Converte o mp4 para PCM float32 mono 16 kHz em memória (não grava WAV)."""
    cmd = [FFMPEG, "-nostdin", "-threads", "0", "-i", str(caminho_mp4),
           "-f", "f32le", "-ac", "1", "-ar", str(TAXA), "-"]
    proc = subprocess.run(cmd, capture_output=True, check=True)
    return np.frombuffer(proc.stdout, dtype=np.float32)
