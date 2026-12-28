#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Linux で、入力の処理と本物のモデルをつないで確かめる (Docker と、Linux 向けにビルドしたエンジンが要る)。
# 使い方: tools/try.sh <libmitsume_ggml.so のフォルダー> <モデルのフォルダー> [cases.tsv]
# DICTIONARIES=<build/Dictionaries と同じ形のフォルダー> を付けると、辞書も使う。
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIB="$(realpath "$1")" MODEL="$(realpath "$2")"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/nano-flick"
mkdir -p "$CACHE"
mounts=(-v "$ROOT:/src:ro" -v "$CACHE:/work" -v "$LIB:/lib-nano:ro" -v "$MODEL:/model:ro")
cases=()
[[ $# -ge 3 ]] && mounts+=(-v "$(realpath "$3"):/cases.tsv:ro") && cases=(/cases.tsv)
[[ -n "${DICTIONARIES:-}" ]] && mounts+=(-v "$(realpath "$DICTIONARIES"):/dict:ro" -e NANO_DICTIONARIES=/dict)
docker run --rm "${mounts[@]}" -e LD_LIBRARY_PATH=/lib-nano swift:6.1 bash -c '
  set -eo pipefail
  mkdir -p /work/src && cp -r /src/Core /src/Engine /work/src/
  cd /work/src/Engine && swift build -c release --product try-nano -Xlinker -L/lib-nano -Xlinker -lmitsume_ggml 2>&1 | { grep -E "error|warning|Compiling|Build" || true; }
  exec .build/release/try-nano /model "$@"' _ "${cases[@]}"
