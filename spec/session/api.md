# アプリサーバー API と TypeScript SDK

アプリサーバーは Room を作り、アプリで認証した利用者にだけ参加用の許可を渡す。ブラウザーは SDK で入室し、選んだ音声・映像だけを公開・購読する。入室時に相手がいなくても `join()` は完了する。映像の表示と音声の再生は、購読が `receiving` になった後でアプリが行う。

## アプリサーバーから呼ぶ REST API

REST のリクエストは HTTPS の管理 API に送る。Tenant に限定した管理資格を `Authorization: Bearer <apiKey>` に入れる。Room は URL と管理資格の Tenant で解決し、他 Tenant の Room、Member は `404 NOT_FOUND` とする。本文がある場合はリクエスト・レスポンスともに `application/json` を使う。資格や接続許可を返すレスポンスには `Cache-Control: no-store` を付ける。管理資格の形式、操作権限と失効の判定は [接続許可と署名鍵](auth.md) に従う。

| リクエスト | 本文と成功の条件 |
|---|---|
| `POST /v1/rooms` | `{}` と `Idempotency-Key` ヘッダーに UUIDv4 を送る。Room を作成して `201 Created` と `{tenantId,roomId}` を返す。同じ Tenant、キー、本文で再送すると作成済みの Room を返す。 |
| `POST /v1/rooms/{roomId}/grants` | 参加用は `{purpose:"join",subject,permissions:{publish,subscribe},publicKey}` を送る。再接続用は `{purpose:"resume",subject,memberId,generation,publicKey}` を送る。採用応答を受け取れず直前世代から照会する場合は `attemptId` を加える。`201 Created` と `{token,expiresAt,signalUrl}` を返す。`expiresAt` は Unix 秒。 |
| `GET /v1/rooms/{roomId}/members/{memberId}` | 本文なし。`200 OK` と `MemberStatus` を返す。`active`、`reauthorizing`、`ending`、`ended` を区別し、終了処理中・確定済みには `reason` を返す。 |
| `DELETE /v1/rooms/{roomId}/members/{memberId}` | 本文なし。以後の送出を SFU が停止した時点で `200 OK` と `ended` の `MemberStatus` を返す。確認待ちなら `202 Accepted` と `{status:"pending",retryAfterMs}` を返す。同じ Member を `GET` で照会するか同じ `DELETE` を再送する。退出済みの Member にも記録済みの結果を返す。 |

`subject` はアプリの認証済みアカウントに対応する不透明な識別子とする。アプリサーバーが利用者の認証と Room への権限を判定し、`subject` と `permissions` を決める。`publicKey` は SDK が提供する公開 JWK で、秘密鍵は SDK が保持する。再接続時もアプリサーバーが現在のログインと Room への参加権限を確認し、認証したアカウントから subject を補う。ブラウザーの自己申告は使わない。PaaS が対象 Member の subject、鍵、権限、接続世代を照合する。短期許可の再発行で参加や容量の割当は増えない。

REST 本文の型は [JSON Schema](../protocol/schema.json) の `$defs` にある `CreateRoomRequest`、`Room`、`CreateGrantRequest`、`Grant`、`MemberStatus`、`TerminationPending`、`HttpError` を使う。HTTP エラーの本文は `{error:{code,retryAfterMs?}}` とする。`retryAfterMs` があるときはその時間が経過してから再送する。

