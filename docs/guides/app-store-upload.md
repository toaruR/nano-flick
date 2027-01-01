---
type: guide
owner: ai
---

# iOS の署名と App Store Connect へのアップロード

LAN の Mac で Xcode 26.6 を選び、iOS アプリとキーボード拡張を同じ会社チームで署名する。Apple Developer Program の承認後に、会社アカウントで登録・アップロードを行う。

## Apple 側の登録

1. Certificates, Identifiers & Profiles で、アプリとキーボード拡張それぞれの明示的な App ID を登録する。プロジェクトの現在の値は `app.nanoflick.ios` と `app.nanoflick.ios.keyboard`。正式な ID が異なる場合は、`project.yml` の両ターゲットを更新し、拡張の ID をアプリの ID で始める。
2. App Group を登録し、両方の App ID に割り当てる。現在の値は `group.app.nanoflick.ios`。変更する場合は `NanoFlick.entitlements` と `Core/Sources/NanoFlickCore/SharedFolder.swift` の値をそろえる。
3. App Store Connect に、登録したアプリの Bundle ID で iOS アプリを作成する。商品 ID は `Entitlement.swift` と `NanoFlick.storekit`、App Store Connect の間でそろえる。提出する版とビルド番号は `project.yml` で決める。
4. Xcode の Settings → Accounts で会社アカウントに入り、対象チームを確認する。Archive と配布には Apple が管理する自動署名を使う。

[App Groups の設定](https://developer.apple.com/documentation/xcode/configuring-app-groups) · [App Store Connect 用のプロファイル](https://developer.apple.com/help/account/provisioning-profiles/create-an-app-store-provisioning-profile/)

## Mac で Archive を作る

リポジトリの iOS ルートで実行する。Xcode 26.6 の実際のインストール先を `DEVELOPER_DIR` に設定する。Mac 全体の Xcode 選択は変えなくてよい。

```bash
export DEVELOPER_DIR=/Applications/Xcode-26.6.app/Contents/Developer
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version
```

`xcodebuild -version` で 26.6 を確認する。専用の作業ツリーで `bash build.sh` を実行し、iPhone 用のエンジン、モデル、辞書と Xcode プロジェクトを生成する。シミュレータ用のビルドで使った `build/lib` は、このあと置き換えない。

```bash
bash build.sh
read -r -p 'Apple Developer Team ID: ' NANOFLICK_TEAM_ID
test -n "$NANOFLICK_TEAM_ID" && xcodebuild \
  -project NanoFlick.xcodeproj -scheme NanoFlick -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build/store-device \
  -archivePath "$PWD/build/NanoFlick-Store.xcarchive" \
  NANOFLICK_STORE=STORE CODE_SIGN_STYLE=Automatic \
  DEVELOPMENT_TEAM="$NANOFLICK_TEAM_ID" \
  -allowProvisioningUpdates archive
```

`NANOFLICK_STORE=STORE` は、アプリと拡張の両方で課金対象の機能を切り替える。Archive が成功したら両バンドルの署名済み entitlement に同じ App Group があることを確かめる。

```bash
APP="$PWD/build/NanoFlick-Store.xcarchive/Products/Applications/NanoFlick.app"
for bundle in "$APP" "$APP/PlugIns/Keyboard.appex"; do
  codesign --verify --strict "$bundle"
  codesign -d --entitlements :- "$bundle"
  /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$bundle/Info.plist"
  /usr/libexec/PlistBuddy -c 'Print :CFBundleDevelopmentRegion' "$bundle/Info.plist"
  plutil -lint "$bundle/PrivacyInfo.xcprivacy"
done
```

## 検証とアップロード

1. Xcode 26.6 で `build/NanoFlick-Store.xcarchive` を開く。Organizer → Archives でチーム、版、ビルド番号を確認し、Validate App を実行する。
2. Distribute App → App Store Connect → Upload を選ぶ。審査にも使う場合は App Store Connect 向けの配布を選ぶ。アップロード後、App Store Connect でビルドが処理を終えたことを確認する。
3. TestFlight の内部配布で、実機のフルアクセスをオフにしてキーボードを開く。入力・変換、登録・削除した辞書、QWERTY などの設定、背景画像と学習の消去が届くことを確認する。フルアクセスをオンにしたときの振動も確認する。
4. サンドボックスで、体験前・体験中・期限切れ・購入済みの盤面調整と背景画像の変更、購入の復元を確認する。通常ビルドでは、購入 UI が表示されず、App Group を持たない署名でフルアクセスをオンにすると辞書がクリップボード経由で届くことを確かめる。

[Xcode から配布する手順](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases/) · [App Store Connect でビルドを確認する手順](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds)
