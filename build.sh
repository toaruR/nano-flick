#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Mac で、署名なしの build/NanoFlick-unsigned.ipa を作る。SIM=1 なら、シミュレータ用の Xcode プロジェクトまで。
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
ROOT="$PWD"
COMMIT=2eb502377e1b4fcb04fdd3fa20f801dca2b86772
mkdir -p build model

# --- モデル (約 177MB)。英単語辞書 english.dat (省略できる) は、メモリを約 35MB 使うので入れない
rm -f model/english.dat
while read -r sum file; do
  [[ -f "model/$file" ]] || curl -fsSL --retry 3 -o "model/$file" "https://huggingface.co/sizumita/mitsume-v1-nano/resolve/main/$file"
  echo "$sum  model/$file" | shasum -a 256 -c -
done <<'SUMS'
4eb058ebef9c0089b3802c73b163e7cd06eeaf9b7590e7e19475766f7349f2ca config.json
d4bc2913c05dc6ef3133aea5f803853003175331b14c408ed58cc01d8feec583 lexicon.dict
1033a6026f485999dbfff62eac9aed7956bcdbcb2ab6f8a6eace09eb7d6f9a79 model.safetensors
14cc2904402d95ee037070133d0964663d34145d189dbc9997950d4d8c577bb7 vocab.json
SUMS

# --- エンジン
E="$ROOT/build/engine"
if [[ ! -d "$E/.git" ]]; then
  git init -q "$E"
  git -C "$E" fetch -q --depth 1 https://github.com/sizumita/mitsume-engine.git "$COMMIT"
  git -C "$E" checkout -q FETCH_HEAD
  git -C "$E" submodule update -q --init --recursive --depth 1
fi
git -C "$E" checkout -q -- .
git -C "$E" apply "$ROOT/Engine/lite.patch"  # メモリを減らす変更
# 文節の編集の窓口を足す
git -C "$E" clean -qf crates/mitsume-ggml/src
cp Engine/clauses.rs "$E/crates/mitsume-ggml/src/"
mkdir -p "$E/crates/mitsume-core/examples"
cp Engine/pack.rs "$E/crates/mitsume-core/examples/nano-pack.rs"
python3 - "$E" <<'PY'
# 文節の窓口をつなぎ、macOS だけを想定した部分を iOS でも動くようにする
import pathlib, sys
root = pathlib.Path(sys.argv[1])
def sub(path, old, new):
    p = root / path; t = p.read_text()
    assert old in t, (path, old)
    p.write_text(t.replace(old, new))
sub('crates/mitsume-ggml/src/lib.rs', 'pub mod ffi;', 'pub mod clauses;\npub mod ffi;')
sub('crates/mitsume-ggml/src/ffi.rs', '\nfn fill_candidate_list', '\npub(crate) fn fill_candidate_list')
cm = 'crates/mitsume-ggml/cpp/CMakeLists.txt'
sub(cm, 'set(GGML_NATIVE ON CACHE BOOL "" FORCE)',
    'set(GGML_NATIVE OFF CACHE BOOL "" FORCE)\nset(GGML_CPU_ARM_ARCH "armv8.4-a+dotprod+fp16" CACHE STRING "" FORCE)')
sub(cm, 'target_compile_options(mitsume_ggml_bridge PRIVATE -O3)', 'target_compile_options(mitsume_ggml_bridge PRIVATE -O3 -mcpu=apple-a13)')
sub('crates/mitsume-ggml/build.rs', '    if Command::new("ninja")', '''    let sim = env::var("CARGO_CFG_TARGET_ABI").as_deref() == Ok("sim");
    cfg.arg("-DCMAKE_SYSTEM_NAME=iOS")
        .arg("-DCMAKE_SYSTEM_PROCESSOR=arm64")
        .arg("-DCMAKE_OSX_ARCHITECTURES=arm64")
        .arg("-DCMAKE_OSX_DEPLOYMENT_TARGET=26.0")
        .arg(format!("-DCMAKE_OSX_SYSROOT={}", if sim { "iphonesimulator" } else { "iphoneos" }));
    if Command::new("ninja")''')
