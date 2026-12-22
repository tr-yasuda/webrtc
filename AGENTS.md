# Repository Guidelines

## 仕様の構成

[WebRTC PaaS の仕様一覧](spec/README.md) から、変更する操作に対応するモデルを探す。

- 状態遷移、期限、容量の判定は `spec/quint/` に書く。Markdown だけに判断条件を残さない。
- 通信形式は `spec/protocol/` の `rest/`、`signaling/`、`shared/` に分ける。
  同じ操作の要求と応答は一つの `*.schema.json` にまとめ、新しい型を `spec/protocol/schema.json` から参照する。
- Lean の抽象モデルは `spec/Sfu/` に、Quint の遷移を直接使う証明は `spec/proofs/` に置く。

## 開発と検査

リポジトリのルートで `nix develop path:./nix` を実行する。direnv で開発シェルに入っていれば省略できる。
JavaScript の依存関係は [moon](spec/moon.yml) がインストールする。初回と Rust テストツールの更新時は `moon run tests:install` で cargo-nextest と cargo-fuzz を導入する。

| コマンド | 用途 |
|---|---|
| `moon run spec:protocol` | TypeScript の型、JSON Schema、送信サイズを検査する |
| `moon run spec:lean` | Lean のモデルをビルドする |
| `moon run spec:test` | 上の 2 項目と Quint の固定テストを実行する |
| `moon run spec:check` | 形式仕様を検査する。Veil の状態探索と Lean の証明を含む |
| `moon run tests:check` | SDK とサーバーの型・書式・プロパティ・fuzzing・入退室の結合試験を実行する |

## 書式と命名

1 ファイル 1 責務を原則とし、コードコメントは日本語で書く。
[.editorconfig](.editorconfig) に従い、UTF-8、LF、末尾改行を使う。インデントは Nix が空白 2 個、Rust が 4 個。
Lean のモジュールは `Sfu/PubSub.lean`、Quint は `pubsub.qnt` や `joinOutcome.qnt` の命名に合わせる。

## テストの追加

- Quint の操作列は `spec/quint/*Tests.qnt` に置き、テスト名を `Test` で終える。再接続を変えたら、古い通知が復旧後に届く順序も試す。
- `spec/moon.yml` にモデルごとの検査タスクを定義する。状態探索は `models`、Lean の証明は `proofs` の依存先に加える。状態探索ではメインモジュールの `invariant` をすべて検査するため、`--invariant` は指定しない。
- 通信形式を変えたら、定義の隣の `*.examples.json` に受理例と拒否例を加える。経路数や上限は Quint の出力を使い、TypeScript で再計算しない。

## コミットと PR

- 新しいブランチは `<type>/<scope>-<変更内容>` の形式で、PR タイトルの type と scope に合わせる。
  たとえば `feat(session)` なら `feat/session-join-leave`、`fix(session)` なら `fix/session-stale-disconnect` とする。
  scope がない場合は `docs/update-readme` のように `<type>/<変更内容>` とする。`codex/` は付けない。
- コミット件名と PR タイトルは [Conventional Commits](https://www.conventionalcommits.org/ja/v1.0.0/) に従う。
  `fix(session): 復旧後に届いた旧接続の切断通知を無視する` のように説明を日本語で書く。
- `main` へのマージは squash のみで、既定の件名は PR タイトルになる。タイトルには差分全体の目的を書く。
- PR 本文には利用者への影響、実行した検査、実機で未確認の条件を書く。最新コミットの CI を確認し、マージ前にレビューのスレッドをすべて解決する。
