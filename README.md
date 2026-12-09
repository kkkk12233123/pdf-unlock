# PDFロック解除（iPad アプリ）

パスワード付きの PDF を読み込むと、ロックを外した PDF を作る iPad 用アプリです。
App Store を通さず、IPA ファイルを自分で署名してインストール（サイドロード）する前提で作っています。

<img src="PDFUnlock/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="96" alt="アイコン">

## できること

| PDF の種類 | 動作 |
| --- | --- |
| **閲覧パスワード付き**（開くときにパスワードを聞かれる） | パスワードを入力すると、パスワードなしで開ける PDF を作ります |
| **権限パスワードのみ**（開けるが印刷・コピー・編集が禁止） | パスワードなしで制限を外します |
| 保護なし | 「ロックがかかっていません」と表示します |

- 複数ファイルをまとめて処理できます。ファイル App からのドラッグ＆ドロップ、他アプリの共有メニュー（「PDFロック解除」）からも受け取れます。
- 解除した PDF は「ファイル」App の **このiPad内 › PDFロック解除** に `元の名前_unlocked.pdf` として保存されます。各行の「表示」「共有」「保存」ボタンから、他のアプリや iCloud Drive にも送れます。
- 通信は一切しません。PDF もパスワードも iPad の外には出ません。
- 対応する暗号方式: AES-256 / AES-128 / RC4（128bit・40bit）。いずれも自動テストで確認しています。

### できないこと

**開くためのパスワードが分からない PDF は解除できません。**
閲覧パスワード付きの PDF は、本文そのものがパスワードから作った鍵で暗号化されているため、パスワードなしでは中身を取り出せません（現在主流の AES-256 では総当たりも現実的ではありません）。一方、権限パスワードだけの PDF は本文を開くための鍵がファイル内で得られるため、パスワードなしで制限を外せます。

## IPA の入手

1. この GitHub リポジトリの **Actions** タブ → **Build iPad app (IPA)** を開く
2. 緑のチェックが付いた最新の実行を開き、下部の **Artifacts** から `PDFUnlock-ipa` をダウンロード
3. ダウンロードした zip を展開すると `PDFUnlock.ipa` が出てきます

`v1.0.0` のようなタグを push すると、**Releases** にも IPA が添付されます（ログインなしでダウンロード可）。

## iPad へのインストール

IPA は未署名です。インストール時に、以下のツールが自分の Apple ID で署名します。

- **Sideloadly**（Windows / Mac）: iPad を USB で接続 → IPA をドラッグ → Apple ID を入力 → Start
- **AltStore**: AltStore の「My Apps」→「＋」→ IPA を選択

インストール後、iPad 側で次の設定が必要です。

- 「設定 › 一般 › VPNとデバイス管理」で、自分の Apple ID の開発元を「信頼」
- iPadOS 16 以降は「設定 › プライバシーとセキュリティ › デベロッパモード」をオン（再起動あり）

無料の Apple ID で署名した場合、アプリは 7 日で期限切れになるため、そのつど再署名（再インストール）が必要です。

## 使い方

1. アプリを開いて **PDFを選択** をタップし、PDF を選ぶ（複数可）
2. 開くためのパスワードが必要な PDF では入力画面が出るので、パスワードを入力して **ロックを解除**
3. 結果の行の **表示 / 共有 / 保存** から使う（ファイル App にも自動保存済み）

## 仕組み

- Apple 標準の PDFKit で読み込み、パスワードで復号したあと、暗号化オプションを付けずに保存し直します（注釈・リンク・しおりはそのまま残ります）。
- 保存後に読み直して「暗号化されていない・ページ数が元と同じ」ことを確認し、うまくいかない場合は次の方法に自動で切り替えます。
  1. 全ページを新しい文書にコピーして保存（しおりは残らない）
  2. ページの内容を新しい PDF に描き直す（注釈・リンク・入力フォームは残らない）

  これらの予備の方法が使われた場合は、結果の行にその旨を表示します。

```
PDFUnlock/
  Core/PDFUnlocker.swift     解除処理（UI 非依存）
  Store/UnlockStore.swift    取り込み・バックグラウンド処理・保存
  Views/                     画面（SwiftUI）
  Support/Presenter.swift    共有シート・保存・プレビュー
PDFUnlockTests/              iPad シミュレーターで動く自動テストと、テスト用の暗号化 PDF
project.yml                  Xcode プロジェクト定義（XcodeGen）
.github/workflows/           IPA を作る GitHub Actions
```

## 開発（Mac がある場合）

```bash
brew install xcodegen
```

```bash
xcodegen generate && open PDFUnlock.xcodeproj
```

- iPadOS 15 以降に対応。iPhone でも動きます。
- テスト用 PDF の作り直し: `scripts/make_fixtures.py`（pikepdf・reportlab が必要）
- アイコンの作り直し: `scripts/make_icon.py`（Pillow が必要）

## 注意

自分で作成した PDF や、ロックを外す権利・許可のある PDF に対して使ってください。
