# Rust と TypeScript の実装境界

アプリサーバーと [JavaScript SDK](../../packages/javascript-sdk) は [公開 API](../session/api.md) と [シグナリング](../protocol/README.md) を使う。Rust の各プロセスは境界をまたぐときに同じ ID と版を使う。接続先のホスト名を参加 ID に含めない。

[session-server](../../apps/session-server) は管理 API と WSS を受け持つ。[room-membership](../../packages/room-membership) が参加要求ごとに所有者と終了条件を判定し、session-server が etcd への書き込みを確定してから結果を返す。取消が入室より先に届いたときも、同じ要求が後から参加者を作らないように取消結果を保存してから `NOT_FOUND` を返す。

## 入退室の実装を変更する場所

[起動処理](../../apps/session-server/src/main.rs)で、各機能のルーターに必要な状態を渡し、同じ HTTPS サーバーに接続する。管理資格の照合は [access](../../apps/session-server/src/access.rs) に集める。

| 操作 | 処理の入口と確定条件 |
|---|---|
| Room を作る | [rooms](../../apps/session-server/src/rooms.rs) が Tenant ごとの再送キーと Room の初期版を同じ取引で保存する。 |
| 参加を許可する | [issue](../../apps/session-server/src/grants/issue.rs) が Room の存在と発行権限を確認して署名する。[verify](../../apps/session-server/src/grants/verify.rs) は検証鍵で許可と提示者を照合する。WSS には署名鍵を渡さない。 |
| 入室する、取り消す | [join](../../apps/session-server/src/membership/join.rs) が同じ参加要求の結果を照合する。[socket](../../apps/session-server/src/membership/socket.rs) は確定した応答と snapshot を順に送る。 |
| 退出する、切断を検出する | [leave](../../apps/session-server/src/membership/leave.rs) と [disconnect](../../apps/session-server/src/membership/disconnect.rs) は、[参加状態の変更](../../apps/session-server/src/membership/mod.rs)で所有者を照合する。古い接続の通知では、新しい接続の退出も復旧期限の設定も行わない。 |
| 参加を照会する | [status](../../apps/session-server/src/membership/status.rs) は管理資格の Tenant に属する Room で Member を探し、状態を返す。 |

[参加台帳](../../apps/session-server/src/membership/ledger.rs)の書き込みは membership 内で完結する。公開する版が変わらない所有者交代でも etcd の更新版を照合する。競合した場合は成功を返さず、SDK が同じ要求 ID で結果を照会する。

接続を受け付けた順に番号を割り当て、現在の所有者より古い接続からの入室や取消を拒否する。再起動時は有効な参加者の所有者番号の最大値を引き継ぐ。参加を適用する時点で許可の期限まで 100 ミリ秒以下なら `GRANT_EXPIRED` を返す。初回の適用時刻は参加結果と同じ取引で記録し、再送時に上書きしない。

入退室のたびに有効な参加者の索引と個別記録を同じ取引で更新する。旧形式の台帳では、最初の更新時に同じ版の参加記録を分割して読み、索引を作る。終了した参加への再送は、その参加者の記録を個別に照合する。

入退室を確定すると、同じルームの接続に変更を通知する。各接続は初期 snapshot より新しい版だけを送る。取引がタイムアウトした後で書き込みが確定しても変更を拾えるよう、通知とは別に 15 秒ごとに公開版を照合する。

## 開発サーバーの再起動

同じ etcd を使う開発用 session-server は 1 プロセスだけ起動する。[起動時の所有権](../../apps/session-server/src/ownership.rs)を 15 秒のリースで確保し、5 秒ごとに更新する。別のプロセスが 20 秒待っても取得できなければ起動を中止する。ルームと参加台帳の更新時にもリースを照合し、所有権を失ったプロセスからの書き込みを拒否する。

[再起動時の復旧](../../apps/session-server/src/membership/disconnect.rs)では、保存済みの復旧期限を引き継ぐ。接続中にプロセスが終了した場合は、最後に記録した稼働時刻の 15 秒後と再起動時刻の早い方から 60 秒を復旧猶予とする。稼働記録がない旧台帳では再起動時刻を使う。期限切れの参加を終了させてから接続を受け付ける。

## メディア接続を含む役割分担

現在の実装はメディア接続前の入退室までを扱う。以下はメディア接続を含む設計で、接続先 SFU の選択と SDP 交換は session-server が担当し、メディアは SFU が転送する。