sub('crates/mitsume-core/src/math.rs', 'target_os = "macos"', 'target_vendor = "apple"')
PY

command -v ninja >/dev/null || brew install ninja
command -v cmake >/dev/null || brew install cmake
command -v xcodegen >/dev/null || brew install xcodegen
if ! command -v rustup >/dev/null; then
  curl -fsSL --retry 3 https://sh.rustup.rs | sh -s -- -y --profile minimal
  . "$HOME/.cargo/env"
fi
TARGET=aarch64-apple-ios
[[ -n "${SIM:-}" ]] && TARGET=aarch64-apple-ios-sim
rustup target add "$TARGET"
export IPHONEOS_DEPLOYMENT_TARGET=26.0
(cd "$E" && cargo rustc --release --locked -p mitsume-ggml --lib --crate-type staticlib --target "$TARGET")
mkdir -p build/lib

# --- 辞書。語は .mdict に、引くだけの表はそのまま並べて、どちらもファイルのまま読む
rm -rf build/words build/Dictionaries
mkdir -p build/words build/Dictionaries
pairs=()
for f in Dictionaries/words/*.tsv.gz; do
  name="$(basename "$f" .tsv.gz)"
  gunzip -c "$f" > "build/words/$name.tsv"
  pairs+=("$ROOT/build/words/$name.tsv" "$ROOT/build/Dictionaries/$name.mdict")
done
(cd "$E" && env -u IPHONEOS_DEPLOYMENT_TARGET cargo run --release --locked -p mitsume-core --example nano-pack -- "${pairs[@]}")
for f in Dictionaries/lookup/*.tsv.gz; do
  [[ "$(basename "$f")" == "corrections.tsv.gz" ]] && continue
  gunzip -c "$f" > "build/Dictionaries/$(basename "$f" .gz)"
done
python3 tools/build-meaning-sources.py build/Dictionaries/meanings.tsv build/Dictionaries/meanings-sources.tsv
python3 tools/build-reading-index.py model/lexicon.dict build/words build/Dictionaries/reading-index.bin
cp Dictionaries/radicals.tsv build/Dictionaries/
cp "$E/target/$TARGET/release/libmitsume_ggml.a" build/lib/

# --- アプリ
xcodegen generate
[[ -z "${SIM:-}" ]] || exit 0
xcodebuild -project NanoFlick.xcodeproj -scheme NanoFlick -configuration Release -sdk iphoneos \
  -destination 'generic/platform=iOS' -derivedDataPath build/dd ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build | tail -60
APP=build/dd/Build/Products/Release-iphoneos/NanoFlick.app
test -s "$APP/PlugIns/Keyboard.appex/model/lexicon.dict"
test -s "$APP/Assets.car"
test -s "$APP/Licenses/mozc.txt"
test -s "$APP/PrivacyInfo.xcprivacy"
test -s "$APP/board-demo.mp4"
test -s "$APP/board-demo.jpg"
test -s "$APP/PlugIns/Keyboard.appex/PrivacyInfo.xcprivacy"
test -s "$APP/PlugIns/Keyboard.appex/Dictionaries/jmdict.mdict"
test -s "$APP/PlugIns/Keyboard.appex/Dictionaries/reading-index.bin"
test -s "$APP/PlugIns/Keyboard.appex/Dictionaries/translations.tsv"
test -s "$APP/PlugIns/Keyboard.appex/Dictionaries/meanings-sources.tsv"
test -s "$APP/Licenses/edrdg-licence.html"
codesign --force --sign - "$APP/PlugIns/Keyboard.appex"
codesign --force --sign - "$APP"
rm -rf build/ipa build/NanoFlick-unsigned.ipa
mkdir -p build/ipa/Payload
ditto "$APP" build/ipa/Payload/NanoFlick.app
(cd build/ipa && zip -qry ../NanoFlick-unsigned.ipa Payload)
ls -lh build/NanoFlick-unsigned.ipa
