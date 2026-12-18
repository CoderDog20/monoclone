#!/bin/bash
# Run on your server. Downloads weights without loading the model or changing GPU settings.
set -euo pipefail
model='huihui_ai/gemma-4-abliterated:26b'
command -v ollama >/dev/null || { echo 'Ollama is required.' >&2; exit 1; }
model_dir="${OLLAMA_MODELS:-/usr/share/ollama/.ollama/models}"
[ -d "$model_dir" ] || model_dir="$HOME/.ollama"
[ -d "$model_dir" ] || model_dir="$HOME"
available_kb=$(df -Pk "$model_dir" | awk 'NR==2 {print $4}')
if [ "$available_kb" -lt 23068672 ]; then
  echo 'Need at least 22 GiB free on the model disk. Nothing downloaded.' >&2
  exit 1
fi
ollama pull "$model"
ollama show "$model"