| 実装単位 | 入力から結果までの責任 |
|---|---|
| Rust の管理 API | 管理資格を照合し、Room 作成、許可発行、参加の照会・取消を受け付ける。署名は発行サービスだけに許す。 |
| Rust のシグナリング | WSS、チャレンジ、署名と提示鍵の検証、ソケット所有権、snapshot の配送を担当する。管理者が交代しても同じソケットを利用できる。 |
| Rust の Room 管理 | [台帳](control.md)を更新し、配置、候補、停止、未反映の指示と期限を管理する。メディアを経由させない。 |
| Rust の SFU | [WebRTC](../media/transport.md) の接続、公開元と宛先の対応、転送、帯域制御、送出直前の認可、割当の照会と解放を担当する。 |
| TypeScript のセッション | 許可取得、提示鍵、WSS、要求照合、再試行、アプリ向けの状態通知を担当する。停止の意図を接続ごとの状態から独立して保持する。 |
| TypeScript のメディア | 接続ごとの offer、ICE、トラックの付け替え、経路ごとの受信確認を担当する。再生先の選択とデバイス取得はアプリが行う。 |

## プロセス間の契約

内部通信は相互 TLS 付き HTTP/2 を使い、環境、プール、役割、プロセス ID を証明書と登録情報で照合する。外部から内部ポートに到達させない。本文は UTF-8 JSON とし、ID は UUIDv4、時刻は Unix ミリ秒、ストア版と内部の 64 bit 非負整数は先頭ゼロのない十進文字列とする。公開 JSON の世代・版には公開仕様の制限を使う。未知の指示や形式の版は適用を拒否する。

シグナリングから管理者への `POST /internal/v1/dispatch` は、検証済みの本人・対象・鍵と権限の版、WSS 所有世代、[公開要求](../protocol/README.md)の op、requestId と検証済み本文を渡す。認証時は生の token と proof を [検証結果](../session/auth.md)に置き換える。管理者は担当を確認し公開応答を返す。担当違いなら呼出元が担当を引き直して同じ要求を送る。状態通知は同じ本人の可視範囲でストア版を追跡し、配送が遅れたら未送信 snapshot を最新一件にまとめる。応答・ICE は捨てず、出力が詰まったソケットは閉じて再同期する。

管理者から SFU への `POST /internal/v1/commands` は配列を受け、要素ごとに独立して結果を返す。共通入力は `commandId, op, clusterEpoch, controllerTerm, tenantId, roomId, memberId, nodeId, bootId, slot, allocationSeq, attemptId, connectionId, generation, version, body`。slot はノード内の番号、version は対象の指示版。結果は `commandId, status, version, body`。認証と対象を照合してから重複を判定する。

| op | body と適用結果 |
|---|---|
| prepare | `expiresAtMs, iceServers` を指定する。指定枠だけに空の接続を用意し、送出は禁止したままにする。 |
| offer / candidate | 公開契約の交渉本文を渡す。同じ交渉には同じ answer または候補受領結果を返す。 |
| bind | `routeId, publicationId, subscriptionId, sourceConnectionId, destinationConnectionId, negotiationId, mid, phase` を指定する。中継時は [中継の対応](../media/transport.md)も両端に設定する。 |
| apply | `expiresAtMs, authorizationVersion` を指定し、期限内の適用時刻と版を返す。まだ新規の送出権限は付けない。 |
| permit | `routeId, authorizationVersion, sequence, permitUntilMs` を渡す。準備経路の試験送出も明示的に許可する。 |
| fence | `routeId, authorizationVersion` までの送出を遮断する。指示先が未作成でも遮断済みの版を残す。 |
| release | 接続に属する全経路を遮断し、SFU が所有するキュー、ICE、DTLS、再送履歴、中継の参照を解放した後に SFU 枠の解放を返す。TURN の割当は別に回収する。 |
| inspect | 指定割当の段階、接続状態と失敗理由、適用証跡、経路ごとの mediaStatus・最終許可・停止版、解放の有無を同じ時点の最終 eventSeq とともに返す。 |

上りの公開には、購読者がいなくても公開 ID と送信側接続ごとに内部専用の routeId を作る。bind はこの場合に限り subscriptionId と destinationConnectionId を省く。SDK は現行ソケットの snapshot で本人が active、本人の公開が有効かつミュート解除済み、接続が active または許可された preparing であり、対応する送信 MID の answer が成立したことを送信開始の条件とする。さらにローカルの停止意図を優先する。SFU は台帳上の上りの permit がなければ入力を転送しない。下りと中継の許可は別々に管理する。

