#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Pack the exact public dictionary payloads from a release IPA and AAB."""

import argparse
import gzip
import hashlib
import plistlib
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo


IOS_DICTIONARIES = {
    "countries.tsv", "emoji-groups.tsv", "emoji.tsv", "english.tsv", "extra.mdict",
    "it.mdict", "jmdict.mdict", "kanji-parts.tsv", "kaomoji.tsv", "laws.mdict",
    "meanings.tsv", "meanings-sources.tsv", "radicals.tsv", "reading-index.bin",
    "translations.tsv",
}
COMMON_NOTICES = {
    "apache-2.0.txt", "cc-by-sa-4.0.txt", "dictionaries.txt", "edrdg-jmdict.html",
    "edrdg-licence.html", "emojibase.txt", "ggml.txt", "mozc-dictionary.txt",
    "mozc-single-kanji.txt", "mozc.txt", "rust-crates.txt", "sudachidict.txt", "unicode.txt",
}
APPLE_NOTICES = COMMON_NOTICES | {"edrdg-kanjidic2.html", "edrdg-kradfile.html", "scowl.txt"}
IOS_PREFIX = "Payload/NanoFlick.app/"
ANDROID_PREFIX = "base/assets/"


def collect(ios: ZipFile, android: ZipFile, source: Path) -> tuple[str, dict[str, bytes]]:
    ios_app = plistlib.loads(ios.read(IOS_PREFIX + "Info.plist"))
    if ios_app["CFBundleIdentifier"] != "app.nanoflick.ios":
        raise ValueError("Expected the distribution IPA, not a CI app")
    version = f'{ios_app["CFBundleShortVersionString"]}-{ios_app["CFBundleVersion"]}'
    ios_dict = IOS_PREFIX + "PlugIns/Keyboard.appex/Dictionaries/"
    ios_notice = IOS_PREFIX + "Licenses/"
    actual = {n.removeprefix(ios_dict) for n in ios.namelist() if n.startswith(ios_dict) and not n.endswith("/")}
    if actual != IOS_DICTIONARIES:
        raise ValueError(f"Audit the changed iOS dictionary inventory first: {sorted(actual ^ IOS_DICTIONARIES)}")

    payload = {f"ios/{name}": ios.read(ios_dict + name) for name in IOS_DICTIONARIES}
    payload["android/words.mmap"] = android.read(ANDROID_PREFIX + "words.mmap")
    if not payload["android/words.mmap"].startswith(b"NFW2"):
        raise ValueError("Unexpected Android dictionary format")
    for name in APPLE_NOTICES:
        payload[f"licenses/{name}"] = ios.read(ios_notice + name)
    for name in COMMON_NOTICES:
        if android.read(ANDROID_PREFIX + name) != payload[f"licenses/{name}"]:
            raise ValueError(f"Platform notices differ: {name}")
    payload["licenses/tenari-flick-mit.txt"] = android.read(ANDROID_PREFIX + "LICENSE")

    for path in sorted(source.glob("words/*.tsv.gz")) + sorted(source.glob("lookup/*.tsv.gz")):
        if path.name == "corrections.tsv.gz":
            continue  # The release uses the newer reading index, not this old table.
        data = path.read_bytes()
        if path.parent.name == "lookup" and gzip.decompress(data) != payload[f"ios/{path.stem}"]:
            raise ValueError(f"Lookup source differs from release: {path.name}")
        payload[f"source-tsv/{path.relative_to(source).as_posix()}"] = data
    for name in ("extra", "it", "jmdict", "laws"):
        if f"source-tsv/words/{name}.tsv.gz" not in payload:
            raise ValueError(f"Missing readable source table for {name}")

    meanings = [line.split("\t", 1)[0] for line in payload["ios/meanings.tsv"].decode().splitlines()]
    sources = [line.split("\t", 1)[0] for line in payload["ios/meanings-sources.tsv"].decode().splitlines()[1:]]
    if meanings != sources or len(set(sources)) != len(sources):
        raise ValueError("The contributor source index does not cover each packaged meaning")
    return version, payload


def write(path: Path, version: str, payload: dict[str, bytes]) -> None:
    payload["README.txt"] = f"""Tenari Flick dictionary data — {version}

ios/ and android/ contain the exact dictionary files packaged in the respective apps.
source-tsv/ contains the readable tables used to build them.
ios/meanings-sources.tsv links each gloss to the original page (and its contributor history)
or identifies the locally authored glosses. See licenses/dictionaries.txt for source,
modifications, attribution and applicable terms for each dataset.

CC BY-SA 4.0 adapted material is offered under CC BY-SA 4.0. Other data retain their
respective notices and terms. This data archive has no purchase, registration, DRM,
or app EULA requirement. It does not include the application or the upstream model.
""".encode("utf-8")
    payload["SHA256SUMS"] = "".join(
        f"{hashlib.sha256(data).hexdigest()}  {name}\n" for name, data in sorted(payload.items())
    ).encode("ascii")
    with ZipFile(path, "x", compression=ZIP_DEFLATED, compresslevel=9) as archive:
        for name, data in sorted(payload.items()):
            entry = ZipInfo(name)
            entry.compress_type = ZIP_DEFLATED
            archive.writestr(entry, data, compresslevel=9)
    print(f"{path}: {len(payload)} entries, {path.stat().st_size:,} bytes")


def main() -> None:
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("ipa", type=Path)
    args.add_argument("aab", type=Path)
    args.add_argument("output", type=Path)
    args.add_argument("--source", type=Path, default=Path(__file__).resolve().parents[1] / "Dictionaries")
    options = args.parse_args()
    with ZipFile(options.ipa) as ios, ZipFile(options.aab) as android:
        version, payload = collect(ios, android, options.source)
    write(options.output, version, payload)


if __name__ == "__main__":
    main()
