#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Map each packaged meaning to its source page and contributor history."""

import sys
from pathlib import Path
from urllib.parse import quote


def build(meanings: Path, output: Path) -> None:
    local_words = {"(笑)", "（笑）"}
    words = set()
    with meanings.open(encoding="utf-8", newline="") as input_file, output.open(
        "w", encoding="utf-8", newline="\n"
    ) as sources:
        sources.write("表記\t出典ページ\tライセンス\n")
        for line in input_file:
            word, meaning = line.rstrip("\r\n").split("\t", 1)
            if not word or not meaning or word in words:
                raise ValueError(f"Invalid or repeated meaning key: {word!r}")
            words.add(word)
            if word in local_words:
                url = "https://github.com/toaruR/nano-flick/blob/main/tools/make-dictionaries.py"
                license_id = "MIT"
            else:
                url = "https://ja.wiktionary.org/wiki/" + quote(word.replace(" ", "_"), safe="")
                license_id = "CC BY-SA 4.0"
            sources.write(f"{word}\t{url}\t{license_id}\n")
    print(f"{output.name}: {len(words):,} source entries")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: build-meaning-sources.py <meanings.tsv> <meanings-sources.tsv>")
    build(Path(sys.argv[1]), Path(sys.argv[2]))
