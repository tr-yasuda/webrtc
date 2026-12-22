# Repository Guidelines

## 仕様の構成

[SFU の仕様一覧](spec/README.md) から、変更する操作に対応するモデルを探す。

- 状態遷移、期限、容量の判定は `spec/quint/` に書く。Markdown だけに判断条件を残さない。
- 通信形式は `spec/protocol/` の `rest/`、`signaling/`、`shared/` に分ける。
  同じ操作の要求と応答は一つの `*.schema.json` にまとめ、新しい型を `spec/protocol/schema.json` から参照する。
- Lean の抽象モデルは `spec/Sfu/` に、Quint の遷移を直接使う証明は `spec/proofs/` に置く。

## 開発と検査

リポジトリのルートで `nix develop path:./nix` を実行する。direnv で開発シェルに入っていれば省略できる。
依存関係は [moon](spec/moon.yml) がインストールする。

| コマンド | 用途 |
|---|---|
| `moon run spec:protocol` | TypeScript の型、JSON Schema、送信サイズを検査する |
| `moon run spec:lean` | Lean のモデルをビルドする |
| `moon run spec:test` | 上の 2 項目と Quint の固定テストを実行する |
| `moon run spec:check` | CI と同じ全検査を実行する。Veil の状態探索と Lean の証明を含む |

## 書式と命名

1 ファイル 1 責務を原則とし、コードコメントは日本語で書く。
[.editorconfig](.editorconfig) に従い、UTF-8、LF、末尾改行を使う。インデントは Nix が空白 2 個、Rust が 4 個。
Lean のモジュールは `Sfu/PubSub.lean`、Quint は `pubsub.qnt` や `joinOutcome.qnt` の命名に合わせる。

## テストの追加

- Quint の操作列は `spec/quint/*Tests.qnt` に置き、テスト名を `Test` で終える。再接続を変えたら、古い通知が復旧後に届く順序も試す。
- Veil の探索対象は `spec/scripts/models.sh`、Quint の遷移を使う証明は `spec/scripts/proofs.sh` に登録する。
- 通信形式を変えたら、定義の隣の `*.examples.json` に受理例と拒否例を加える。経路数や上限は Quint の出力を使い、TypeScript で再計算しない。

## コミットと PR

コミットの件名には「復旧後に届いた旧接続の切断通知を無視する」のように変更内容を日本語で書く。
PR 本文には利用者への影響、実行した検査、実機で未確認の条件を書く。最新コミットの CI を確認する。
`main` へのマージ方法は squash のみで、レビューのスレッドはすべて解決する必要がある。
