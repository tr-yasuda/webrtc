# シグナリング v1

SDK はアプリ設定の WSS URL に WebSocket を開き、サブプロトコル `sfu.v1` を要求する。サーバーは選択した値を応答に含める。SDK は許可の提示前に、発行応答の `signalUrl` と設定値の一致を確認する。不一致ならソケットを閉じ、許可を送らず設定エラーとして扱う。各 WebSocket メッセージを UTF-8 の JSON オブジェクト一つとして扱う。SDK とサーバーは受信方向に応じて [JSON Schema](schema.json) の `ClientMessage` または `ServerMessage` を検証する。キーの重複、未知の項目、未知の操作、バイナリの本文を拒否する。[RFC 6455](https://www.rfc-editor.org/rfc/rfc6455.html)、[JSON Schema 2020-12](https://json-schema.org/draft/2020-12/json-schema-core)

URL は `wss:` とし、URL や subprotocol に接続許可を載せない。テキストメッセージの上限は 1 MiB で、断片化されていても再構成後の総バイト数で判定する。上限を超えたら `1009`、バイナリは `1003`、UTF-8 が不正なら `1007`、JSON またはプロトコルが不正なら `1002`、認可失敗時はエラーを返した後 `1008` で閉じる。WebSocket の Ping/Pong はフレームで行う。初期値としてサーバーは 15 秒ごとに Ping を送信し、応答が 10 秒以内に届かなければ切断と判定する。猶予と監視間隔は [接続と復旧](../connection.md) の測定対象とする。

## 識別子と要求の結果

全 ID は小文字の UUIDv4 文字列で、値は型の異なる ID として扱う。Room のキーは `(tenantId, roomId)`。Member は参加ごとに新規発行し、公開、購読、接続、経路の ID には別の参加・寿命で同じ値を再発行しない。`requestId` と `negotiationId` は SDK が生成する。`attemptId` は復旧では SDK、初回割当と計画移行では管理側が生成する。`revision` は Room の変更を順序付ける整数、`generation` は Member の採用済み接続を数える整数とする。初回入室は `generation:0`。候補は採用前に `generation` を進めず、次世代に失敗した別の候補は `connectionId` と `attemptId` で区別する。いずれの整数も JSON 上で `2^53-1` 以下とし、上限で巻き戻さない。

| 方向 | メッセージ |
|---|---|
| SDK → サーバー | `{type:"request",op,requestId,body}` を送る。 |
| サーバー → SDK | `{type:"response",op,requestId,status:"ok",body,revision?}` は成功を示す。`revision` がある場合は状態を確定した Room の版を表す。 |
| サーバー → SDK | `{type:"response",op,requestId,status:"pending",retryAfterMs}` は結果が未確定であることを示す。同じ要求の再送で結果を調べられる。 |
| サーバー → SDK | `{type:"response",op,requestId,status:"error",error:{code,retryAfterMs?}}` は失敗を示す。 |
| サーバー → SDK | `{type:"event",op,body}` はサーバーの通知。状態を表す `session.snapshot` は `body.revision` を伴う。 |

変更要求を受け取った Room 管理側は認可と要求の同一性を検査し、状態変更と結果の記録を一つの操作として確定する。受理前の一時的な失敗は結果に固定せず、同じ ID の再試行を許す。キーは認可済みの `(tenantId, roomId, memberId, requestId)` とする。`session.join` のキーは `memberId` の代わりに `(subject, publicKey)` を使う。要求の一致は `op` とデコード後の `body` で判定し、JSON のオブジェクトのキー順や空白は比較しない。再提示する `session.join` の許可と証明は新しいソケット用に更新できる。その場合も Tenant、Room、`subject` と提示鍵は同じ値である必要がある。元の操作の再処理や権限の昇格は起こさない。入室を中止した SDK は、元の要求 ID と `cancel:true` を送る。この指定は元の参加要求の同一性に含めない。Room 管理側は同一の要求キーで排他し、受理済みなら結果を返し、未受理なら取消結果を記録して `NOT_FOUND` を返す。同じキーの Join が後着しても Member を作らない。取消の記録は取消確定から 24 時間保持する。元の作成要求が確定済みだった場合、SDK は返された Member を直ちに退出させる。

既に処理中なら `pending` または確定済みの結果を返す。確定結果の再送で安定 ID や処理結果を変更しない。同じキーで別の操作または本文を送った場合は `IDEMPOTENCY_CONFLICT` を返す。`pending` の要求は、結果を問い直すまでに裏で完了してよい。応答待ちの途中で切れても、SDK は接続回復後に元と同じ ID と本文で再送する。認証段階の Join が `pending` ならソケットを閉じ、新しいチャレンジに対して同じ Join を照会する。参加・公開・購読・ミュート・退出の再送を可能にする記録は Member が有効な間保持し、終了後は [管理 API](../api.md) の保持期間に従う。メディア交換の結果は、対象接続や経路が有効な間保持する。回収された接続に対する再送は `CONNECTION_EXPIRED`、失効した購読経路の再送は `STALE_ROUTE` とし、以前の接続や経路を作り直さない。`session.resume` は新しいソケットの認証であり、そのソケットの nonce と別の `requestId` を使う。`session.sync` は照会のたびに新しい要求を送る。

## 認証と状態同期

1. サーバーは開通直後に `session.challenge` を一度送る。SDK は許可と現在のソケットの challenge に対する証明を `session.join` または `session.resume` で提示する。challenge と許可、署名鍵の検証は [接続許可](../auth.md) に従う。認証前に許可する要求はこの 2 種類に限る。
2. 成功時は `{memberId,generation,revision}` と同じ版の `session.snapshot` をこの順に送る。初回の同期を開始する時点で状態を取得し、それ以降の変更通知を同じ出力順に並べる。SDK は両方を受け取ってから後続の要求を送る。`session.join` は入場だけを確定し、カメラ、マイク、接続枠は取得しない。
   同じ Join の応答を別のソケットで受け直す場合も、有効な参加に対する成功はそのソケットが操作できることを意味する。[管理側の所有権交代](../control.md)と最新状態の取得を経て、同じ Member ID と現在の世代・版を返す。取消済み、終了処理中、終了済みの参加には操作権を渡さない。再認証待ちなら通常の Resume と同じ再認証手順を課す。
3. `session.resume` は同一端末のシグナリングを接続し直し、前のソケットの操作権限を無効にする。旧ソケットから遅れて届いた受信確認や切断は現行ソケットに影響させない。PeerConnection が生きていて配信権限が有効な場合はその接続で通話を続ける。復旧接続が必要な場合は `connection.recover` を別に行う。
4. 指定世代と最新世代が一致する場合は通常の `resume` 許可を使う。応答消失で直前の世代しか分からない場合は、同じ本人・提示鍵で採用済みの直前の候補の `attemptId` に結び付いた照会専用の許可を使える。そのソケットは採用済みのスナップショットの受信まで可能で、SDK は受け取った現行世代で通常の許可を取得し、もう一度ソケットを確立する。照会だけで候補を新規確保したり、現行ソケットの操作権を無効にしたりしない。
5. `session.reauthRequired` を受け取ったら、対象 Member と世代が現行と一致する場合だけ端末の送受信を止める。新しい許可で `session.resume` を行う。署名鍵失効で `self.status` が `reauthorizing` の場合は、SDK が保留中の停止要求を反映した後に `session.ready` を送る。この時点で現権限と許可を再確認し、Room 管理側が既存の経路を再度許可できる。復旧候補が必要なら `connection.recover` を行う。

`session.snapshot` は、その Member が参照してよい Room の状態全体を含む。`members` は有効な Member、`publications` は可視の公開、`subscriptions` は本人の購読、`connections` は本人の有効な接続と候補、`routes` は本人が受信する購読の経路を表す。準備中の別経路は `phase:"preparing"`、一購読につき採用済みの経路は最大一つとする。両端の同時移行では、現行同士、公開者の候補と現購読者、現公開者と購読者の候補の最大 3 経路を載せる。64 購読で最大 192 経路となる。両候補の組や回収中の旧経路は載せない。公開の `mediaStatus` は現接続で有効な上流を SFU が確認した `flowing` と、それを待つ `waiting` を表す。受信経路の `mediaStatus` は媒体待ちの `waiting`、送出可能な `flowing`、帯域による停止中の `paused` を表す。SDK は `flowing` をブラウザーでの受信確認とは区別する。`placement` は接続不要の `idle`、容量待ちの `waiting`、候補が確保された `preparing`、採用済み接続がある `active`。旧接続を維持して移行を準備する間の `placement` は `active` とする。`self.resumeUntil` は維持期限が未設定の間は `null`、期限がある場合は Unix 秒。`connections[].expiresAt` は候補の準備期限の Unix 秒とし、期限ちょうどに失効する。

サーバーは可視状態に変更があった時点で新しい版を送る。認証直後を除き、版を含む成功応答を送る前に、その版以降のスナップショットを送る。SDK は応答で操作結果を確定し、結果の版より古い画面状態を通知しない。複数の変更を一つの最新のスナップショットにまとめてよい。SDK は現在のソケットから来た版だけを受け入れ、同じか古い版の変更通知を無視する。新しいソケットの最初のスナップショットは同じ版でも照合に使う。画面の状態が必要になったら `session.sync` の成功本文から同じ形を取得できる。リソースの欠落はその版では存在しないことを表す。移行時は ID を保つため、経路変更だけで Member の退室・再入室や公開終了を導出しない。

## 公開・購読・停止

| `op` | 要求本文 | 成功の条件 |
|---|---|---|
| `publication.publish` | `{kind,source,muted}` | `kind:"audio"` は `source:"microphone"`、`kind:"video"` は `source:"camera"` または `"screen"` を送る。権限のある本人の公開を作成して `{publicationId}` を返す。入力トラックを割り当てた WebRTC 接続は後続の操作で準備する。 |
| `publication.setMuted` | `{publicationId,muted}` | 同じ ID の本人の公開だけを更新して `{publicationId,muted}` を返す。`true` の成功応答は新たに送出できない状態を意味する。 |
| `publication.unpublish` | `{publicationId}` | 本人の対象公開を終了し、そこへの全購読からの新規送出が停止してから同じ ID を返す。 |
| `subscription.subscribe` | `{publicationId}` | 同じ Room の公開中トラックに購読を作り `{subscriptionId}` を返す。自分の公開を要求した場合は `SELF_SUBSCRIBE` を返す。有効な同じ購読がある場合はその ID を返す。 |
| `subscription.unsubscribe` | `{subscriptionId}` | 本人の対象購読の新規送出を停止し、同じ ID を返す。過去に同じ本人が所有して終了した ID の場合は終了済みとして応答する。新しい購読を探して解除しない。 |
| `session.leave` | `{}` | `ending` を経て、本人の送受信、本人の公開を対象とする他者の受信、新しい復旧・移行の候補を全て無効にし、`ended` の `MemberStatus` を返す。 |

公開や購読の作成と、それを実際に流せる状態は区別する。公開または購読を最初に作成した Member の接続を割り当てる。初回の割当で容量不足の場合は `placement:"waiting"` とし、スケジューラーが再評価する。公開・購読がなくなった Member は新しい枠を割り当てず、残っている接続を回収する。[接続と復旧](../connection.md)

v1 では Room あたり有効な Member は 128、Publication は 512、Member あたり Publication は 4、Subscription は 64 を上限とする。上限を超える新規操作は `RESOURCE_LIMIT` となる。有効な購読の再送や既存の停止をこの理由で拒否しない。offer と answer は SDP、bindings、JSON のエスケープを含む UTF-8 の送信サイズを先に検査する。1 MiB を超える場合は送信せず、移行候補なら候補だけを取り消し、追加操作なら `RESOURCE_LIMIT` とする。既存経路を維持する。PeerConnection あたりの m-section は停止済みも含め 256 までとする。追加に必要なら計画移行と同じ手順で別 PC に移し、既存の媒体を維持する。移行先の枠が不足する場合は追加を要求した公開または購読だけを `RESOURCE_LIMIT` とし、既存の経路を維持する。

停止要求は SDK が端末で先に反映する。サーバーは停止の意図を記録し、適用した版のフェンスを送出元に確認するまで `pending` とする。認可を失った旧経路や送信キューを再使用できないことを確認した時点で成功を返す。`self.status:"ended"` のスナップショットでも、対象 Member の停止確定を確認できる。ネットワークに送出済みのパケットは後から到着しうる。取消した購読は SDK がレンダリングしない。`session.leave` の成功が分からなくなったときは、SDK は新しいメディアを一切準備せず、同じ Member と要求 ID の退出結果を照会する。`MEMBER_ENDED` は停止確定後にだけ返す。別経路での照会には管理 API を使える。

SDK は失敗・再接続をまたいで端末の選択を保持し、成功応答やスナップショットで古い選択を復元しない。同じ公開に対する操作は SDK 内で入れ替えない。`muted:true` は未送信の `muted:false` に優先させる。最新の選択が同じ公開のミュート解除でも、先に送ったミュートの確定を照合してから再開する。ローカル停止の反映待ちは `connection.recover`、候補の `connection.ready` と再認証後の `session.ready` を送る前に解消する。退出開始後はこれらを送らない。

## WebRTC 接続と経路の変更

PeerConnection は Member ごとに採用済みが一つ、準備用が最大一つ。SDK は `connections` に `preparing` の接続が現れたら、指定された `iceServers` で別の PeerConnection を準備する。復旧は `connection.recover {attemptId,baseGeneration}` で要求する。成功の `{attemptId,connectionId}` は割当確定を指し、可視状態に候補が現れてから準備する。復旧用の許可の期限と準備期限は [SFU が初めて適用するとき](../control.md)に再検証する。期限内の適用証跡がある場合、応答の遅れだけで試行を作り直さない。通信障害への対応と計画移行は同じ候補枠を共有する。旧接続の有効性を検証できる場合はその経路を使い続ける。新接続が採用されたら、最新のスナップショットを適用する一回の処理で使用する経路を切り替える。旧接続は別の `connectionId` として閉じ、回収までは容量に数える。

| `op` | 規則 |
|---|---|
| `connection.failed` | `{connectionId,reason}` の対象だけが失敗したと報告する。キャンセルされた候補や既に回収された接続の通知は現行接続に影響させない。 |
| `negotiation.offer` | SDK が `{connectionId,negotiationId,sdp,bindings}` を送り、同じ接続と交渉 ID の `{connectionId,negotiationId,sdp}` の answer を受け取る。`bindings` で MID と送信する公開、または MID と受信する購読・経路を対応付ける。同じ PeerConnection 上では一組ずつ交渉する。同じ offer の応答を再照会する際は要求 ID と SDP を保持する。古い経路に対する offer を SDP 適用前に拒否した場合は rollback し、最新の状態に合わせる。共通コーデックがない新規 m-section は answer で port 0 とし、SDK が対象だけを `UNSUPPORTED_MEDIA` と通知して解除する。 |
| `ice.candidate` | 双方向で `{connectionId,negotiationId,ordinal,candidate:{candidate,sdpMid,usernameFragment}}` を使う。`ordinal` は送信方向・接続・交渉・ufrag ごとに 0 から増やす。受信側は連続した番号だけを順に ICE 実装へ渡し、同じ番号の再送を一回にまとめる。同じ番号に別の本文を使ったら交渉を失敗させる。`candidate:""` はその ICE 世代の終了を示す。 |
| `connection.ready` | `{connectionId,negotiationId}` の接続が WebRTC レベルで使用可能と SDK が確認したときに送る。採用の判定には別途受信確認を要する場合がある。 |
| `subscription.received` | `{subscriptionId,routeId,connectionId,negotiationId,mid}` の新経路からメディアを受け取ったときに送る。サーバーは `routeId` の両端の接続、購読、交渉と今の権限を照合する。 |

ICE 候補は対応する SDP を先に適用してから処理する。応答が失われた場合、SDK は同じ offer/candidate の要求を再送でき、サーバーは新しいソケットの初期スナップショット後に有効な接続・候補の ICE 候補を ordinal 順に再送する。受信側は SDP を適用するまで受信した候補を保持する。交渉終了後も未完了の gathering の交換が済むまで接続・ufrag と対応を保ち、失効した接続または ICE 世代へは適用しない。両端は end-of-candidates 到着後の新規番号を拒否する。同一 PeerConnection の ICE restart は v1 の復旧では使わない。[RFC 8838 §9・§13・§15](https://www.rfc-editor.org/rfc/rfc8838.html)

[WebRTC の相互接続仕様](../media.md) では、使える SDP、トラックの収容と受信確認、候補採用と旧経路の破棄条件を定める。

## 失敗の識別と再試行

| `code` | SDK の処理 |
|---|---|
| `GRANT_EXPIRED` | 同じ本人・提示鍵で新しい許可を要求する。期限切れの復旧候補が破棄された場合は、新しい `attemptId` で復旧する。 |
| `GRANT_REVOKED` | 失効した署名鍵の許可で新規認証が拒否された場合や `session.reauthRequired` を受けた場合は、新しい許可の取得を試す。Member 自体が終了した場合は復旧を止める。退出の確定を待つ SDK は、`retryAfterMs` が指定された終了処理中の拒否から結果照会だけを再試行する。 |
| `GRANT_INVALID`、`PROOF_INVALID`、`UNAUTHENTICATED` | 現ソケットを閉じ、失敗を表に出す。別の許可で再試行するのはアプリが入力を更新した場合に限る。 |
| `AUTH_UNAVAILABLE`、`INTERNAL_UNAVAILABLE`、`CAPACITY_EXHAUSTED` | `retryAfterMs` を尊重する。元の要求が受理されたか分からない場合は同じ ID と本文を使う。新たに試行を開始すると明示された場合は別 ID を使う。 |
| `CANDIDATE_CONFLICT` | `session.sync` で採用状態と候補を照合し、同じ Member の有効な候補を優先する。 |
| `STALE_GENERATION`、`STALE_ROUTE` | `session.sync`、世代が変わっていれば必要に応じて `session.resume` を使う。現在の状態を読み、対象リソースがまだ必要な場合だけ新しい要求を作る。 |
| `CONNECTION_EXPIRED`、`INVALID_NEGOTIATION`、`INVALID_ICE_CANDIDATE` | 対象接続の交渉を止め、`connection.failed` と最新状態で対象を照合する。旧接続がまだ有効なら維持する。 |
| `UNSUPPORTED_MEDIA` | 対象公開・購読を失敗として伝える。対応できる入力ならアプリは新しい公開を作れる。 |
| `MEMBER_ENDED` | 対象 RoomHandle を終了し、自動参加を止める。既に退出処理中なら停止確認として扱う。 |
| `FORBIDDEN`、`NOT_FOUND`、`SELF_SUBSCRIBE`、`BAD_REQUEST`、`IDEMPOTENCY_CONFLICT`、`RESOURCE_LIMIT` | 入力と権限の変更が必要。`RESOURCE_LIMIT` に `retryAfterMs` がある場合だけ時間を置いて再送できる。 |

`pending`、通信断、再試行可能エラーの待機はキャンセル可能とする。既定の再試行は 250 ms から倍増し、10 秒を上限とする。各間隔にはその 0.5 倍から 1 倍の一様な揺らぎを加え、`retryAfterMs` があればそれより短くしない。接続が安定したら間隔を初期値に戻す。アプリ側の応答待ちを 10 秒超えたら SDK は同じ要求を照会できる。10 秒の経過で処理の失敗を確定しない。復旧は `resumeUntil`、候補準備は `expiresAt` に達したら、それぞれ対象の再試行を打ち切る。端末の時刻がサーバーとずれる場合はサーバーの確定結果を優先する。復旧猶予の初期値は通信消失の検出から 60 秒、候補の準備期限の初期値は確保から 15 秒とする。復旧での採用には別途 resume grant の期限も適用する。

## メッセージ例を検証する

[examples.json](examples.json) の各要素は、検証する `$defs` の名前 `schema`、受理または拒否を表す `valid`、入力 `value` を持つ。JSON Schema 2020-12 の検証器へ [schema.json](schema.json) を登録し、各入力を `#/$defs/` と指定の名前から引けるスキーマで検証する。 `ClientMessage` と `ServerMessage` は方向による違いも検査する。例の署名、鍵、SDP は構造検査用のダミーである。実際の署名検証、SDP の受理、メッセージ順、枠と送出の確定は統合試験で検証する。
