# 今の状態

作業を始めるときに読み、終えるときに同じ変更の中で書き換える。事実と決定だけを書く。
最終更新：2026-12-26

## できていること

- Rust のコア 5 クレート（`squircle-proto`、`squircle-net`、`squircle-client`、
  `squircle-engine`、`squircle-ffi`）が main にある
- テストは 147 件（単体 145、文書内 2）。Linux で全件合格。macOS（arm64）で確認したのは、
  チャンネルの状態管理を入れる前の 117 件
- `squircle-client` は、参加しているチャンネルの参加者、権限の記号、トピックと、自分の
  ニックネームの変更を追う（`Session::channels()`）
- macOS アプリの最初の骨組みが `apps/macos` にある（D13、D14）。接続先を入力して接続し、
  受信を表示し、1 行送れる。見た目は仮のもの
- アプリのテストは 28 件（Swift Testing）。macOS（arm64）、Swift 6.4.4、Swift 6 の言語モードで、
  警告なしでコンパイルでき、全件合格（コンパイラを直接呼んで確認）
- CI（GitHub Actions）は書式、clippy、テスト、Swift バインディングの生成を実行する
- 生成した Swift バインディングは macOS で警告なしにコンパイルでき、Swift から接続、
  送信、切断までが手元の代役サーバーに対して動いた（手順は README）

## まだ確認していないこと

- 実際の IRC サーバーへの接続（これまでの確認はすべて手元の代役サーバー）
- アプリの画面の動き（起動して操作する確認はまだ）
- Windows でのビルド（TLS の暗号ライブラリ aws-lc-rs を含む）

## まだ無いもの

- macOS アプリのデザイン、複数のチャンネルや接続の表示、設定の保存、アプリのバンドル
- macOS アプリの CI（今の CI は Linux だけで、Swift のコードはビルドしていない）
- Windows アプリ
- チャンネルの状態を UI に渡す API（`squircle-ffi`。今は該当する出来事を渡していない。D12）
- 再接続の方針、定期的な PING（`squircle-client`）
- 設定とログの保存（`squircle-store`）
- 仕様書
- 依存の脆弱性とライセンスの検査

## ユーザーの判断を待っていること

- ライセンスの選択
- すでに追加した依存（tokio、rustls、tokio-rustls、rustls-platform-verifier、
  encoding_rs、uniffi、テスト用の rcgen）の事後の承認
- SASL 認証に失敗したときに、認証なしで接続を続けることを許すか（今は切断する。D5）
- アプリの最低 OS を macOS 14 としたこと（D13）
- README の言語の置き方（D11）と、この `docs/ai/` を日本語だけで書くこと

## 次の作業の候補

- macOS アプリのデザインをユーザーと決める
- チャンネルの状態を UI に渡す API の案を作り、ユーザーに示す（D12）
