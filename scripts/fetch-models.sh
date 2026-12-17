#!/bin/zsh
# Downloads the two bundled models into Model/.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Model
LLM=DeepSeek-V4-Pro-Qwen3.5-4B-UNCENSORED-heretic.Q4_K_S.gguf
STT=ggml-base.en-q5_1.bin
[ -f "Model/$LLM" ] || hf download mradermacher/DeepSeek-V4-Pro-Qwen3.5-4B-UNCENSORED-heretic-GGUF "$LLM" --local-dir Model
[ -f "Model/$STT" ] || curl -fL -o "Model/$STT" "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/$STT"
ls -lh Model
