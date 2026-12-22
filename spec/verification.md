# 形式仕様の検査

[開発シェル](../README.md#開発環境) でリポジトリのルートから実行する。

```sh
moon run spec:check
```

[moon のタスク](moon.yml) は、変更した箇所に合わせて個別に実行できる。

| コマンド | 検査する内容 |
|---|---|
| `moon run spec:protocol` | TypeScript の型、[通信仕様と検査例](protocol/check.ts)、[並行移行](quint/migrationSnapshot.qnt) の [JSON サイズ](protocol/migration.ts) |
| `moon run spec:scenarios` | Quint の固定シナリオと境界テスト |
| `moon run spec:lean` | Lean のビルド |
| `moon run spec:test` | 上の 3 タスクを並行して実行 |
| `moon run spec:models` | Veil による状態探索と時間に関する性質の検査 |
| `moon run spec:proofs` | Quint の遷移を使う Lean の証明 |

`spec:check` は `spec:test`、`spec:models`、`spec:proofs` の順に実行する。後の 2 タスクは Veil の作業領域を共有するため、手動でも並行実行を避ける。初回は Quint が Veil、専用の Lean ツールチェーンと依存先を取得してビルドする。ネットワーク接続が必要で、ビルド結果は `spec/.cache/.quint` に残る。Apalache や Java は使用しない。

各モデルで `No violation found`、各証明で `Every proof checks` が出て最後まで成功したことを確認する。途中終了した場合は、最初のエラーと、反例があれば初期状態からの操作列を調べる。シナリオは固定した操作列なので、各列を一度ずつ実行する。

## 入室と退出の実装を検査する

リポジトリのルートで `moon run session:check` を実行する。[Quint の操作列](quint/joinSessionTests.qnt) を ITF で出力し、Rust の Room に再生する。各操作の後に参加者数、取消、所有者、切断、終了を照合する。不一致なら [再生テスト](../apps/room-control/src/conformance.rs) で該当する操作と台帳を確認する。

続いて [SDK の結合テスト](../tests/session.mjs) がローカルの Rust サーバーと一時的な etcd 1 台を起動する。SDK の WebSocket で応答を取り落としたり、送信を遅らせたりして、HTTPS の照会結果、WSS のメッセージ、etcd の最終状態を確認する。テストごとに管理資格と署名鍵をメモリ上で生成する。本番の鍵配布、クラスタの障害復旧、メディア転送はこの検査の対象外とする。

Chrome で実際に入退室するには、上の検査の直後に `node --test tests/browser.mjs` を実行する。`google-chrome` が PATH にない場合は、環境変数 `CHROME` に実行ファイルを指定する。Chrome は一時プロファイルで起動し、テスト用の証明書の公開鍵を指定して接続する。

## Quint の遷移を Lean で証明する

[Quint と Lean の連携](https://quint.sh/posts/quint-and-lean)を使い、対象の Quint ファイルから初期状態と遷移を読み込む。次の六つは Lean 側で遷移を書き直さず、到達可能な状態について帰納法で証明する。

| 顧客にとっての意味 | モデルと証明 |
|---|---|
| 同じ入室要求で参加者を二重に作らず、取消確定後は作らない | [joinSession](quint/joinSession.qnt) の `uniqueMember` を [JoinSession.lean](proofs/JoinSession.lean) で証明する。 |
| 自分の公開を誤って自分に配信しない | [sfu](quint/sfu.qnt) の `noLoopback` を [Loopback.lean](proofs/Loopback.lean) で証明する。 |
| 参加終了の確定後に現接続も復旧候補も有効なまま残らない | [reconnect](quint/reconnect.qnt) の `departed` を [Departure.lean](proofs/Departure.lean) で証明する。物理的な枠の回収は別に検査する。 |
| ミュート・端末での退出・権限失効後にマイク送信が再開しない | [reconnect](quint/reconnect.qnt) の `microphone` を [Microphone.lean](proofs/Microphone.lean) で証明する。利用者が明示的に再びマイクを有効にする操作はこのモデルに含めない。 |
| 採用結果の照会が成功した場合は確定記録がある | [authority](quint/authority.qnt) の `recorded` を [Recorded.lean](proofs/Recorded.lean) で証明する。 |
| 停止成功後に新しくパケットを送出しない | [egress](quint/egress.qnt) の `egressSafe` を [Egress.lean](proofs/Egress.lean) で証明する。 |

## 競合と障害の検査範囲

Linux x86_64、Lean 4.35.0、Quint 0.35.0 で固定シナリオと境界テストを実行する。`spec:scenarios` は `*Tests.qnt` をすべて実行する。以下は Veil で状態探索したモデルに限る。時間や探索深さの打ち切りは指定していない。

| モデル | 状態数 | 検査内容 |
|---|---:|---|
| [recoveryWindow](quint/recoveryWindow.qnt) | 372 | 3 種の障害と 8 通りの時刻への進行を組み合わせ、猶予と候補の失効を検査する。 |
| [joinOutcome](quint/joinOutcome.qnt) | 22 | 1 つの参加要求に対する取消、分断、遅着、送出停止と終了通知を検査する。 |
| [joinSession](quint/joinSession.qnt) | 15 | 認証済みの同一要求、WSS 2 本、公開前の参加を扱う。再送と退出が可能な状態が続けばそれぞれ実行されると仮定し、最終的に操作できる接続が残らないことを検査する。 |
| [sfu](quint/sfu.qnt) | 64,793 | 1 Room、公開者 1 人、購読者 2 人、公開 1 本、SFU 2 台、接続枠 3 と 2。[並行移行](quint/migration.qnt)、最後の枠の競合、新経路の受信確認、旧経路の回収、[中継の共有](quint/resources.qnt)を検査する。 |
| [evacuation](quint/evacuation.qnt) | 176 | 3 人の配置 7 通りを配信中・ミュート中で検査する。SFU 2 を停止しても公開と購読を維持できるかを調べる。 |
| [replay](quint/replay.qnt) | 664 | 参加者 1 人と購読 1 件について、版 0 から 5 の範囲で、遅延した通知を繰り返し配送する。 |
| [reconnect](quint/reconnect.qnt) | 7,262 | 既存の参加 1 件に対する復旧要求 2 件と接続枠 2 個を扱う。切断通知の消失、重複要求、失効、オフラインでの退出、期限後の回収を検査する。 |
| [ownership](quint/ownership.qnt) | 252 | 2 人が使う 1 枠を 3 世代まで再利用し、管理者の交代を 1 回許す。古い管理者や以前の所有者から遅れて届いた解放要求が、新しい利用者を切断しないことを検査する。 |
| [authority](quint/authority.qnt) | 9,040 | 3 票、担当 2 世代、同じ枠への計画移行・復旧・別 Room の要求を扱い、分断、記録前後のクラッシュ、再照会を検査する。 |
| [signaling](quint/signaling.qnt) | 12 | WSS 所有者を 3 世代まで交代し、Join の応答消失、メディアを維持した WSS 復帰、旧ソケットからの遅延通知を[検査する](quint/signalingTests.qnt)。 |
| [playback](quint/playback.qnt) | 932 | 一購読の旧経路と候補、遅れた再生通知、出力を遮断できない場合と自動再生の拒否を検査する。 |
| [egress](quint/egress.qnt) | 21,648 | 旧経路と候補の停止、許可延長、管理再起動とキューにあるパケットの送出を検査する。 |
| [keys](quint/keys.qnt) | 29,538 | 時刻 0〜5、鍵 2 本、Member 1 人で失効と仮確保、適用、再認証を検査する。 |
| [keyCache](quint/keyCache.qnt) | 24,835 | 時刻 0〜7、既知鍵 2 本と未知の ID 2 種、取得待ち 2 件で期限、取得共有、更新失敗を検査する。 |

退避完了には、移行先に全員分の容量があり、追加の障害・期限切れ・購読変更がなく、継続して可能な移行処理がいつか実行されると仮定する。復旧中の不要な枠の回収には、時間が進み、回収処理が実行されることが必要になる。管理者交代モデルでは更新が途絶え、解放の証拠が最終的に得られ、後任がいずれ引き継ぎ、期限と所有者の記録が障害後も残ると仮定する。`sfu` は退避元の計画移行だけを扱い、回収通知は所有者照合済みの一意なものと仮定する。`reconnect` の activate は期限内の初回適用と確定を一段階にまとめ、sweep は回収証拠を受け取った処理を表す。`keys` は初回適用と結果記録を分離し、同一鍵での grant 再発行は扱わない。`egress` は許可検査とソケット提出を不可分と仮定する。初回の成功応答と実際の I/O は[境界での回帰試験](acceptance.md)で確認する。[復旧期限](quint/recoveryWindow.qnt) はミリ秒を使う。その他の有限モデルの刻みは製品の秒数を指定しない。

[配信](quint/pubsubTests.qnt)、[遅延通知](quint/replayTests.qnt)、[再接続](quint/reconnectTests.qnt)、[枠の再利用](quint/ownershipTests.qnt)に、実際に通る操作列を置いている。検査用のコピーで、準備中の枠を数えない、復旧時にマイクを強制的に有効にする、解放時に割当世代を照合しない、という変更を一つずつ入れると、それぞれのシナリオが失敗することも確認した。

## 検査結果を適用できる境界

[Lean の抽象モデル](Sfu/)は人数や変更回数の上限を置かず、[参加とテナント分離](Sfu/PubSub.lean)、[枠の重複防止](Sfu/Placement.lean)、[中継の維持](Sfu/Resources.lean)、[切替後の経路](Sfu/Migration.lean)、[版の単調性](Sfu/Revision.lean)、[古い送出の失効](Sfu/Forwarding.lean)を証明する。準備中や回収待ちの枠は Quint 側で検査する。この抽象モデルと Quint 全体の同値性は証明していない。

[管理者の交代](quint/authorityTests.qnt)では過半数または空き枠の照合を外すと固定シナリオが失敗した。[送出停止](quint/egressTests.qnt)では許可の更新停止、またはキューからの送出直前の確認を外すと、停止成功後に送出する反例が得られた。[再生](quint/playbackTests.qnt)では旧経路の停止条件と遅着通知を、[鍵キャッシュ](quint/keyCacheTests.qnt)と[接続許可](quint/keysTests.qnt)では更新と失効を個別に検査する。

[接続許可](quint/admission.qnt)では署名検証済みの結果を入力とする。管理者モデルは多数決で永続化できるストア、停止モデルは安全側の時刻と正しい停止 ACK を仮定する。Raft、ディスク、暗号ライブラリ、ブラウザーの再生、複数モデルをつないだ製品全体は証明の対象外である。[実装の受け入れ条件](acceptance.md)に対応する実験と残る確認を示す。
