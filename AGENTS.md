# SFU 仕様の変更

- 1 ファイル 1 責務を原則とする。コードコメントは日本語で書く。
- 振る舞いは `spec/quint/` に書く。Markdown にしかない判断条件を残さない。
- 通信仕様は操作ごとに要求と応答を同じ `*.schema.json` にまとめる。
  新しい型は `spec/protocol/schema.json` から参照し、受理・拒否の例は定義の隣の `*.examples.json` に置く。
- 経路の組み合わせと上限は Quint で決める。TypeScript はその出力を使って JSON の形式と送信バイト数を検査する。

変更後は開発シェルで `moon run spec:check` を実行する。
`spec/quint/*Tests.qnt` は自動で実行される。Veil の探索対象は `spec/scripts/models.sh` に、
Quint の遷移を使う Lean の証明は `spec/scripts/proofs.sh` に登録する。
