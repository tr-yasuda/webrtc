# 開発環境

x86_64 Linux または Apple Silicon 搭載の Mac で、`nix-command` と `flakes` を有効にした Nix を使います。
リポジトリのルートで次のコマンドを実行すると、Node.js 26、pnpm、Rust、Cargo、rustfmt、Clippy、moon、Lean 4 が使えます。

```sh
nix develop path:./nix
```

このリポジトリは Git の SHA-256 形式を使っています。Nix 2.34.9 で
`nix develop ./nix` を実行すると `unknown object format 'sha256'` で失敗します。
`path:./nix` を指定すると、Nix は Git を介さずに設定を読み込みます。

初回とテストツールの更新時に、開発シェルで次のコマンドを実行します。[workspace:install-tools](moon.yml) は `cargo install --locked` で cargo-fuzz と cargo-nextest を Cargo のインストール先に導入します。すでに別のバージョンを使っている場合は、同じインストール先のバージョンが切り替わります。

```sh
moon run workspace:install-tools
```

## 検査

リポジトリのルートで [CI](.github/workflows/spec.yml) と同じ検査を実行できます。

```sh
moon run :check
```

| 対象 | コマンド |
|---|---|
| [形式仕様と検証手順](spec/verification/formal.md) | `moon run spec:check` |
| [管理 API とシグナリング](apps/session-server/src/main.rs) | `moon run session-server:check` |
| [参加・取消・退出の判定](packages/room-membership/src/lib.rs) | `moon run room-membership:check` |
| [JavaScript SDK](packages/javascript-sdk/src/index.ts) | `moon run javascript-sdk:check` |
| [SDK の配布物と入退室の結合試験](e2e/moon.yml) | `moon run e2e:check` |

`moon run e2e:session` は etcd と session-server をローカルで起動し、入室の取消や応答を失った後の再送を検査します。Chrome がある場合は `moon run e2e:browser` でブラウザーからの入退室も確認できます。
PATH に `google-chrome` がない場合は、環境変数 `CHROME` に実行ファイルの絶対パスを指定します。
