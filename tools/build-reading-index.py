#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build reading-index.bin (NFR1) from model/lexicon.dict and unpacked words/*.tsv."""

from pathlib import Path
import struct
import sys
import unicodedata

MAGIC = b"NFR1"
HEADER_SIZE = 48
MAX_BASE_COST = 6500
MAX_USUAL_COST = 5000
SMALL_KANA = str.maketrans("ぁぃぅぇぉっゃゅょ", "あいうえおつやゆよ")


def base_reading(reading: str) -> str:
    return (
        unicodedata.normalize("NFD", reading)
        .replace("\u3099", "")
        .replace("\u309a", "")
        .translate(SMALL_KANA)
    )


def is_valid_base_reading(reading: str) -> bool:
    return len(reading) >= 2 and all("ぁ" <= c <= "ゔ" or c == "ー" for c in reading)


def fnv1a32_utf8(text: str) -> int:
    h = 0x811C9DC5
    for b in text.encode("utf-8"):
        h = ((h ^ b) * 0x01000193) & 0xFFFFFFFF
    return h


def fnv1a64_utf8(text: str) -> int:
    h = 0xCBF29CE484222325
    for b in text.encode("utf-8"):
        h = ((h ^ b) * 0x100000001B3) & 0xFFFFFFFFFFFFFFFF
    return h


def to_signed64(value: int) -> int:
    value &= 0xFFFFFFFFFFFFFFFF
    return value - 0x10000000000000000 if value >= 0x8000000000000000 else value


def pack_base_entry(hash32: int, ref: int) -> int:
    return to_signed64(((hash32 & 0xFFFFFFFF) << 32) | (ref & 0xFFFFFFFF))


def build(lexicon_path: Path, words_dir: Path, out_path: Path) -> None:
    data = lexicon_path.read_bytes()
    if data[:8] != b"MTSMDICT":
        raise ValueError("Unknown model lexicon format")
    readings, surfaces, entries, size = struct.unpack_from("<4I", data, 20)
    at = 64
    r_offs = struct.unpack_from(f"<{readings + 1}I", data, at)
    at += 4 * (readings + 1)
    firsts = struct.unpack_from(f"<{readings + 1}I", data, at)
    at += 4 * (readings + 1)
    lasts = struct.unpack_from(f"<{readings}I", data, at)
    at += 4 * readings
    pairs = at
    at += 8 * entries
    at += 4 * (surfaces + 1)
    blob = at

    base_entries = set()
    starts = set()
    mozc_surfaces: dict[str, set[str]] = {}
    s_offs = struct.unpack_from(f"<{surfaces + 1}I", data, pairs + 8 * entries)
    names = blob + (size + 3) // 4 * 4

    for i in range(readings):
        first, last = firsts[i], lasts[i]
        if first == last:
            continue
        row_pairs = list(
            struct.iter_unpack("<Ii", data[pairs + 8 * first : pairs + 8 * last])
        )
        min_cost = min(cost for _, cost in row_pairs)
        if min_cost > MAX_BASE_COST:
            continue
        reading = data[blob + r_offs[i] : blob + r_offs[i + 1]].decode("utf-8")
        if min_cost <= MAX_USUAL_COST:
            for n in range(1, len(reading)):
                starts.add(to_signed64(fnv1a64_utf8(reading[:n])))
        if is_valid_base_reading(reading):
            base = base_reading(reading)
            if base != reading:
                base_entries.add(pack_base_entry(fnv1a32_utf8(base), 0x80000000 | i))
                seen = mozc_surfaces.setdefault(reading, set())
                for surface_id, cost in row_pairs:
                    if cost <= MAX_BASE_COST:
                        seen.add(
                            data[names + s_offs[surface_id] : names + s_offs[surface_id + 1]].decode("utf-8")
                        )

    extra_words: dict[str, list[str]] = {}
    if words_dir.is_dir():
        for tsv in sorted(words_dir.glob("*.tsv")):
            with tsv.open("r", encoding="utf-8") as f:
                for line in f:
                    parts = line.rstrip("\n").split("\t")
                    if len(parts) < 2:
                        continue
                    reading, text = parts[0], parts[1]
                    if (
                        not text
                        or text == reading
                        or any(c in text for c in "\t\r\n\x1f")
                        or not is_valid_base_reading(reading)
                    ):
                        continue
                    if base_reading(reading) == reading:
                        continue
                    if reading in mozc_surfaces:
                        continue
                    items = extra_words.setdefault(reading, [])
                    if not items or (reading.endswith("っ") and text.endswith("っ") and not any(t.endswith("っ") for t in items)):
                        if text not in items:
                            items.append(text)

    extra_blob = bytearray()
    for reading in sorted(extra_words):
        values = extra_words[reading]
        offset = len(extra_blob)
        if offset > 0x7FFFFFFF:
            raise ValueError("Extra words blob exceeds 2 GB")
        extra_blob.extend(("\t".join([reading, *values]) + "\n").encode("utf-8"))
        base = base_reading(reading)
        base_entries.add(pack_base_entry(fnv1a32_utf8(base), offset))

    sorted_base = sorted(base_entries)
    sorted_starts = sorted(starts)

    base_offset = HEADER_SIZE
    starts_offset = base_offset + len(sorted_base) * 8
    extra_offset = starts_offset + len(sorted_starts) * 8

    out_path.parent.mkdir(parents=True, exist_ok=True)
    with out_path.open("wb") as f:
        f.write(MAGIC)
        f.write(
            struct.pack(
                ">IIIIII20x",
                len(sorted_base),
                len(sorted_starts),
                len(extra_blob),
                base_offset,
                starts_offset,
                extra_offset,
            )
        )
        for entry in sorted_base:
            f.write(struct.pack(">q", entry))
        for h in sorted_starts:
            f.write(struct.pack(">q", h))
        f.write(extra_blob)

    print(
        f"{out_path.name}: {len(sorted_base):,} base refs, {len(sorted_starts):,} starts, "
        f"{len(extra_blob):,} B extra -> {out_path.stat().st_size:,} B"
    )


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit("usage: build-reading-index.py <lexicon.dict> <words_dir> <out.bin>")
    build(Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]))
