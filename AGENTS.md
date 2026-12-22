# WebRTC リポジトリでの作業

## 着手前に変更の境界を決める

- [仕様一覧](spec/README.md) と [実装の担当範囲](spec/architecture/runtime.md) から、利用者の操作、成功条件、失敗時に守る状態、変更を担当するモジュールを特定する。既存のコードと仕様が違えば、差を報告して原因を調べる。
- 作業に合う利用可能な skill を自分で選び、最初に手順を読む。振る舞いの変更には `tdd`、並行処理の検証には `model-check`、生成テストには `property-based-testing` を使う。設計を変えるときは `redesign-architecture` と `architecture-testing` の観点で依存方向と検査方法を決める。
- ツールの導入や構成変更は `research` の手順で公式資料と固定バージョンの動作を確かめる。判断が分かれる設計は、同じ変更例と障害例を複数案に当て、各案が破綻する条件、変更範囲、検証結果を比べて選ぶ。
- テスト基盤が足りなければ先に整備し、ローカルと CI で実行できる入口を用意する。実装後にテストツールを選んだり、実装結果から期待値を作ったりしない。

## 形式仕様とテストを先に確定する

1. 状態遷移、期限、容量の判定を `spec/quint/` に書く。再送、取消、応答消失、古い通知の遅着など、変更する操作に関係する順序を `*Tests.qnt` に追加する。テスト名は `Test` で終える。
2. [spec/moon.yml](spec/moon.yml) に `quint verify` を直接書く。状態探索は `models`、Lean の証明は `proofs` に登録する。通常の探索ではメインモジュールの全 `invariant` を検査するため名前を列挙しない。個別の証明対象、時間的性質、既定と違う初期化は明示する。
3. 通信形式は `spec/protocol/{rest,signaling,shared}/` に分ける。要求と応答を操作ごとの `*.schema.json` にまとめ、[スキーマの入口](spec/protocol/schema.json) から参照する。隣の `*.examples.json` に受理例と拒否例を置く。経路数や上限は Quint の出力を使う。
4. [形式検査](spec/verification/formal.md) で対象のモデルと証明を検証する。Lean の抽象モデルは `spec/Sfu/`、Quint の遷移を使う証明は `spec/proofs/` に置く。仕様に基づく期待値と受け入れ試験を Rust・TypeScript の実装より先にレビューできる形で残す。
5. Quint のモデル検査と Lean の証明を実装の振る舞いテストに数えない。Rust・TypeScript の公開経路を使うテストを実装前に書き、仕様から決めた期待値に対して意図した理由で失敗することを確認する。最小の変更で通し、責務や重複を見直して再実行する。既存機能の再配置では、変更前後で同じ試験を通し、守りたい境界を破る変更を隔離環境で検出できるか確かめる。

## コードとテストの置き場所

- サービス全体は WebRTC と呼び、SFU はメディア転送を担う部分に使う。実行単位は `apps/`、ライブラリと各プラットフォームの SDK は `packages/` に置く。SDK は `javascript-sdk` のように対象を明示する。
- [session-server](apps/session-server/src/main.rs) はモジュラーモノリスとして、ルーム作成、許可発行、入退室などのユースケースごとに入力・判断・結果を追えるようにする。各ルーターに必要な状態だけを渡す。参加状態の判定は [room-membership](packages/room-membership)、永続化は [membership](apps/session-server/src/membership) が担当する。別機能から参加台帳を直接更新しない。
- 単体テストは対象の隣に置く。Rust は同じモジュールの `#[cfg(test)]`、TypeScript は `*.test.ts` を使う。複数の実行単位をまたぐ試験と配布物の試験は [e2e/](e2e/) に置く。SDK 単体テストはソースを読み、ビルド済みの `dist/` を必要としない。公開エントリと型宣言は tarball を別プロジェクトに導入して検査する。
- 仕様文書は [セッション](spec/session/)、[メディア](spec/media/)、[構成](spec/architecture/)、[検証](spec/verification/) に分ける。移動時は案内と相対リンクも更新する。
- README ではサービスの目的、実装済みの操作、仕様段階の機能を区別する。開発環境と検査手順は [CONTRIBUTING.md](CONTRIBUTING.md) に置く。
- 1 ファイル 1 責務を原則とする。コードコメントは日本語で、変更時に守る理由を記す。[.editorconfig](.editorconfig) に従い UTF-8、LF、末尾改行を使う。Nix は空白 2 個、Rust は 4 個。Lean は `Sfu/PubSub.lean`、Quint は `pubsub.qnt` や `joinOutcome.qnt` の命名に合わせる。

