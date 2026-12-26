# 開発の記録

[English](changelog.md) | 日本語

新しいものを上に書きます。

## 2026-12-26

- macOS アプリの最初の骨組みを `apps/macos` に追加しました。Swift のパッケージで、
  テスト済みのセッションのモジュール、接続のフォーム、読み書きの画面があります。
  Rust のコアを XCFramework にまとめる `scripts/build-apple-core.sh` も追加しました。
- `squircle-client` が、参加しているチャンネルの状態（参加者、その権限の記号、トピック）と、
  接続登録後の自分のニックネームの変更を追うようになりました。新しい出来事は、まだ
  `squircle-ffi` からは公開していません。
- 文書：英語の README（`README.md`）を追加し、日本語は `README_ja.md` に移しました。
  この記録と、`docs/ai/` の引き継ぎの記録を追加しました。
- 文書：生成した Swift バインディングをコンパイルする手順を、確認した内容で記載しました。
  `AGENTS.md` と `AGENTS-miru.md` を `.gitignore` に加えました。(#6)
- `squircle-ffi` を追加：ネイティブ UI から使う API。Swift バインディングは UniFFI で生成します。(#5)
- `squircle-engine` を追加：接続の上でセッションを動かし、命令の受け口と出来事の通知を
  提供します。`connect` の例を含みます。(#4)
- `squircle-client` を追加：接続登録、機能の交渉、SASL PLAIN。I/O を持たない状態機械です。(#3)
- `squircle-net` を追加：行の切り出し、文字コード変換、TCP/TLS 接続。(#2)
- ワークスペースと `squircle-proto` を作成：メッセージの解析と組み立て、
  名前の大文字小文字の対応。(#1)
