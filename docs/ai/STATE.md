# 今の状態

作業を始めるときに読み、終えるときに同じ変更の中で書き換える。事実と決定だけを書く。
最終更新：2026-12-26

## できていること

- Rust のコア 5 クレート（`squircle-proto`、`squircle-net`、`squircle-client`、
  `squircle-engine`、`squircle-ffi`）が main にある
- テストは 117 件（単体 115、文書内 2）。Linux の CI と macOS（arm64）の両方で全件合格
- CI（GitHub Actions）は書式、clippy、テスト、Swift バインディングの生成を実行する
- 生成した Swift バインディングは macOS で警告なしにコンパイルでき、Swift から接続、
  送信、切断までが手元の代役サーバーに対して動いた（手順は README）

## まだ確認していないこと

- 実際の IRC サーバーへの接続（これまでの確認はすべて手元の代役サーバー）
- Xcode のプロジェクトからの利用
- Windows でのビルド（TLS の暗号ライブラリ aws-lc-rs を含む）

## まだ無いもの

- macOS アプリ（`apps/macos`）と Windows アプリ
- チャンネルと参加者の状態管理、再接続の方針、定期的な PING（`squircle-client`）
- 設定とログの保存（`squircle-store`）
- 仕様書
- 依存の脆弱性とライセンスの検査

## ユーザーの判断を待っていること

- ライセンスの選択
- すでに追加した依存（tokio、rustls、tokio-rustls、rustls-platform-verifier、
  encoding_rs、uniffi、テスト用の rcgen）の事後の承認
- SASL 認証に失敗したときに、認証なしで接続を続けることを許すか（今は切断する。D5）
- macOS アプリを Swift Package Manager の構成で作るか、Xcode を使うか
- README の言語の置き方（D11）と、この `docs/ai/` を日本語だけで書くこと

## 次の作業の候補

- macOS アプリの最小の骨組み（接続し、受信を表示し、1 行送る）
- `squircle-client` のチャンネルと参加者の状態管理
