# Squircle

macOS と Windows のための、軽量で高速な IRC クライアントです。

## 構成

共通の処理を Rust のコアにまとめ、画面は OS ごとのネイティブ UI で作ります。
macOS は SwiftUI/AppKit、Windows は WinUI 3 を想定しています。

コアは機能ごとに独立したクレートに分けます。依存は下の表の上から下への一方向だけで、
上のクレートは下のクレートを知りません。そのため、一部を差し替えても他に波及しません。

| クレート | 役割 | 状態 |
| --- | --- | --- |
| `squircle-proto` | メッセージの解析と組み立て、名前の大文字小文字の対応。I/O なし、依存なし | 実装済み |
| `squircle-net` | 行の切り出し、文字コード変換（ISO-2022-JP などを含む）、TCP/TLS 接続 | 実装済み |
| `squircle-client` | 接続登録、機能の交渉、SASL 認証、チャンネルと参加者の状態管理、再接続の方針。I/O なし | 一部実装済み（接続登録、機能の交渉、SASL 認証まで） |
| `squircle-engine` | 接続と状態機械をつないで実行し、命令の受け口と出来事の通知を提供 | 実装済み |
| `squircle-store` | 設定とログの保存 | 予定 |
| `squircle-ffi` | UI に公開する API。Swift と C# から呼び出す境界（UniFFI でバインディングを生成） | 実装済み（Rust 側。Swift からの利用は未確認） |

```
crates/   Rust のコア（上の表のクレート）
apps/     OS ごとのアプリ（予定: apps/macos、apps/windows）
```

## 開発

Rust 1.85 以降と、C コンパイラ（TLS の暗号ライブラリのビルドに使用）が必要です。

```sh
cargo test --workspace
cargo clippy --workspace --all-targets -- -D warnings
cargo fmt --all --check
```

Swift のバインディング（`SquircleCore` モジュール）は次の手順で生成します。
macOS ではライブラリの拡張子が `.dylib` になります。

```sh
cargo build -p squircle-ffi
cargo run -p squircle-ffi --features bindgen --bin uniffi-bindgen -- \
    generate --language swift --out-dir target/bindings/swift \
    target/debug/libsquircle_ffi.dylib
```

実際のサーバーで動作を確かめるには、付属の例を使います。受信した内容が表示され、
標準入力に打った行がそのまま IRC コマンドとして送られます。

```sh
cargo run -p squircle-engine --example connect -- irc.libera.chat <ニックネーム> '#チャンネル'
```
