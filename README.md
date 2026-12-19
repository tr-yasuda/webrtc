# tr-yasuda/webrtc

## STUN サーバーを起動する

下記の開発環境でリポジトリのルートから実行します。

```sh
cargo run --locked -p stun-server
```

既定では `127.0.0.1:3478` で UDP と TCP の両方を待ち受けます。
両方の待ち受けが始まるとアドレスを表示します。固定ポートが片方でも使用中なら起動に失敗します。
ポート番号に `0` を指定すると、UDP と TCP で共通の空きポートを最大32回探します。
終了するには Ctrl+C を押します。

別の端末から試す場合は、次の例の `127.0.0.1` を検証ネットワーク内でサーバーに割り当てた IP アドレスに置き換えます。
IPv6 では `[::1]:3478` のように IP アドレスを角括弧で囲みます。
UDP 応答の送信元を要求の宛先に合わせるため、ユニキャストアドレスを指定してください。`0.0.0.0` と `::` は指定できません。

```sh
cargo run --locked -p stun-server -- 127.0.0.1:3478 --no-software
```

`--no-software` を付けると、製品名とバージョンを含む `SOFTWARE` 属性を送りません。
認証なしで応答するため、送信元を偽装した UDP 要求の反射に利用されるおそれがあります。
検証中はファイアウォールでアクセス元を制限してください。

### 対応範囲

[RFC 8489 §12](https://www.rfc-editor.org/rfc/rfc8489.html#section-12) の
Basic STUN Server として、IPv4・IPv6 の Binding Request に応答します。
TCP では同時に128接続まで受け付け、読み書きが120秒間進まない接続を閉じます。
UDP では [RFC 3489 互換の要求](https://www.rfc-editor.org/rfc/rfc5389.html#section-12.2) も受け付けます。
TLS、DTLS、認証、ALTERNATE-SERVER、FINGERPRINT の生成・検証は使用しません。

未知の必須属性を受け取ると、420 応答で属性の種類をすべて返します。
[UDP のサイズ制約](https://www.rfc-editor.org/rfc/rfc8489.html#section-6.1) に収まらない場合は
理由文と SOFTWARE を省き、それでも IPv4 で548バイト、IPv6 で1232バイト以上になる場合は応答を破棄します。

WebRTC で試す場合は、NAT の外側にサーバーを置き、内側のブラウザーで
`RTCPeerConnection` の `iceServers` にこのサーバーの `stun:ホスト名:3478` だけを指定します。
ICE 候補を収集し、`srflx` のアドレスとポートが NAT 変換後の値に一致するか確認します。
NAT を通らない場合、ホスト候補と重複して `srflx` が表示されないことがあります。

## 開発環境

x86_64 Linux または Apple Silicon 搭載の Mac で、`nix-command` と `flakes` を有効にした Nix を使います。
リポジトリのルートで次のコマンドを実行すると、Node.js 26、pnpm、Rust、Cargo、rustfmt、Clippy、cargo-nextest、cargo-mutants、moon が使えます。

```sh
nix develop path:./nix
```

このリポジトリは Git の SHA-256 形式を使っています。Nix 2.34.9 で
`nix develop ./nix` を実行すると `unknown object format 'sha256'` で失敗します。
`path:./nix` を指定すると、Nix は Git を介さずに設定を読み込みます。

開発ツールのバージョンは Nix で揃えます。JavaScript の依存関係は pnpm、Rust の依存関係は Cargo で管理します。
開発シェルで各ツールのバージョンを確認できます。

```sh
node --version
pnpm --version
rustc --version
cargo --version
moon --version
```

### direnv で自動的に切り替える場合

シェルで direnv のフックを有効にしている場合は、作業ディレクトリごとに
`.envrc` と `nix/flake.nix` の内容を確認し、ルートで `direnv allow` を実行します。
以降はディレクトリに入ると開発環境が有効になり、外に出ると元に戻ります。

### ツールを更新する

ツールの一覧は [nix/flake.nix](nix/flake.nix) で指定し、
[nix/flake.lock](nix/flake.lock) で Nixpkgs のリビジョンを固定しています。
ルートで次のコマンドを実行すると、同じ系列の Nixpkgs に含まれるツールをまとめて更新できます。

```sh
nix flake update nixpkgs --flake path:./nix
nix flake check --all-systems path:./nix
```

開発シェルに入り直し、各ツールのバージョンと動作を確認してから `nix/flake.lock` をコミットします。

## moon でタスクを管理する

moon でタスクの実行順序とキャッシュを管理します。開発シェルでリポジトリのルートから
次のコマンドを実行すると、登録済みのプロジェクトとタスクを確認できます。

```sh
moon query projects
moon query tasks
```

Rust のタスクはルートの [moon.yml](moon.yml) に登録しています。

| コマンド | 検査内容 |
| --- | --- |
| `moon run rust:check` | rustfmt、Clippy、nextest（proptest と実通信テストを含む）、doctest を実行します。 |
| `moon run rust:mutants` | cargo-mutants で実装を一時的に変え、nextest が誤りを検出するか確認します。 |
| `moon run rust:fuzz` | 専用の Nix シェルで cargo-fuzz を約30秒間実行します。 |

通常の開発には stable Rust を使います。fuzz は独立した Cargo Workspace で、
`nix/flake.lock` に固定した rust-overlay の nightly Rust を使います。
クラッシュ時は出力された入力ファイルを指定して再現します。

```sh
nix develop path:./nix#fuzz --command cargo fuzz run binding fuzz/artifacts/binding/ファイル名
```

[GitHub Actions](.github/workflows/rust.yml) では PR の変更行に対する変異テストと短時間の fuzz を実行します。
週次と手動実行では全体の変異テストと5分間の fuzz を実行します。

[共通設定](.moon/tasks/all.yml)では、タスクのキャッシュを無効にしています。
同じ入力から同じ結果を再現できるタスクには、結果に影響するファイルや環境変数を `inputs` に、
復元する生成物があれば `outputs` に指定し、`options.cache: true` を設定します。
ネットワークや外部サービスの状態に依存するタスクでは、キャッシュを無効のままにします。