| HTTP | `code` と呼び出し側の処理 |
|---|---|
| `400` | `BAD_REQUEST`。本文、ID、JWK、または必須のヘッダーを修正する。 |
| `401` | `UNAUTHENTICATED`。サーバーは [Bearer challenge](https://www.rfc-editor.org/rfc/rfc9110.html#section-15.5.2) を `WWW-Authenticate: Bearer` で返す。アプリサーバーの管理資格を更新する。 |
| `403` | `FORBIDDEN` または `GRANT_REVOKED`。権限の確認が必要で、自動再送を止める。終了処理中の `GRANT_REVOKED` に `retryAfterMs` が付いた場合は、終了結果の照会だけを再試行できる。 |
| `404` | `NOT_FOUND`。存在と Tenant を確認する。Member の終了記録の保持期限を過ぎても返る。 |
| `409` | `IDEMPOTENCY_CONFLICT` または `STALE_GENERATION`。同じキーに異なる入力を使った処理を止める。世代の競合では、採用された候補の `attemptId` を SDK が持っている場合だけ `attemptId` 付きの復旧許可を要求し直す。 |
| `410` | `MEMBER_ENDED`。復旧を止める。利用者が希望する場合は新しい参加を行う。 |
| `429` | `RESOURCE_LIMIT`。`retryAfterMs` を待つ。Room や Member の構成上限を超えた場合は `retryAfterMs` を省略する。 |
| `503` | `AUTH_UNAVAILABLE` または `INTERNAL_UNAVAILABLE`。待ってから送る。Room 作成は同じ `Idempotency-Key` を使う。 |

管理 API が開始した強制退出の理由は `revoked` とする。本人がオフラインで退出する場合、SDK でローカル停止を行う。アプリサーバーが別経路で退出を仲介できる場合は、同じ Member を対象に `DELETE` を行う。理由は強制退出として記録する。アプリは `GET` の `ending` を退出確定と表示しない。終了状態の記録と参加操作の再送結果は、参加終了後少なくとも 24 時間照会できる。Join の結果が不明な場合、SDK は初回送信から最大 120 秒間、同じ要求 ID と提示鍵で照会する。期限切れの Join を新しい要求に置き換えるには利用者が改めて入室を選ぶ。

## SDK の入口

[入室・入力トラック・購読・停止の判定](../quint/clientCommands.qnt) と [再送時のテスト](../quint/clientCommandsTests.qnt) を SDK の操作に対応させる。

アプリは `createClient({signalUrl,audience,getGrant})` に、PaaS 環境の WSS URL と audience、自分のアプリサーバーから許可をもらう非同期関数を渡す。SDK は許可の URL と設定した URL の一致を確認する。許可を取り直すときも同じ関数を使う。

```ts
type GrantRequest =
  | { purpose: "join"; roomId: RoomId; publicKey: JsonWebKey; signal: AbortSignal }
  | { purpose: "resume"; roomId: RoomId; publicKey: JsonWebKey; memberId: MemberId;
      generation: number; attemptId?: AttemptId; signal: AbortSignal };

type Grant = { token: string; expiresAt: number; signalUrl: string };
declare function createClient(options: {
  signalUrl: string;
  audience: string;
  getGrant(request: GrantRequest): Promise<Grant>;
}): Client;

interface Client {
  join(roomId: RoomId, options?: { signal?: AbortSignal }): Promise<RoomHandle>;
}

interface RoomHandle {
  readonly memberId: MemberId;
  getState(): RoomState;
  watchState(listener: (state: RoomState) => void): () => void;
  publish(track: MediaStreamTrack, options?: { muted?: boolean; source?: "camera" | "screen" }): Promise<PublicationId>;
  setMuted(publicationId: PublicationId, muted: boolean): Promise<void>;
  unpublish(publicationId: PublicationId): Promise<void>;
  subscribe(publicationId: PublicationId): Promise<SubscriptionId>;
  unsubscribe(subscriptionId: SubscriptionId): Promise<void>;
  leave(): Promise<void>;
  retryAuthentication(): void;
}
```

`RoomId`、`MemberId`、`PublicationId`、`SubscriptionId`、`AttemptId` は型の異なる不透明な文字列とする。`getGrant` でアプリ側の再認証が必要なら `SfuError` の `REAUTH_REQUIRED` で拒否する。ログイン後に `retryAuthentication()` を呼ぶと、参加が有効な場合だけ許可を再取得する。入室前の `REAUTH_REQUIRED` は `join()` の失敗として返す。入室前に待機を中止したい場合は `AbortSignal` を使う。端末で入室を取り消した後は結果だけを照会する。入室済みと判明したら SDK は同じ Member の退出を確定させる。制御に到達できない場合はサーバーの復旧猶予で解放する。

| 呼び出し | Promise の成功と、その前後に観測できる状態 |
|---|---|
| `join` | `MemberId` が確定し、その Member の初期状態を受け取ってから解決する。既に入室済みの同じ Client と Room への呼び出しは同じ `RoomHandle` を返す。並行した入室は一つにまとめる。別の Client または別のページでの入室は新しい Member になる。 |
| `publish` | 公開 ID を確定して解決する。`muted` の既定値は `false`。送出開始は接続と交渉で別に確定する。SDK は渡されたトラックから公開専用の clone を作る。公開を終了したら SDK が clone を停止する。アプリは入力装置を手放すときに自分で `track.stop()` する。 |
| `subscribe` | 購読 ID を確定して解決する。同じ Publication への同時または連続の呼び出しは有効な購読を共有する。解除後に購読し直すと新しい購読 ID を受け取る。 |
| `setMuted(id,true)`、`unpublish`、`unsubscribe` | 対象の端末での送信または受信表示を直ちに止める。送出の停止が確定してから解決する。 |
| `setMuted(id,false)` | 公開再開の意図が確定してから解決する。SDK は現権限、現接続または許可された準備経路、最新のローカル意図を照合してからトラックを送る。 |
| `leave` | 端末の送受信、再接続、候補を直ちに停止する。制御側の退出と送出停止を確認してから解決する。同じ `RoomHandle` の繰り返しは同じ退出処理を共有する。退出の照会中に `REAUTH_REQUIRED` で拒否された場合は、ログイン後に同じハンドルで `leave()` を呼び直す。SDK は `leaving` を維持し、元の要求 ID で退出結果を照会する。 |

`publish` は `kind` が `audio` または `video` で `readyState` が `live` のトラックを受け付ける。映像の `source` の既定値は `camera` とし、画面共有では `screen` を指定する。音声は `source` を省略し、内部では `microphone` と扱う。ブラウザーが SDK の clone に `ended` を通知したら、SDK は同じ `publicationId` を解除する。入力トラックをアプリから停止する場合は、先に `unpublish(publicationId)` を呼ぶ。元トラックに対する `stop()` から clone の終了イベントは発生しない。[Media Capture and Streams §4.3.1](https://www.w3.org/TR/mediacapture-streams/#track-life-cycle)

リモートトラックに対しアプリが `stop()` を呼ぶ必要はない。購読終了時や経路の置き換え時に SDK が対応する受信割当を破棄する。

`SfuError` は機械判定用の `code`、`retryAfterMs?` を持つ。WSS のエラーコードに加え、SDK は `REAUTH_REQUIRED`、`ABORTED`、`INVALID_TRACK`、`CLOSED`、`JOIN_OUTCOME_UNKNOWN` を使う。応答を失った操作は再送で結果を確認し、成功・恒久的失敗・参加終了のどれかが分かるまで Promise を未解決にする。退出後の公開・購読は `CLOSED` で拒否する。期限までに入室の結果が分からなければ `join()` は `JOIN_OUTCOME_UNKNOWN` で拒否する。送信済みの入室結果が分からないまま `REAUTH_REQUIRED` または `JOIN_OUTCOME_UNKNOWN` を受け取った場合、同じ Client で同じ Room に `join()` を呼び直すと、元の要求 ID と提示鍵で照会を再開する。アプリは未解決の終了処理と確定済みの終了を状態で区別できる。

## 受信と復旧を表示する

[clientState](../quint/clientState.qnt) が表示状態と通知先を決める。[joinOutcome](../quint/joinOutcome.qnt) は入室の応答消失と取消の前後関係を扱う。`RoomState` は不変の値で、Room ごとに通知を直列化する。通知中の `getState()` はリスナーが受け取った状態を返す。

| `RoomState` の項目 | 意味 |
|---|---|
| `status` | `joined`、`recovering`、`reauthRequired`、`leaving`、`ended` のいずれか。シグナリングだけの断でメディアが続く間は `joined` を維持する。メディア障害・再認証による停止は `recovering`、アプリの再認証が必要な場合は `reauthRequired` にする。終了理由は `endReason?: "left" \| "revoked" \| "recoveryExpired"` で返す。 |
| `members` | `readonly MemberId[]`。一時切断中の参加者も参加が有効なら残す。 |
| `publications` | `readonly {publicationId,memberId,kind,source,muted}[]`。公開者が退出・公開を終了したら取り除く。 |
| `ownPublications` | `readonly LocalPublicationState[]`。本人の公開ごとの送信・待機・停止・失敗を示す。 |
| `subscriptions` | `readonly SubscriptionState[]`。SDK が受信対象として扱う購読ごとの状態。解除直後は `ending` にし、送出停止確定または公開の終了通知で取り除く。 |

`LocalPublicationState` は `{publicationId,kind,source}` に、`{status:"waiting",reason:"connecting"|"capacity"}`、`{status:"recovering"}`、`{status:"muted"}`、`{status:"sending"}`、`{status:"ending"}`、`{status:"failed",error:SfuError}` のいずれかを加えた型とする。`sending` は採用済みの接続で SFU が権限のある上流メディアを確認した状態とする。解除確定後は一覧から取り除く。非対応コーデックで失敗した公開や購読は、解除要求を確定し、アプリが失敗を確認できる状態を通知する。

`SubscriptionState` は `{subscriptionId,publicationId,kind}` と次のどれかを持つ。`{status:"waiting",reason:"connecting"|"capacity"}`、`{status:"recovering"}`、`{status:"muted"}`、`{status:"paused",reason:"bandwidth"}`、`{status:"receiving",track:MediaStreamTrack}`、`{status:"ending"}`、`{status:"failed",error:SfuError}`。取得済みの `track` の差し替えは同じ `subscriptionId` の `receiving` として通知する。`track` を `receiving` にする条件は、採用された経路で [受信確認](../media/transport.md#移行で新しい受信経路を確認する) を終え、最新の許可と選択が受信を認めていること。

アプリは `subscriptionId` ごとに再生先を一つ保持する。`receiving` で受け取った `track` をその再生先に割り当て、同じ購読でトラックが変わったら置き換える。それ以外の状態または購読が消えたときは割当を外す。ブラウザーが音声の自動再生を拒否した場合は、アプリが利用者の操作で再生する。SDK の `receiving` はブラウザーの再生許可や利用者が実際に聞けたことを表さない。

## 通話画面の使用例

次の例では画面が選んだ公開 ID を `selectedVideo` とし、ローカルのカメラトラックは画面が取得済みとする。アプリ自身の認証を扱う `requestGrantFromAppServer` で REST の接続許可を SDK に渡す。

```ts
const client = createClient({
  signalUrl: "wss://sfu.example.invalid/v1/signal",
  audience: "sfu-example",
  getGrant: requestGrantFromAppServer,
});
const room = await client.join(roomId, { signal: cancelJoin.signal });
const local = await room.publish(cameraTrack);
const wanted = await room.subscribe(selectedVideo);

const unwatch = room.watchState(({ subscriptions }) => {
  const selected = subscriptions.find((item) => item.subscriptionId === wanted);
  const track = selected?.status === "receiving" ? selected.track : undefined;
  if (track) {
    const previous = video.srcObject as MediaStream | null;
    if (previous?.getVideoTracks()[0] !== track) {
      video.srcObject = new MediaStream([track]);
    }
  } else {
    video.srcObject = null;
  }
});

async function leaveCall() {
  const left = room.leave();
  unwatch();
  video.srcObject = null;
  cameraTrack.stop();
  await left;
}
```

退出ボタンを押した時点で通話画面を停止できる。退出の確定を表示する処理は `leaveCall()` の完了を待つ。
