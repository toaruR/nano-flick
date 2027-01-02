# 辞書

`tools/make-dictionaries.py` が、配布元のデータ（2026 年 12 月に取得）から作ったファイル。どれも必要な列だけを抜き出し、並べ替えてある。
ここのファイルはコードの MIT ではなく、**表のとおり元データのライセンスに従う**。ライセンスの本文と著作権表示は `App/Licenses/` にある。

`build.sh` が `words/` を `.mdict` にし、`lookup/` を展開して、キーボードに入れる。どちらもメモリに写さず、ファイルのまま読む。

配布版と同じ加工済みファイルは [辞書データのリリース](https://github.com/toaruR/nano-flick/releases/tag/dictionary-data-v1.0.0-34) から取得できる。ZIP には iPhone の `.mdict`・語義表・索引と、Android の `words.mmap`、出典表、ライセンス、照合用の SHA-256 が入る。アカウントや購入は不要。コードの MIT やアプリの購入条件にかかわらず、辞書はファイルごとの条件で再利用できる。

| ファイル | 用途 | 元データ | ライセンス |
|---|---|---|---|
| `words/jmdict`、`lookup/translations` | 読み・表記を抽出して正規化し、よく使う語の英訳を短く整形 | [JMdict 日本語・英語版](https://www.edrdg.org/wiki/JMdict-EDICT_Dictionary_Project.html)（EDRDG） | CC BY-SA 4.0 |
| `lookup/kanji-parts` | KRADFILE の部品を抽出し、KANJIDIC2 の頻度・画数で並べ替え | [KRADFILE](https://www.edrdg.org/krad/kradinf.html)、[KANJIDIC2](https://www.edrdg.org/kanjidic/kanjidic2_dtdh.html)（EDRDG） | CC BY-SA 4.0 |
| `lookup/meanings` | よく使う見出しの日本語の語義を抽出・短縮。ビルド時に `meanings-sources.tsv` を生成し、各見出しの元ページを対応付ける | [日本語版ウィクショナリーの執筆者](https://ja.wiktionary.org/)／[kaikki.org の抽出データ](https://kaikki.org/jawiktionary/) | CC BY-SA 4.0。独自語義は MIT |
| `words/it` | 読みと表記を抽出・正規化して重複を除去 | [IDiME](https://github.com/ssvp003/IDiME)（ssvp003）、原資料は[情報処理学会 情報入試委員会「情報科全教科書用語リスト 第2版」](https://www.ipsj.or.jp/topics/20261022_wordlist-v2.html) | CC BY-SA 4.0 |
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

## EDRDG データの更新

毎月とストア版の提出前に [EDRDG の配布元](https://www.edrdg.org/wiki/JMdict-EDICT_Dictionary_Project.html) で `JMdict_e.gz`、`kradfile.gz`、`kanjidic2.xml.gz` の更新を確認する。最新版を取得し、取得日・配布 URL・SHA-256 を記録して、3 ファイルが揃ってから変換を実行する。語義にも反映する回では `jawikt.jsonl.gz` も揃える。

変換後は件数・語の代表例・部首検索・かな漢字変換を確認し、IPA と AAB の辞書・出典・ライセンスを照合する。`python3 tools/package-dictionary-release.py <Store IPA> <Play AAB> <辞書 ZIP>` で実際の配布物から ZIP を作る。既存版の ZIP は残し、新版と同じ加工済み辞書 ZIP を別のバージョン・ビルド番号で公開する。取得日や原本ハッシュが残っていない既存入力については、推定を記録値に使わない。

[EDRDG のライセンス](https://www.edrdg.org/edrdg/licence.html)と上流文書の写しは、アプリおよび加工辞書 ZIP に同梱する。Apple の標準 EULA にはオープンソースコンポーネントのライセンスを尊重する例外がある。ストア配布版への条件と、独立した辞書データの再利用条件を区別し、独立 ZIP にログイン・購入・暗号化などの制限を付けない。正式提出時は適用されるストア条件と最終配布物を改めて照合する。
