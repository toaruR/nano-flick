# 辞書

`tools/make-dictionaries.py` が、配布元のデータ（2026 年 12 月に取得）から作ったファイル。どれも必要な列だけを抜き出し、並べ替えてある。
ここのファイルはコードの MIT ではなく、**表のとおり元データのライセンスに従う**。ライセンスの本文と著作権表示は `App/Licenses/` にある。

`build.sh` が `words/` を `.mdict` にし、`lookup/` を展開して、キーボードに入れる。どちらもメモリに写さず、ファイルのまま読む。

| ファイル | 用途 | 元データ | ライセンス |
|---|---|---|---|
| `words/jmdict`、`lookup/translations` | 語、カタカナ語、英字で書く語、英訳 | [JMdict](https://www.edrdg.org/wiki/index.php/JMdict-EDICT_Dictionary_Project)（EDRDG） | CC BY-SA 4.0 |
| `lookup/kanji-parts` | 部首から漢字を探す | [KRADFILE](https://www.edrdg.org/krad/kradinf.html)、[KANJIDIC2](https://www.edrdg.org/wiki/index.php/KANJIDIC_Project)（EDRDG） | CC BY-SA 4.0 |
| `lookup/meanings` | 候補の意味 | [ウィクショナリー日本語版](https://ja.wiktionary.org/)（[kaikki.org](https://kaikki.org/jawiktionary/) の抽出データ。見出しは JMdict のよく使う語に絞った） | CC BY-SA 4.0 |
| `words/it` | IT 用語 | [IDiME](https://github.com/ssvp003/IDiME) | CC BY-SA 4.0 |
| `words/laws` | 法律名 | [e-Gov 法令検索](https://laws.e-gov.go.jp/)（デジタル庁）を加工 | 公共データ利用規約 1.0 |
| `lookup/english` | 英単語の続き | [SCOWL](http://wordlist.aspell.net/) 2020.12.07 | 独自の許諾（`scowl.txt`） |
| `lookup/emoji`、`lookup/countries` | 絵文字、国名 | [Unicode CLDR](https://github.com/unicode-org/cldr) 47 | Unicode License v3 |
| `lookup/emoji-groups` | 絵文字の一覧の種類と並び | [emojibase-data](https://github.com/milesj/emojibase) 16.0.3 の `ja/data.json` | MIT（`emojibase.txt`） |
| `lookup/kaomoji` | 顔文字 | [Mozc](https://github.com/google/mozc) の `src/data/emoticon/emoticon.tsv`（83e3c2b） | BSD-3-Clause（`mozc.txt`） |
| `lookup/corrections` | 濁点や小さい字の付け忘れの補正 | 変換モデル [mitsume-v1-nano](https://huggingface.co/sizumita/mitsume-v1-nano) の `lexicon.dict` のうち、Mozc の辞書の分（よく使う語に絞った）。定番の誤りは `tools/make-dictionaries.py` の `MISTAKES` | Mozc の辞書の条件（`mozc-dictionary.txt`） |
| `words/extra` | 元データにない語（「(笑)」など。`tools/make-dictionaries.py` の `EXTRA`。意味は `lookup/meanings` に、後ろに添えるだけの読みは `lookup/kaomoji` に入る） | このリポジトリで書いたもの | MIT |
| `radicals.tsv` | 部首の呼び名 | このリポジトリで書いたもの | MIT |

- SudachiDict は、変換モデルに付いている辞書にもう入っているので、ここにはない。
- 医療用語（JMED-DICT mini、奈良先端大、CC BY 4.0）は、まだ入っていない。[配布ページ](https://sip3-d2.naist.jp/jmed-dict.html)から手に入れた `.xlsx` を元データのフォルダーの `jmed/` に置いて作り直すと、`words/medical` ができる。

## 作り直し方

元データを 1 つのフォルダーに置いて `python3 tools/make-dictionaries.py <フォルダー> Dictionaries` を実行する。足りない元データの分は飛ばし、前のファイルを残す。

| 置く名前 | 入手先 |
|---|---|
| `JMdict_e.gz`、`kradfile.gz` | `http://ftp.edrdg.org/pub/Nihongo/` |
| `kanjidic2.xml.gz` | `http://www.edrdg.org/kanjidic/` |
| `jawikt.jsonl.gz` | `https://kaikki.org/jawiktionary/raw-wiktextract-data.jsonl.gz` |
| `IDiME.tsv` | IDiME のリポジトリ |
| `laws-0.json`、`laws-500.json`、… | `https://laws.e-gov.go.jp/api/2/laws?limit=500&offset=0&law_type=Act` |
| `lexicon.dict` | `build.sh` が `model/` に取得するもの |
| `emoticon.tsv` | Mozc のリポジトリ |
| `emojibase-ja.json` | npm の `emojibase-data` 16.0.3 の `ja/data.json` |
| `scowl/` | SCOWL を展開したもの |
| `cldr-ann-ja.xml`、`cldr-annd-ja.xml`、`cldr-ja.xml`、`cldr-en.xml` | CLDR の `common/annotations/ja.xml`、`common/annotationsDerived/ja.xml`、`common/main/ja.xml`、`common/main/en.xml` |
