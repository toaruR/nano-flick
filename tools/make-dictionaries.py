# SPDX-License-Identifier: MIT
"""配布元のデータから Dictionaries/ を作る。

  python3 tools/make-dictionaries.py <元データのフォルダー> Dictionaries

words/   変換に加える語 (読み TAB 表記 TAB 種類)。build.sh が .mdict にし、エンジンがファイルのまま読む。
lookup/  引くだけの表 (キー TAB …)。キーのバイト順に並べ、キーボードがファイルのまま二分探索する。

元データの入手先とライセンスは Dictionaries/README.md。足りない元データの分は作らず、前のファイルを残す。
"""

import collections
import gzip
import itertools
import json
import pathlib
import re
import struct
import sys
import unicodedata
import xml.etree.ElementTree as ET

SRC, OUT = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
HIRA = re.compile(r"[ぁ-ゖー0-9a-z]{2,32}")
# 元データにない語。(読み, 表記, 意味)
EXTRA = [("わら", surface, "笑いを表す語") for surface in ("(笑)", "（笑）")]
# いつもの変換より先に出ると困る読み。変換には加えず、顔文字と同じく候補の後ろに添える。(読み, 表記)
APPENDED = [("わらい", surface) for _, surface, _ in EXTRA]
RARE = {"archaic", "obsolete term", "rare term", "historical term", "dated term"}


def hiragana(text):
    text = unicodedata.normalize("NFKC", text).lower()
    return "".join(chr(ord(c) - 0x60) if "ァ" <= c <= "ヶ" else c for c in text)


def half(text):
    """全角の英数字と記号だけを半角にする。"""
    return "".join(chr(ord(c) - 0xFEE0) if "！" <= c <= "～" else c for c in text)


def write(name, lines):
    path = OUT / f"{name}.tsv.gz"
    path.parent.mkdir(parents=True, exist_ok=True)
    data = "".join(line + "\n" for line in lines).encode()
    path.write_bytes(gzip.compress(data, 9, mtime=0))
    print(f"{name}: {len(lines)} 行 {len(data) // 1024}KB (圧縮 {path.stat().st_size // 1024}KB)")


def write_words(name, words, kind):
    seen, lines = set(), []
    for reading, surface in words:
        reading, surface = hiragana(reading), surface.strip()
        # 読みと同じひらがなは、エンジンがいつも出す
        if not HIRA.fullmatch(reading) or not 0 < len(surface) <= 64 or surface == reading or "\t" in surface:
            continue
        if (reading, surface) not in seen:
            seen.add((reading, surface))
            lines.append(f"{reading}\t{surface}\t{kind}")
    write(f"words/{name}", lines)


def write_lookup(name, rows):
    """rows は (キー, 残り)。同じキーの中の順番は保つ。"""
    rows = [(k, v) for k, v in dict.fromkeys(rows) if k and "\t" not in k and "\n" not in k + v]
    rows.sort(key=lambda row: row[0].encode())
    write(f"lookup/{name}", [f"{k}\t{v}" for k, v in rows])


def have(*names):
    missing = [n for n in names if not (SRC / n).exists()]
    if missing:
        print("元データなし:", ", ".join(missing))
    return not missing


# --- JMdict: 語、カタカナ語、英字で書く語、英訳


def jmdict():
    words, translations, common = [], [], set()
    # 実体 (&n; など) は説明文に展開される
    root = ET.fromstring(gzip.decompress((SRC / "JMdict_e.gz").read_bytes()))
    for entry in root:
        kanji = [(k.findtext("keb"), {i.text for i in k.findall("ke_inf")}, k.find("ke_pri") is not None)
                 for k in entry.findall("k_ele")]
        # 珍しい書き方、誤った書き方、検索のためだけの書き方は外す
        kanji = [(half(k), pri) for k, info, pri in kanji if not info]
        senses = entry.findall("sense")
        is_rare = all(RARE & {m.text for m in s.findall("misc")} for s in senses)
        readings = [r for r in entry.findall("r_ele") if r.find("re_inf") is None]
        is_common = any(r.find("re_pri") is not None for r in readings) or any(pri for _, pri in kanji)
        if is_rare:
            continue
        glosses = []
        for sense in senses[:3]:
            for gloss in sense.findall("gloss"):
                if gloss.get("g_type"):  # 説明や比喩
                    continue
                text = re.sub(r"^(to|a|an|the) (?=\w)", "", re.sub(r"\s*\([^)]*\)", "", gloss.text or "").strip())
                if 0 < len(text) <= 28 and ";" not in text and text not in glosses:
                    glosses.append(text)
                break  # 1 つの意味から 1 つ
        for r in readings:
            kana = r.findtext("reb")
            only = {half(x.text) for x in r.findall("re_restr")}
            surfaces = [] if r.find("re_nokanji") is not None else [k for k, _ in kanji if not only or k in only]
            if re.fullmatch(r"[ァ-ヶー]+", kana):
                surfaces.append(kana)
            words += [(kana, s) for s in surfaces]
            if is_common and glosses:
                for s in surfaces or [kana]:
                    common.add(s)
                    translations.append((s, f"{hiragana(kana)}\t{';'.join(glosses)}"))
    write_words("jmdict", words, "一般名詞")
    write_lookup("translations", translations)
    return common


