# Squircle

[English](README.md) | 日本語

軽量で高速な IRC クライアントです。最初に macOS 版を作っており、Windows 版は計画中です。

現在のバージョンは 0.2.0 です。配布はソースコードだけで、ダウンロードしてすぐ使える
アプリはありません。下の手順で、ご自分の Mac でビルドしてください。Squircle は
[Apache License 2.0](LICENSE) で公開している自由なソフトウェアです。

## ソースから macOS アプリをビルドする

必要なもの：

- macOS 14 以降の Mac。ビルドして使ったことがあるのは、Apple シリコンの macOS 27.3 です。
  それより古い macOS と Intel の Mac では試していません。
- Xcode 26 以降。Command Line Tools だけでは足りず、Xcode 本体が必要です（試したのは
  Xcode 27.3）。入れたあとに 1 度 Xcode を開いて、初期設定を済ませてください。
- Rust 1.88 以降。[rustup](https://rustup.rs/) で入れます。

ターミナルで次を実行します。

```sh
git clone https://github.com/miru/squircle.git
cd squircle
scripts/build-macos-app.sh
open target/Squircle.app
```

このスクリプトが、Rust のコア、続いてアプリ `target/Squircle.app` をビルドします。
初回は Rust の依存ライブラリをダウンロードするので、数分かかります。アプリを残しておくには、
「アプリケーション」フォルダにドラッグしてください。

この方法で作ったアプリについて、知っておいていただきたいこと：

- 署名は、ビルドした Mac だけで通用するもの（ad hoc 署名）で、Apple の公証は受けていません。
  ビルドした Mac では普通に開けます。ほかの Mac にコピーすると、その Mac の持ち主が
  「システム設定」の「プライバシーとセキュリティ」で許可する（「このまま開く」）まで、macOS は
  開きません。
- 元になったソフトウェアのライセンス文を `Contents/Resources` に含みます。ビルドした Mac の
  ソースファイルのパスは含みません。
- サーバーのパスワードは macOS のキーチェーンに保存します。ビルドのたびに署名が変わるため、
  ビルドし直したあとに、キーチェーンを読む許可を macOS がもう一度尋ねることがあります。
- TLS を使わない設定のサーバーにパスワードを送る前に、アプリが確認します。了承するまで接続
  しません。確認はサーバーごとに 1 回で、サーバーのアドレスかポートを変えるともう一度尋ねます。
  `/msg NickServ identify …` のように打ったパスワードも、同じように了承するまで送りません（毎回
  尋ねます）。見分けられるのはよくある書き方だけなので、これに頼らず、サーバーが対応していれば
  TLS を使ってください。
- 更新するには、`git pull` のあと、このスクリプトをもう一度実行します。

## 入力欄のコマンド

`/` で始まる行はコマンドです。チャンネル名を省くと、読んでいるチャンネルが対象になります。

| コマンド | 動き |
| --- | --- |
| `/me <動作>` | 動作として発言します |
| `/msg <相手> <文>` | ページを開かずに送ります |
| `/query <ニックネーム> [文]` | その人との会話のページを開きます |
| `/topic [#チャンネル] [トピック]` | トピックを変えます。トピックを省くと今のトピックを尋ねます |
| `/part [#チャンネル] [理由]` | チャンネルから抜けます |
| `/kick [#チャンネル] <ニックネーム> [理由]` | 人をチャンネルから外します |
| `/invite <ニックネーム> [#チャンネル]` | 人をチャンネルに招きます |
| `/notice <相手> <文>` | NOTICE を送ります |
| `/away [理由]` | 離席を知らせます。理由を省くと離席を取り消します |
| `/quit [理由]` | サーバーから切断します |
| `/quote <行>`、`/raw <行>` | 行を打ったとおりにサーバーへ送ります |

ほかのコマンド（`/join`、`/nick`、`/mode`、`/whois` など）は、打ったとおりにサーバーへ送ります。
`//` で始めると、`/` で始まる文を発言できます。

1 行に収まらない長い発言は、5 行までに分けて送ります。それより長いときは送らず、入力欄に残します。
続けてたくさん送ると、6 件目からは 2 秒に 1 件ずつ送ります。サーバーに切断されることを防ぐためです。

### リンク

発言とトピックの中の、`http://` か `https://` で始まるアドレスはクリックで開けます。リンク先は、
表示されている文字列と必ず同じです。別のアドレスと見間違えるおそれのあるものは、ただの文字の
ままにします。クリックするまでは、何も読み込みません。

### 入力を助けるキー

- `↑` と `↓`：そのページで前に送った文を呼び出します。履歴はアプリを終了すると消えます
- `Tab`：打ちかけのニックネームやチャンネル名を補います。もう一度押すと次の候補に移ります

### コマンドを打たずに使う

表のコマンドと `/join`、`/nick`、`/mode`、`/whois` は、メニューからも実行できます。入力が要るものは
ダイアログが開きます。

- 入力欄の左のボタン：そのページで使えるコマンドのすべて
- メニューバーの「サーバー」「チャンネル」「会話」
- ユーザーの一覧で人を右クリック：会話、送信、NOTICE、情報を調べる、権限の変更、チャンネルから
  外す。ダブルクリックで会話を開きます
- 左の一覧でサーバー、チャンネル、会話を右クリック

## ライセンス

Copyright 2026 The Squircle Authors

Squircle のライセンスは Apache License, Version 2.0 です。[LICENSE](LICENSE) をご覧ください。

アプリは、それぞれのライセンス（MIT、Apache-2.0、BSD-3-Clause、ISC、MPL-2.0、Unicode-3.0、
CDLA-Permissive-2.0）で公開されているオープンソースの Rust クレートを使ってビルドします。
`deny.toml` の一覧に無いライセンスの依存が入っていないことを、変更のたびに
`cargo deny check` で確かめています。どのクレートがどのライセンスかは `cargo deny list` で
表示できます。

## 構成

共通の処理を Rust のコアにまとめ、画面は OS ごとのネイティブ UI で作ります。
macOS は SwiftUI/AppKit、Windows は WinUI 3 を想定しています。

コアは機能ごとに独立したクレートに分けます。依存は下の表の上から下への一方向だけで、
上のクレートは下のクレートを知りません。そのため、一部を差し替えても他に波及しません。

| クレート | 役割 | 状態 |
| --- | --- | --- |
| `squircle-proto` | メッセージの解析と組み立て、名前の大文字小文字の対応。I/O なし、依存なし | 実装済み |
| `squircle-net` | 行の切り出し、文字コード変換（ISO-2022-JP などを含む）、TCP/TLS 接続 | 実装済み |
| `squircle-client` | 接続登録、機能の交渉、SASL 認証、チャンネルと参加者の状態管理。I/O なし | 実装済み |
| `squircle-engine` | 接続と状態機械をつないで実行し、命令の受け口と出来事の通知を提供。切れた接続に気づき、接続し直す | 実装済み |
| `squircle-store` | 設定とログの保存 | 予定 |
| `squircle-ffi` | UI に公開する API。Swift と C# から呼び出す境界（UniFFI でバインディングを生成） | 実装済み（Swift からの利用を macOS で確認済み。チャンネルの参加者はまだ公開していない。C# は未着手） |

```
crates/       Rust のコア（上の表のクレート）
apps/macos/   macOS アプリ。Swift のパッケージ（最初の骨組み）
apps/         OS ごとのアプリ（予定: apps/windows）
scripts/      ビルドの補助
```

macOS アプリも同じようにモジュールに分け、それぞれ上のモジュールだけに依存します。

| モジュール | 役割 |
| --- | --- |
| `SquircleCoreFFI` | Rust のコアを静的ライブラリ（XCFramework）にしたもの。生成物 |
| `SquircleCore` | コアの API の Swift 側。UniFFI が生成 |
| `SquircleServers` | 保存したサーバー、その保存先のファイル、キーチェーンへのパスワードの保管。画面を含まず、キーチェーンそのもの以外はテストで確かめる |
| `SquircleSession` | 1 つの接続が表示する内容と、受け付ける入力。画面を含まず、テストで確かめる |
| `SquircleWorkspace` | 保存したサーバーと、それぞれの接続。複数のサーバーに同時に接続できる。すべてのページの最近の発言もここで持つ。画面を含まず、テストで確かめる |
| `SquircleSettings` | アプリ全体の設定（言語、ライトとダーク、配色のテーマ、会話のフォント）、日英の文言、設定の保存。画面を含まず、テストで確かめる |
| `SquircleUI` | 画面 |
| `Squircle` | アプリの入口 |

## 開発

Rust 1.88 以降と、C コンパイラ（TLS の暗号ライブラリのビルドに使用）が必要です。
検査には [cargo-audit](https://crates.io/crates/cargo-audit) と
[cargo-deny](https://crates.io/crates/cargo-deny) も使います。最初に 1 度、
`cargo install --locked cargo-audit cargo-deny` で入れてください。

開発は `develop` ブランチで進めます。作業用のブランチは `develop` から作り、プルリクエストは
`develop` に向けて開きます。`main` ブランチはリリース専用で、リリースのときに `develop` の
内容を入れます。どちらのブランチにも直接はコミットしません。

プルリクエストを開く前に、自分の機械で検査を実行し、結果をプルリクエストに書きます。
次のスクリプトが、書式、静的解析、テスト、Swift のバインディングの生成、依存関係の監査を
まとめて実行します。Linux と macOS で動きます。

監査では `cargo audit` と `cargo deny check` を実行します。`Cargo.lock` のクレートに既知の
脆弱性があるとき、依存関係のライセンスが `deny.toml` の一覧に無いとき、crates.io 以外から
取得するクレートがあるときに失敗します。どちらも脆弱性のデータベースを取得するので、
この段階にはネットワークが必要です。失敗したら原因を直します（多くはクレートの更新）。
例外は、ユーザーの同意を得てから、理由を添えて `deny.toml` に書きます。

```sh
scripts/check.sh
```

GitHub Actions も、プルリクエストごとと、`develop` と `main` へのプッシュごとに、同じ
スクリプトを実行します（`.github/workflows/ci.yml`）。このスクリプトもワークフローも、
macOS アプリのビルドとテストは行いません。それらは、下の手順で Mac で実行します。

個別に実行する場合は次のとおりです。

```sh
cargo test --workspace
cargo clippy --workspace --all-targets -- -D warnings
cargo fmt --all --check
```

Swift のバインディング（`SquircleCore` モジュール）は次の手順で生成します。
macOS ではライブラリの拡張子が `.dylib` になります。生成の途中で `cargo metadata` が
動くため、依存クレートが取得済みである必要があります。

```sh
cargo build -p squircle-ffi
cargo run -p squircle-ffi --features bindgen --bin uniffi-bindgen -- \
    generate --language swift --no-format --out-dir target/bindings/swift \
    target/debug/libsquircle_ffi.dylib
```

生成されるのは `SquircleCore.swift`、`SquircleCoreFFI.h`、`SquircleCoreFFI.modulemap` の
3 つです。Swift のプログラムからは、次のようにコンパイルして使えます。

```sh
swiftc -I target/bindings/swift \
    -Xcc -fmodule-map-file=target/bindings/swift/SquircleCoreFFI.modulemap \
    target/bindings/swift/SquircleCore.swift main.swift \
    target/debug/libsquircle_ffi.a \
    -o example
```

- 静的ライブラリ（`.a`）はパスを直接渡します。`-L target/debug -lsquircle_ffi` と書くと、
  同じ場所にある `.dylib` のほうがリンクされます。
- フレームワークやライブラリの追加指定は要りません。
- `IrcConnectionListener` の `onEvent(event:)` はコア側のスレッドから呼ばれます。
  画面を更新するときはメインスレッドに切り替えてください。

この手順は macOS 27.3（arm64）、Swift 6.4.4、Rust 1.100.1 の組み合わせで確認しました
（2026-12-26）。Swift から接続を開き、1 行送り、切断するまでを手元の代役サーバーに対して
実行し、コンパイル時の警告はありませんでした。Xcode のプロジェクトからの利用と、
実際の IRC サーバーへの接続はまだ確認していません。

### macOS アプリ

アプリのビルドには Xcode が必要です。先にコアをビルドし、次にアプリをビルドします。
スクリプトは XCFramework と Swift のバインディングを `apps/macos` の中に作ります。
`crates/squircle-ffi` を変えたら、もう一度実行してください。

```sh
scripts/build-apple-core.sh
cd apps/macos
swift build
swift test
swift run Squircle
```

アイコンの付いたアプリとして使う（Dock に置く）には、`swift run` の代わりにバンドルを
作ります。Xcode 26 以降が必要です。バンドルはこの Mac だけで動く署名になります。
スクリプトは最初にコアを作り直すので、`git pull` のあともこれだけで足ります。

```sh
scripts/build-macos-app.sh
open target/Squircle.app
```

バックグラウンドで届いたメッセージの通知と、キーワードの通知には、このバンドルが必要です。
macOS は通知をアプリのバンドルに結び付けているため、`swift run` で起動したアプリは通知を
出しません。初回は、通知を許可するかどうかを macOS が尋ねます。キーワードは、設定
（Command + カンマ）の「一般」で登録します。ほかの人の発言に登録した言葉が含まれていると、
アプリが最前面にあるときも、通知を表示して音を鳴らします。

バンドルのアプリは、設定（言語、配色、フォント）を `swift run` のものとは別に持つため、
最初の 1 回は既定値から始まります。保存したサーバーとパスワードは共通です。
アイコンは Icon Composer のファイル `apps/macos/Icon/AppIcon.icon` です。macOS 27.3 と
Xcode 27.3 で、バンドルが作れて Dock にアイコンが表示されることをユーザーが確認しました
（2026-12-26）。

アプリが動く最も古い macOS は 14 です。同じ値を Rust のビルドにも渡しています
（`MACOSX_DEPLOYMENT_TARGET`）。渡さないと、コアに含まれる C のオブジェクトすべてに
ついてリンカーが警告を出します。

#### ほかの人に渡すアプリを作る

```sh
scripts/package-macos-app.sh
```

バンドルをビルドし、GitHub のリリースに添付するファイル
`target/Squircle-<バージョン>-macos-<arm64 または x86_64>.zip` を作ります。アップロードは手で
行います。

- アプリに含まれる Rust のクレートの多くは、ライセンス文をプログラムと一緒に渡すことを
  ライセンスで求めています。`scripts/third-party-notices.sh` が、リンクされるすべてのクレートの
  ライセンスファイルを全文のまま `Contents/Resources/THIRD-PARTY-NOTICES.txt` に写します。
  Squircle 自身の `LICENSE` と、Rust 標準ライブラリのライセンスも同じ場所に入ります。UniFFI の
  クレート（MPL-2.0）にはライセンスファイルが付いていないので、その文面を `scripts/licenses` に
  置いています。一覧には、各クレートのソースの入手先も書かれます。
- コンパイラーは、ソースファイルのパスをプログラムに書き込みます。パスにはホームフォルダの名前が
  含まれます。ビルドはこれを置き換え（Rust は `--remap-path-prefix`、Swift は
  `-file-prefix-map`）、リンカーが残すオブジェクトファイルの一覧も取り除きます。
  `scripts/check-macos-app-paths.sh` が、できあがったバンドルの中に、ホームフォルダ、ソース、
  Rust のフォルダのパスが無いかを探します。見つかると、ビルドは警告を出し、梱包は止まります。
- アプリは、梱包した Mac と同じ種類（Apple シリコンか Intel）の Mac だけで動きます。
- ユーザーが Apple シリコンの Mac でこのスクリプトを実行しました（2026-12-31）。アプリは梱包でき、
  バンドルにも zip ファイルにも、その Mac のパスはありませんでした。リンクの途中で、Swift の
  ビルドが `/squircle/…` の下の `.pcm` ファイルが見つからないという警告を出します。パスを
  置き換えたために出るもので、アプリに入らないデバッグ用の情報だけに関わり、ビルドは完了します。

### コアを手で試す

実際のサーバーで動作を確かめるには、付属の例を使います。受信した内容が表示され、
標準入力に打った行がそのまま IRC コマンドとして送られます。

```sh
cargo run -p squircle-engine --example connect -- irc.libera.chat <ニックネーム> '#チャンネル'
```

## 記録

- 開発の記録：[changelog_ja.md](changelog_ja.md)
- 今の状態と設計判断：[docs/ai/STATE.md](docs/ai/STATE.md)、[docs/ai/DECISIONS.md](docs/ai/DECISIONS.md)
