#!/bin/zsh
# Builds llama.cpp and whisper.cpp as static libraries sharing one ggml (Metal shaders embedded).
set -euo pipefail
cd "$(dirname "$0")/../Vendor"
[ -d llama.cpp ] || git clone --depth 1 https://github.com/ggml-org/llama.cpp.git
[ -d whisper.cpp ] || git clone --depth 1 https://github.com/ggml-org/whisper.cpp.git
cmake -S llama.cpp -B llama.cpp/build -G "Unix Makefiles" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
  -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_BLAS=ON -DGGML_NATIVE=OFF -DLLAMA_CURL=OFF -DLLAMA_OPENSSL=OFF \
  -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_SERVER=OFF -DLLAMA_BUILD_TOOLS=OFF \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0
cmake --build llama.cpp/build -j 12 --target llama
cmake --install llama.cpp/build --prefix "$PWD/prefix" >/dev/null
cmake -S whisper.cpp -B whisper.cpp/build -G "Unix Makefiles" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
  -DWHISPER_USE_SYSTEM_GGML=ON -DCMAKE_PREFIX_PATH="$PWD/prefix" \
  -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_EXAMPLES=OFF -DWHISPER_BUILD_SERVER=OFF -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0
cmake --build whisper.cpp/build -j 12 --target whisper