SFU は比較に必要な割当連番と停止版を保持し、過去の指示を拒否する。再起動時は起動 ID を変え、旧宛先のパケットと指示を受け入れない。初回指示と管理者変更時は台帳の現担当と割当を確認する。旧担当から既に届いた許可も記録済み期限を超えて使えない。応答は適用済みなら `applied`、旧版なら `stale`、期限切れなら `expired`、不正な入力や ID 再利用なら `invalid`、一時障害なら `unavailable`。適用結果不明なら inspect と同じ指示の再送で照合する。停止中は新しい prepare より fence と release を優先する。

SFU は `POST /internal/v1/events` に割当と同じ識別子、`eventId, eventSeq, op, body` を送り、管理者が照合して記録するまで再送する。op は ICE の `candidate`、接続の `connected / failed`、経路の `flowing / paused / waiting`。候補には公開形式の本文、経路には routeId、失敗には原因を添える。eventSeq は起動 ID と接続 ID の組ごとに 1 から連番で割り当てる。古い起動 ID や接続世代の通知を現行に適用しない。

通知の受理番号は [acknowledge](../quint/eventAck.qnt) で決める。初期値を 0 とし、適用結果と同じ取引で保存する。担当が交代しても最後に保存した番号の次から同じ ID と本文で再送する。

inspect で得た状態は応答の eventSeq より後の更新を上書きできない。欠落区間の照合に使い、inspect だけで ackSeq を進めない。特に ICE 候補は状態の上書きで復元できない。管理者は候補を [ordinal ごとの再送用](../protocol/README.md)に保存してから ACK する。SFU は未確認の通知を接続の容量予算内で保持する。欠落分を復元できない場合は交渉を失敗させ、該当候補だけを取り消す。現接続が失われた場合は同じ参加で復旧する。

## TURN の割当と SFU 枠

[TURN の割当](https://www.rfc-editor.org/rfc/rfc8656.html#section-8.1)は作成したクライアントと coturn が管理する。SDK は対象の PeerConnection を閉じ、ブラウザー側の割当の終了を ICE 実装に委ねる。SFU 自身が TURN クライアントの場合も自分の割当だけを終了する。端末が通知なしに消えた場合は、coturn が最後の更新で確定した割当期限に従って回収する。

[SFU と TURN の使用枠](../quint/placementPolicy.qnt) は独立して数える。TURN の削除・失効は coturn で確認する。短期資格の失効では割当終了を確認できない。

## 配置と回収

- 起動した SFU は初めに隔離状態で実体と台帳を照合する。時計、認可の監視、通信、資源の準備が整ってから受付を開始する。各機種で同じコーデックと中継込みの負荷試験から、接続数、パケット毎秒、入出力帯域、メモリの安全上限を登録する。未測定の本番機種は受付を開始しない。
- 配置時は新旧の重複分を含む各資源の予約量を足し、全項目が上限以内のノードだけを候補にする。公開・購読の追加、層の追加、中継の追加にも差分の余力を求める。宛先ノード間で準備が分かれる場合は試行 ID で個別に確保し、全部揃うまで許可を出さない。失敗時は確保済み分を回収する。
- [配置候補の比較と待機順](../quint/placementPolicy.qnt) には現在の使用量と追加分を分けて渡す。空きがなければ SFU の枠を持たずに待ち、枠返却とノード追加で直ちに再評価する。
- 計画停止時は新規受付を閉じ、対象接続を並べ、移行先に余力がある範囲で並行処理する。未移行、準備中、回収中、残る中継の数と阻害理由を運用者に返す。中断時は未採用の移行だけを取り消し、採用済みの接続を巻き戻さない。実体と台帳の両方が空になってから終了する。
- [送出許可の期限と更新周期](../quint/deadlines.qnt) を使う。これは短時間の更新遅れを吸収しつつ、停止 ACK が消えた際の送出可能期間を制限する設計値である。制御負荷は経路数とともに増える。まとめて処理しても、停止や鍵失効との比較を省略しない。許可の残存時間、期限切れによる停止、取引の再試行、回収の最長待ち時間と実体との差をプール別に監視する。