# --- ウィクショナリー: 意味


def meanings(common):
    found = {}
    skip = re.compile(r"漢字表記|参照|を見よ|の略|に同じ|異表記|活用形|^姓|の一つ。?$")
    with gzip.open(SRC / "jawikt.jsonl.gz", "rt", encoding="utf-8") as file:
        for line in file:
            if '"lang_code": "ja"' not in line:
                continue
            page = json.loads(line)
            word = page.get("word", "")
            if word not in common or word in found:
                continue
            for sense in page.get("senses", []):
                text = re.sub(r"\s+", " ", (sense.get("glosses") or [""])[-1])
                text = re.sub(r"^(（[^）]*）|\([^)]*\)|［[^］]*］)+\s*", "", text).split("。")[0].strip()
                if len(text) >= 2 and not skip.search(text) and "form_of" not in sense:
                    found[word] = text if len(text) <= 48 else text[:47] + "…"
                    break
    found.update((surface, meaning) for _, surface, meaning in EXTRA)
    write_lookup("meanings", list(found.items()))


# --- 部首


def kanji_parts():
    info = {}
    for c in ET.fromstring(gzip.decompress((SRC / "kanjidic2.xml.gz").read_bytes())).iter("character"):
        misc = c.find("misc")
        info[c.findtext("literal")] = (int(misc.findtext("freq") or 9999), int(misc.findtext("stroke_count") or 99))
    rows = []
    for line in gzip.decompress((SRC / "kradfile.gz").read_bytes()).decode("euc_jp").splitlines():
        if " : " in line and not line.startswith("#"):
            kanji, parts = line.split(" : ")
            rows.append((kanji, "".join(parts.split())))
    rows.sort(key=lambda row: info.get(row[0], (9999, 99)))
    # キーでは引かず、よく使う順に全部を見る
    write("lookup/kanji-parts", [f"{k}\t{p}" for k, p in rows])


# --- SCOWL: 英単語 (数字が小さいほどよく使う)


def english():
    level = {}
    for size in (10, 20, 35, 40, 50, 55, 60, 70):
        for kind in ("english", "american"):
            for word in (SRC / "scowl/final" / f"{kind}-words.{size}").read_text("latin-1").split():
                if re.fullmatch(r"[a-z]{3,20}", word):
                    level.setdefault(word, size)
    write_lookup("english", [(w, str(s)) for w, s in level.items()])


# --- Unicode CLDR: 絵文字と国名


def cldr():
    emoji = collections.defaultdict(list)
    for name in ("cldr-ann-ja.xml", "cldr-annd-ja.xml"):
        for a in ET.parse(SRC / name).getroot().iter("annotation"):
            sign = a.get("cp")
            # 肌の色違いは多すぎるので外す。記号や矢印はエンジンにある
            if any("🏻" <= c <= "🏿" for c in sign) or not any(ord(c) >= 0x1F000 for c in sign):
                continue
            for key in (a.text or "").split("|"):
                key = key.strip()
                if key and sign not in emoji[key]:
                    emoji[key].append(sign)
    write_lookup("emoji", [(k, ";".join(v[:40])) for k, v in emoji.items() if v])

    def territories(name):
        return {t.get("type"): t.text for t in ET.parse(SRC / name).getroot().iter("territory")
                if t.get("alt") is None and re.fullmatch("[A-Z]{2}", t.get("type")) and t.get("type") not in ("ZZ", "XA", "XB")}

    japanese, names = territories("cldr-ja.xml"), territories("cldr-en.xml")
    flag = lambda code: "".join(chr(0x1F1E6 + ord(c) - 65) for c in code)
    write_lookup("countries", [(name, f"{names[code]};{flag(code)}") for code, name in japanese.items() if code in names])


