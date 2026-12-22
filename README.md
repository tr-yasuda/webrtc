# tr-yasuda/webrtc

[SFU の形式仕様](spec/README.md)では、公開・購読とサーバーの交換を Lean 4 と Quint で検証します。

[JavaScript SDK](packages/javascript-sdk/client.ts) と [Rust サーバー](apps/room-control/src/main.rs) で、Room の作成、参加許可の発行、入室、取消、退出をローカルで試せます。メディアの公開と購読はまだ実装していません。

## 開発環境

x86_64 Linux または Apple Silicon 搭載の Mac で、`nix-command` と `flakes` を有効にした Nix を使います。
リポジトリのルートで次のコマンドを実行すると、Node.js 26、pnpm、Rust、Cargo、rustfmt、Clippy、moon、Lean 4 が使えます。

```sh
nix develop path:./nix
```

開発シェルに入ったら、リポジトリのルートで [CI](.github/workflows/spec.yml) と同じ検査を実行できます。

```sh
moon run spec:check
moon run session:check
```

[moon](spec/moon.yml) が依存関係をインストールします。変更中に短時間で確認したい場合は `moon run spec:test` で状態探索と証明を省けます。[検査手順](spec/verification.md) に個別のコマンドをまとめています。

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
