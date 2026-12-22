# tr-yasuda/webrtc

[SFU の形式仕様](spec/README.md)では、公開・購読とサーバーの交換を Lean 4 と Quint で検証します。

## 開発環境

x86_64 Linux または Apple Silicon 搭載の Mac で、`nix-command` と `flakes` を有効にした Nix を使います。
リポジトリのルートで次のコマンドを実行すると、Node.js 26、pnpm、Rust、Cargo、rustfmt、Clippy、moon、Lean 4 が使えます。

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

最初のプロジェクトとタスクを追加するまでは、結果がそれぞれ `"projects": []` と `"tasks": {}` なら正常です。

[共通設定](.moon/tasks/all.yml)では、タスクのキャッシュを無効にしています。
同じ入力から同じ結果を再現できるタスクには、結果に影響するファイルや環境変数を `inputs` に、
復元する生成物があれば `outputs` に指定し、`options.cache: true` を設定します。
ネットワークや外部サービスの状態に依存するタスクでは、キャッシュを無効のままにします。