def emoji_groups():
    """一覧に出す絵文字。種類の番号ごとに、決まった順で並べる。版は、古い iOS で出せないものを隠すために使う。"""
    items = [e for e in json.loads((SRC / "emojibase-ja.json").read_text("utf-8")) if e.get("group", 2) != 2]
    items.sort(key=lambda e: e["order"])
    write_lookup("emoji-groups", [(str(e["group"]), f"{e['version']}\t{e['emoji']}") for e in items])


def kaomoji():
    rows, everything = [], []
    for line in (SRC / "emoticon.tsv").read_text("utf-8").splitlines()[1:]:
        face, keys = line.split("\t")[:2]
        everything.append(face)
        rows += [(key, face) for key in keys.split()]
    write_lookup("kaomoji", rows + [(key, face) for key in ("かお", "かおもじ") for face in everything] + APPENDED)


# --- 自分で足す語と、分野の語


def extra():
    write_words("extra", [(reading, surface) for reading, surface, _ in EXTRA], "一般名詞")


def laws():
    words = []
    for path in sorted(SRC.glob("laws-*.json")):
        for law in json.loads(path.read_text("utf-8")).get("laws", []):
            info = law["revision_info"]
            title, kana = info.get("law_title") or "", info.get("law_title_kana") or ""
            if info.get("repeal_status", "None") == "None":
                words.append((re.sub(r"\s", "", kana), re.sub(r"（[^）]*）$", "", title)))
    write_words("laws", words, "固定句")


def it():
    words = [line.split("\t")[:2] for line in (SRC / "IDiME.tsv").read_text("utf-8-sig").splitlines() if "\t" in line]
    write_words("it", words, "一般名詞")


# --- 読みの補正: 濁点・半濁点・小さい字の付け忘れと、定番の誤り

# 定番の誤り。(打った読み, 正しい読み, 表記)
MISTAKES = [line.split() for line in """
こんにちわ こんにちは こんにちは
こんばんわ こんばんは こんばんは
ありがとお ありがとう ありがとう
おはよお おはよう おはよう
おめでとお おめでとう おめでとう
ふいんき ふんいき 雰囲気
うるおぼえ うろおぼえ うろ覚え
とうり とおり 通り
そのとうり そのとおり その通り
いちよう いちおう 一応
ぜいいん ぜんいん 全員
げいいん げんいん 原因
たいく たいいく 体育
たいくかん たいいくかん 体育館
ゆいつ ゆいいつ 唯一
せんたっき せんたくき 洗濯機
すいぞっかん すいぞくかん 水族館
つずき つづき 続き
つずく つづく 続く
つずける つづける 続ける
ちじむ ちぢむ 縮む
ちかずく ちかづく 近づく
かたずけ かたづけ 片付け
かたずける かたづける 片付ける
きずく きづく 気づく
はなじ はなぢ 鼻血
みじか みぢか 身近
こうり こおり 氷
とうい とおい 遠い
おうい おおい 多い
おうきい おおきい 大きい
おうさか おおさか 大阪
おうかみ おおかみ 狼
おとおさん おとうさん お父さん
おねいさん おねえさん お姉さん
きのお きのう 昨日
きょお きょう 今日
ほんとお ほんとう 本当
しゅみれーしょん しみゅれーしょん シミュレーション
こみにゅけーしょん こみゅにけーしょん コミュニケーション
あぼがど あぼかど アボカド
ばとみんとん ばどみんとん バドミントン
""".strip().splitlines()]
# 付け忘れたときに打つ字。「ぱ」は「は」のほか、1 つ手前の「ば」でも止まる
PLAIN = {**dict(zip("がぎぐげござじずぜぞだぢづでどばびぶべぼゔぁぃぅぇぉっゃゅょ",
                    "かきくけこさしすせそたちつてとはひふへほうあいうえおつやゆよ")),
         **{p: h + b for p, h, b in zip("ぱぴぷぺぽ", "はひふへほ", "ばびぶべぼ")}}


def mozc_words():
    """変換モデルに付いている辞書の、Mozc の分。読み → [(コスト, 表記)] (よく使う順)。"""
    data = (SRC / "lexicon.dict").read_bytes()
    if data[:8] != b"MTSMDICT":
        sys.exit("lexicon.dict の形式が違う")
    readings, surfaces, entries, size = struct.unpack_from("<4I", data, 20)
    at = 64
    tables = []
    for count in (readings + 1, readings + 1, readings):
        tables.append(struct.unpack_from(f"<{count}I", data, at))
        at += 4 * count
    pairs, at = at, at + 8 * entries
    offsets = struct.unpack_from(f"<{surfaces + 1}I", data, at)
    blob = at + 4 * (surfaces + 1)
    names = blob + (size + 3) // 4 * 4
    words = {}
    for i in range(readings):
        first, last = tables[1][i], tables[2][i]  # last から先は SudachiDict
        if first < last:
            reading = data[blob + tables[0][i]:blob + tables[0][i + 1]].decode()
            words[reading] = sorted(
                (cost, data[names + offsets[s]:names + offsets[s + 1]].decode())
                for s, cost in struct.iter_unpack("<Ii", data[pairs + 8 * first:pairs + 8 * last]))
    return words