## 開発環境と moon

- [開発シェル](CONTRIBUTING.md#開発環境) は言語やシステムのツールを提供する。JavaScript の依存は pnpm、Rust の依存は Cargo で管理する。初回と CLI 更新時には `moon run workspace:install-tools` で cargo-nextest と cargo-fuzz を導入する。
- [ワークスペース](.moon/workspace.yml) でプロジェクトを検出し、各 `moon.yml` に言語と役割を指定する。言語・役割ごとに共通の検査は [.moon/tasks/](.moon/tasks/) で継承する。依存はマニフェストからの推論を確認し、生成物を使う場合は該当タスクの `deps` で順序を示す。単一コマンドのためにシェルスクリプトを増やさない。
- JavaScript パッケージは自身の `package.json` に使用する依存とスクリプトを持つ。TypeScript はネイティブコンパイラで型検査し、Oxlint と Oxfmt を実行する。Vitest の対象はパッケージの `vitest.config.ts` に定義し、[ルートの projects](vitest.config.ts) から参照する。単体と全体で同じテストを検出することを確かめる。
- moon の `format` と `lint` は言語ごとに定義する。Rust は Cargo、JavaScript は pnpm のスクリプトから実行し、対象や除外は各ツールの設定に置く。複数の検査は moon の `deps` で組み合わせる。
- 依存更新では [pnpm](pnpm-workspace.yaml) と [Cargo](.cargo/config.toml) の公開後の待機期間を守る。既存のロックファイルには待機期間が遡って適用されない場合があるため、追加された版と取得元も確認する。

## 完了前の検査

- `moon run <プロジェクト名>:check` で変更したプロジェクトを確認し、`moon run :check` で全体を検査する。[CI](.github/workflows/spec.yml) では rustfmt、Clippy、Oxfmt、Oxlint の失敗を個別に判別できるようにする。Rust の検査は独立した `fuzz/` も対象にする。
- 境界の変更は `moon query projects` で依存関係を調べる。SDK は `dist/` のない状態でも検査する。入退室を変えたら `moon run e2e:session`、ブラウザーの経路は `moon run e2e:browser` で確かめる。
- テストを追加する前に、見つけたい不具合と既存の検査で見逃す条件を示す。ツールが推論する依存関係やタスク名をテストで再定義しない。
- [受け入れ条件](spec/verification/acceptance.md) に照らし、モデルで確認した性質、実装で試した条件、未検証の範囲を区別する。プロパティテストや fuzzing で見つけた反例は再現可能な回帰試験にする。

## コミットと PR

- 新しいブランチは `<type>/<scope>-<変更内容>` の形式で、PR タイトルの type と scope に合わせる。
  たとえば `feat(session)` なら `feat/session-join-leave`、`fix(session)` なら `fix/session-stale-disconnect` とする。
  scope がない場合は `docs/update-readme` のように `<type>/<変更内容>` とする。`codex/` は付けない。
- コミット件名と PR タイトルは [Conventional Commits](https://www.conventionalcommits.org/ja/v1.0.0/) に従う。
  `fix(session): 復旧後に届いた旧接続の切断通知を無視する` のように説明を日本語で書く。
- `main` へのマージは squash のみで、既定の件名は PR タイトルになる。タイトルには差分全体の目的を書く。
- PR 本文には利用者への影響、実行した検査、実機で未確認の条件を書く。最新コミットの CI を確認し、マージ前にレビューのスレッドをすべて解決する。
