# NanoFlick（試作・仮の名前）

iPhone 用の 12 キーフリックキーボード。変換には、小さな AI 変換モデル [mitsume-v1-nano](https://huggingface.co/sizumita/mitsume-v1-nano) を使う。変換は端末の中だけで行い、通信もフルアクセスも要らない。

## できること

- フリックでのかな、英字、数字と記号の入力、「小゛゜」での濁点など
- 打っている間の自動変換、候補選び（「変換」キーか候補のタップ）、確定
- 候補がないときの、メモリと変換時間の表示（試作の確認用）

文節の区切り直し、ユーザー辞書、学習、絵文字、カーソル移動、盤面の調整は、まだない。

## 構成

| 場所 | 中身 |
|---|---|
| `Core/` | 配列、かなの処理、未確定と候補の管理。UIKit に依存しない |
| `Engine/` | 変換エンジンの窓口と、エンジンのメモリを減らす変更（`lite.patch`） |
| `Keyboard/` | キーボード本体 |
| `App/` | 案内のアプリと、ライセンスの表示 |

## 確かめ方

- 入力の処理: `swift test --package-path Core`
- 本物のモデルとの組み合わせ（Linux と Docker）: `tools/try.sh <エンジン> <モデル> [例文]`

## ビルド

Mac で `bash build.sh` を実行すると、署名のない `build/NanoFlick-unsigned.ipa` ができる。モデル（約 177MB）とエンジンは、版を固定して取得する。CircleCI（`.circleci/config.yml`、push で動く）か Codemagic（`codemagic.yaml`、手動）でも作れる。

## ライセンス

このリポジトリのコードは [MIT](LICENSE)。`Engine/lite.patch` は mitsume-engine を変更したもので、Apache-2.0。
モデル、辞書、使っているライブラリの条件は `App/Licenses/` にあり、アプリの中でも読める。

- 変換エンジン・モデル: mitsume-engine、mitsume-v1-nano（Apache-2.0、`apache-2.0.txt`）
- 計算ライブラリ: ggml（MIT）
- 辞書のデータ: Mozc（BSD ほか）、SudachiDict（Apache-2.0。UniDic と NEologd を含む）、Unicode CLDR（Unicode License）