def corrections():
    """打った読み TAB 正しい読み TAB 表記 TAB 印。印の * は、打った読みにもふつうの語があるもの。"""
    words = mozc_words()
    usual = {r: w[0][0] for r, w in words.items() if w[0][0] <= 5000}
    # 打ちかけの語を誤りとみなさないよう、よく使う語の途中までの読み
    starts = {r[:n] for r in usual for n in range(1, len(r))}
    found = collections.defaultdict(list)
    for reading, entries in words.items():
        cost = entries[0][0]
        if not 2 <= len(reading) <= 12 or not re.fullmatch("[ぁ-ゖー]+", reading) or reading[-1] == "っ" or cost > 4700:
            continue
        marks = [i for i, c in enumerate(reading) if c in PLAIN]
        if not 1 <= len(marks) <= 5:
            continue
        # 同音語は 2 つまで
        texts = [t for c, t in entries if c <= cost + 800 and (t != reading or c <= 3500)][:2]
        for typed in map("".join, itertools.product(*[c + PLAIN.get(c, "") for c in reading])):
            if typed == reading:
                continue
            own = words[typed][0][0] if typed in words else 99999
            is_word = own < cost + 1500 or typed in starts
            if is_word and cost > 4000 or len(typed) == 2 and cost > 3800:
                continue
            found[typed] += [(is_word or len(typed) == 2, cost, reading, t) for t in texts if len(t) > 1 or len(typed) > 2]
    rows = [(typed, f"{reading}\t{text}\t") for typed, reading, text in MISTAKES]
    for typed, items in found.items():
        rows += [(typed, f"{reading}\t{text}\t{'*' * weak}") for weak, _, reading, text in sorted(items)[:3]]
    write_lookup("corrections", rows)


def medical():
    """JMED-DICT mini の .xlsx。頻度の上位 10,000 行までが人手で確かめられている。"""
    import zipfile
    space = {"m": "http://schemas.openxmlformats.org/spreadsheetml/2006/main"}
    words = []
    for path in sorted((SRC / "jmed").rglob("*.xlsx")):
        with zipfile.ZipFile(path) as book:
            shared = []
            if "xl/sharedStrings.xml" in book.namelist():
                shared = ["".join(t.text or "" for t in si.iterfind(".//m:t", space))
                          for si in ET.fromstring(book.read("xl/sharedStrings.xml"))]
            rows = ET.fromstring(book.read("xl/worksheets/sheet1.xml")).iterfind(".//m:row", space)
            columns = None
            for number, row in enumerate(rows):
                cells = {}
                for cell in row:
                    value = "".join(t.text or "" for t in cell.iter() if t.tag.endswith("}v") or t.tag.endswith("}t"))
                    if cell.get("t") == "s":
                        value = shared[int(value)]
                    cells[re.sub(r"\d", "", cell.get("r"))] = value
                if columns is None:
                    names = {v.strip(): k for k, v in cells.items()}
                    if "出現形" in names and "出現形よみ" in names:
                        columns = names["出現形よみ"], names["出現形"]
                elif number <= 10000:
                    words.append((cells.get(columns[0], ""), cells.get(columns[1], "")))
    if not words:
        sys.exit("jmed/ の .xlsx に「出現形」「出現形よみ」の列が見つからない")
    write_words("medical", words, "一般名詞")


extra()
if have("JMdict_e.gz"):
    common = jmdict()
    if have("jawikt.jsonl.gz"):
        meanings(common)
if have("kradfile.gz", "kanjidic2.xml.gz"):
    kanji_parts()
if have("scowl"):
    english()
if have("cldr-ann-ja.xml", "cldr-annd-ja.xml", "cldr-ja.xml", "cldr-en.xml"):
    cldr()
if have("emojibase-ja.json"):
    emoji_groups()
if have("emoticon.tsv"):
    kaomoji()
if have("laws-0.json"):
    laws()
if have("IDiME.tsv"):
    it()
if have("lexicon.dict"):
    corrections()
if have("jmed"):
    medical()
