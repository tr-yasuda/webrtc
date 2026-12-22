# tr-yasuda/webrtc

[WebRTC PaaS の仕様](spec/README.md)では、ルームへの参加と退出、メディアの公開と購読、SFU の切り替えを扱います。

## 開発環境

x86_64 Linux または Apple Silicon 搭載の Mac で、`nix-command` と `flakes` を有効にした Nix を使います。
リポジトリのルートで次のコマンドを実行すると、Node.js 26、pnpm、Rust、Cargo、rustfmt、Clippy、moon、Lean 4 が使えます。

```sh
nix develop path:./nix
```

初回とテストツールの更新時に、開発シェルで次のコマンドを実行します。[workspace:install-tools](moon.yml) は `cargo install --locked` で cargo-fuzz と cargo-nextest を Cargo のインストール先に導入します。すでに別のバージョンを使っている場合は、同じインストール先のバージョンが切り替わります。

```sh
moon run workspace:install-tools
```

リポジトリのルートで [CI](.github/workflows/spec.yml) と同じ検査を実行できます。

```sh
moon run :check
```

## 変更する場所と検査方法

| 対象 | コマンド |
|---|---|
| [形式仕様と検証手順](spec/verification/formal.md) | `moon run spec:check` |
| [管理 API とシグナリング](apps/session-server/src/main.rs) | `moon run session-server:check` |
| [参加・取消・退出の判定](packages/room-membership/src/lib.rs) | `moon run room-membership:check` |
| [JavaScript SDK](packages/javascript-sdk/src/index.ts) | `moon run javascript-sdk:check` |
| [SDK の配布物と入退室の結合試験](e2e/moon.yml) | `moon run e2e:check` |

`moon run e2e:session` は etcd と session-server をローカルで起動し、入室の取消や応答を失った後の再送を検査します。Chrome がある場合は `moon run e2e:browser` でブラウザーからの入退室も確認できます。

## 開発環境の補足

このリポジトリは Git の SHA-256 形式を使っています。Nix 2.34.9 で
`nix develop ./nix` を実行すると `unknown object format 'sha256'` で失敗します。
`path:./nix` を指定すると、Nix は Git を介さずに設定を読み込みます。

言語のツールチェーンは Nix、JavaScript の依存関係は pnpm、Rust の依存関係とテスト用 CLI は Cargo で管理します。
開発シェルで各ツールのバージョンを確認できます。

```sh
node --version
pnpm --version
rustc --version
cargo --version
cargo nextest --version
cargo fuzz --version
moon --version
```

### direnv で自動的に切り替える場合

シェルで direnv のフックを有効にしている場合は、作業ディレクトリごとに
`.envrc` と `nix/flake.nix` の内容を確認し、ルートで `direnv allow` を実行します。
以降はディレクトリに入ると開発環境が有効になり、外に出ると元に戻ります。

### ツールを更新する

開発シェルに含めるツールは [nix/flake.nix](nix/flake.nix) で指定し、
[nix/flake.lock](nix/flake.lock) で Nixpkgs のリビジョンを固定しています。
ルートで次のコマンドを実行すると、同じ系列の Nixpkgs に含まれるツールをまとめて更新できます。

```sh
nix flake update nixpkgs --flake path:./nix
nix flake check --all-systems path:./nix
```

開発シェルに入り直し、各ツールのバージョンと動作を確認してから `nix/flake.lock` をコミットします。
