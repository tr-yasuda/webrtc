# 接続許可と署名鍵

参加を選ぶと、ブラウザ SDK はアプリのサーバーから短期の接続許可を受けてシグナリングを認証する。公開鍵がローカルにあり、接続が集中していなければ、公開鍵の取得を待たずに進める。許可の発行と WebSocket の開設は並行できる。入室、受信開始、復旧完了は [接続と復旧の契約](connection.md) に従って別々に扱う。

## アプリサーバーの管理資格

運用者は Tenant に管理資格を発行する。値は `<credentialId>.<secret>` とし、前半を UUIDv4、後半を 32 バイトの暗号学的乱数のパディングなし base64url とする。PaaS は発行時の応答で一度表示し、台帳には資格 ID、secret の SHA-256、Tenant、許可した操作、有効期限、失効状態を保持する。アプリのサーバーは資格を保管し、HTTPS 管理 API の `Authorization: Bearer <apiKey>` で提示する。PaaS は認可前に資格 ID で検索して secret のダイジェストを定数時間で照合する。許可する操作は Room 作成、許可発行、Member 照会、Member 終了を個別に割り当てる。Room の対象を限定した資格では、台帳に登録した Room だけを操作できる。 [RFC 6750 §2.1](https://www.rfc-editor.org/rfc/rfc6750.html#section-2.1)

資格の交換時は同じ Tenant に新しい資格を発行し、アプリのサーバーが新しい資格で呼べることを確認してから旧資格を取り消す。期限切れや失効した資格で新しい REST 処理が確定しないよう、確定時に最新の資格版を照合する。発行済み grant には発行を許可した資格 ID を記録する。漏洩などで管理資格を緊急失効させた場合、その資格で発行した grant で新しい参加・復旧・経路再許可を確定しない。既にその資格で認可した参加を停止する必要がある場合は、運用者が対象の Member を終了させる。

## 許可を発行する

アプリのサーバーは利用者を認証し、その利用者に対象 Room の利用を認める場合にだけ、サーバー用資格で PaaS の `POST /v1/rooms/{roomId}/grants` を呼ぶ。PaaS はサーバー用資格から Tenant を得て、Room と発行権限を照合する。ブラウザには発行用の資格を渡さない。SDK はアプリが登録したコールバックに Room、用途、端末の公開 JWK を渡し、再接続では Member と接続世代も渡す。アプリのサーバーはブラウザが指定した subject や権限を採用せず、自身の認証と権限判定で決める。

| 用途 | 発行 API の JSON body | PaaS が発行する条件 |
|---|---|---|
| 初回参加 | `{purpose:"join",subject,permissions:{publish,subscribe},publicKey}` | Tenant 内の Room が参加を受け付け、発行資格が当該 Room と要求した権限を扱える。subject は Tenant 内でアプリが管理する安定した不透明 ID とする。 |
| 現世代への再接続 | `{purpose:"resume",subject,memberId,generation,publicKey}` | 当該利用者の認証を確認したアプリから要求を受け、対象 Member が有効で、接続世代と登録済み公開鍵が一致する。PaaS はアプリが確認した subject が Member と一致する場合だけ最新の権限を使用する。 |
| 応答が失われた切替の照会 | `{purpose:"resume",subject,memberId,generation,publicKey,attemptId}` | 直前の世代で成功した直近の切替試行と、subject、Member、世代、鍵、試行 ID が一致する。照会専用の許可を発行する。 |

応答の JSON body は `{token,expiresAt,signalUrl}` とする。`expiresAt` は Unix 秒の整数で JWT の `exp` と一致し、`signalUrl` は PaaS の `wss:` のシグナリング URL とする。現在世代に対する発行要求で世代が変わっていたら `STALE_GENERATION` を返す。SDK は直前の世代で成功した可能性がある試行を持つ場合に限り、試行 ID を付けて照会用許可を求める。Member の終了処理中は `GRANT_REVOKED` と `retryAfterMs` を返し、すべての停止を確認した後にだけ `MEMBER_ENDED` を返す。終了状態は管理 API で照会できる。鍵を失った場合は従来の参加を譲渡せず、アプリの認証を経て、利用者が希望した場合に新たに参加する。通常の入室の許可切れでは、まだ通話している利用者に再入室を求めない。

発行サービスだけが PaaS の署名鍵を使用する。`iss`、`aud`、鍵取得先をデプロイ設定に登録する。 `aud` は環境ごとの固定文字列とし、シグナリングサーバー間で共有する。同じサイトのステージングと本番でも異なる `aud` を使う。利用者が送った URL や未検証 JWT によって発行元を追加しない。grant の発行応答は `Cache-Control: no-store` を付ける。 [RFC 7519 §4.1](https://www.rfc-editor.org/rfc/rfc7519.html#section-4.1) [RFC 8725 §3](https://www.rfc-editor.org/rfc/rfc8725.html#section-3)

## 許可と提示者を検証する

[credential](../quint/credential.qnt) は、形式検査と署名検証の結果を受け取り、提示者・期限・復旧可能な世代を照合する。[境界例](../quint/credentialTests.qnt) には直前世代の照会と別ソケットでの再利用を含めた。

接続許可は compact JWS の JWT とする。保護ヘッダーは `{alg:"ES256",typ:"sfu-grant+jwt",kid}` とする。payload の必須属性を次に示す。未知の属性、重複 JSON メンバー、異なる型の値を拒否する。ブラウザ SDK は payload を認証結果として利用しない。

| 属性 | 値と判定 |
|---|---|
| `iss`, `aud` | それぞれ登録済みの発行元、宛先と完全一致する単一文字列。 |
| `sub`, `tenantId`, `roomId` | 空でない subject と Tenant、Room の ID。操作と対象 Member の台帳と一致させる。 |
| `credentialId` | grant の発行を許可した管理資格の UUIDv4。発行台帳上の Tenant と一致させ、緊急失効された資格から発行した grant を拒否する。 |
| `purpose`, `permissions` | `join` または `resume` と、`publish` と `subscribe` の真偽値。現在の権限と突き合わせ、古い grant で権限を取り戻せないようにする。 |
| `iat`, `nbf`, `exp` | Unix 秒の整数。発行時に `nbf = iat - 1`、`exp = iat + 60` を設定する。検証側の信頼できる UTC 時計を使い、`nbf <= now`、`iat <= now + 1`、`now < exp` を要求する。期限側には猶予を足さない。 |
| `jti` | 発行ごとに生成する 16 バイトの暗号学的乱数を base64url のパディングなしで表した文字列。発行元は衝突した値を再使用しない。 |
| `cnf.jwk` | 所有を証明する公開鍵。公開鍵の形式を `{kty:"EC",crv:"P-256",x,y}` に限定する。 |
| `memberId`, `generation` | `resume` に限って必須。接続世代の wire 表現はシグナリング契約に従う。 |
| `attemptId` | 照会専用の `resume` に限って必須。この許可では候補を確保せず、既に確定した試行結果と現在の参加状態を返す。 |

ES256 と JWS の検証は既存ライブラリを使用する。許可された発行元の JWKS から `kty:"EC"`、`crv:"P-256"`、`alg:"ES256"`、`use:"sig"` を持ち、`kid` が完全一致する鍵を一つ選ぶ。`kid` は発行元に対して一意のパディングなし base64url 文字列とし、長さを 22〜64 ASCII 文字に制限する。すべての P-256 JWK の `x` と `y` は、それぞれ 32 バイトの座標をパディングなし base64url で表した値とする。アルゴリズムを固定し、ヘッダーに追加の鍵や参照先を含む場合は拒否する。JWT は署名と上表の条件をすべて満たした後にだけ認可処理に渡す。 [RFC 7515](https://www.rfc-editor.org/rfc/rfc7515.html) [RFC 7518 §3.4, §6.2.1](https://www.rfc-editor.org/rfc/rfc7518.html#section-6.2.1) [RFC 8725 §3.1](https://www.rfc-editor.org/rfc/rfc8725.html#section-3.1)

1. SDK は secure context の Web Crypto で P-256 の署名鍵を作る。秘密鍵は非抽出として SDK のメモリに保持し、同じ参加の再接続では同じ鍵を使う。エクスポートした公開 JWK から `kty`、`crv`、`x`、`y` を取り出してコールバックへ渡す。ページ消失や再読込で鍵を失った場合、元の Member の自動復旧はできない。アカウントの本人性はアプリの認証に依存する。
2. サーバーは WebSocket を開いた後、`session.challenge` で `{nonce,audience}` を送る。`nonce` は 32 バイトの暗号学的乱数を base64url のパディングなしで表す。サーバーは nonce を発行したソケットに結び付けて最大 10 秒保持する。期限内に最初の `session.join` または `session.resume` を受けると、成功・失敗にかかわらず nonce を消費する。失敗後にやり直す SDK は新しいソケットで新しい nonce を得る。
3. SDK は grant の `jti` を読み取り、`{aud,nonce,jti}` に compact JWS で署名する。保護ヘッダーは `{alg:"ES256",typ:"sfu-proof+jwt"}` とする。 `aud` はチャレンジの `audience`、`nonce` は当該ソケットのチャレンジ、`jti` は同じメッセージに含む grant の値とする。JWS の ES256 署名は RFC 7518 §3.4 の 64 バイト形式とする。SDK は `token` と `proof` をシグナリングメッセージの JSON body で送る。
4. サーバーは grant の `cnf.jwk` で proof を検証し、用途と audience、nonce、jti の一致を確認する。公開鍵の同一性は RFC 7638 の SHA-256 JWK Thumbprint で比較する。Member に登録した鍵との一致を再接続時にも要求する。署名・属性・提示者の検証結果には、`iss`、`aud`、`kid`、`iat`、`nbf`、`exp`、`credentialId`、`jti`、`sub`、`tenantId`、`roomId`、`purpose`、`permissions`、提示鍵の thumbprint を必須とする。復旧時は `memberId` と `generation`、照会専用ならさらに `attemptId` を渡す。URL、ログ、エラー応答、分析イベントに token、proof、nonce、公開鍵、利用者識別子を含めない。

proof は RFC 7800 で表現した鍵に対するこのサービスの WSS チャレンジ応答である。SDK はアプリ設定の WSS URL でソケットを開き、許可を提示する前に `signalUrl` がその設定と、grant の `aud` とチャレンジの `audience` が設定済みの宛先と一致することを確認する。サーバーはアプリの登録済み Web Origin からだけ接続を受け付け、grant の Tenant が当該 Origin を許可することも確認する。 [RFC 7800 §3.2](https://www.rfc-editor.org/rfc/rfc7800.html#section-3.2) [RFC 7638 §3](https://www.rfc-editor.org/rfc/rfc7638.html#section-3) [Web Cryptography API](https://www.w3.org/TR/WebCryptoAPI/#ecdsa) [RFC 6455 §10.2](https://www.rfc-editor.org/rfc/rfc6455.html#section-10.2)

## 候補の確保と採用

Room 管理側はソケット認証済みの検証結果を受け取り、操作を認可する etcd トランザクションで鍵台帳の参照版、管理資格の緊急失効、現参加・権限・世代・候補を照合する。鍵台帳は発行元、`kid`、鍵の thumbprint、許可された署名開始・終了時刻、検証期限、失効状態を保持する。公開鍵の取得元と認可確定用の台帳は同じ管理側で更新する。最新の台帳を照合できなければ確定しない。台帳と既存権限を確かめるために通常経路で別の鍵取得サービスを呼ばない。

同じ `requestId`、Room、subject、公開鍵による Join の再送は、新しい grant でも元の Member または確定済みの取消結果を返す。一つの Join grant の `jti` で複数の Member を確保しない。SDK は送信前に `requestId` を作り、結果不明の間は維持する。元の要求が未確定の間に同じ ID、本人、鍵で `cancel:true` を受け取った場合、サーバーは取消を確定し、後から到着した元の要求で参加を作らない。既に参加が確定していた場合は元の Member を返し、SDK はその Member の退出を要求する。サーバーは Join grant の最終期限まで `jti` と確定した要求の対応を保持し、参加の生存中と終了後 24 時間は `requestId` と Member の対応を保持する。取消の記録も取り消し確定から 24 時間保持する。SDK が結果を自動照会する期限は初回送信から 120 秒とし、期限を越えた結果不明の Join を自動で新規要求に置き換えない。

`session.resume` でシグナリングを認証し、状態を同期する。`connection.recover` で候補を確保し、採用の仮確保には鍵台帳、Member、公開鍵、接続世代、試行 ID、現在の権限、許可の期限、候補の期限をもう一度照合する。仮確保には参照した権限の版と、grant の期限と候補の準備期限の早い方を添える。有効化する SFU は最初の適用時に、自身の信頼できる時計に誤差上限を加えた時刻がこの期限より前であることを確かめ、適用した版と時刻を記録する。入場だけの Join はシグナリングサーバーが有効化する。期限内の適用証跡が得られない場合は、同じ試行を照会し、適用がなければ仮確保を取り消す。確定済み試行への再送には、許可が切れた後でも、別の有効な許可で本人と鍵を確認して過去の結果を返せる。同じ世代の別試行は、既に生きている候補があれば枠を増やさず待機する。真偽値だけの認証キャッシュや古い検証結果を新しい世代に移さない。

| 結果 | SDK の動作 |
|---|---|
| `GRANT_EXPIRED` | Member が有効なら新しい grant を取得する。旧通話が使える間は維持する。 |
| `GRANT_REVOKED` | 鍵の緊急失効による `session.reauthRequired` 後は新しい grant を取得する。Member の権限失効で拒否された場合は、通話の停止確定を待つ。 |
| `AUTH_UNAVAILABLE` | 鍵取得または権限確定が一時的にできない。指定の再試行時刻と分散したバックオフに従い、参加者の退出操作を妨げない。 |
| `GRANT_INVALID`, `PROOF_INVALID` | 同じ資格を自動で繰り返し送らない。SDK は失敗をアプリに伝える。 |
| アプリが `REAUTH_REQUIRED` を返す | SDK は利用者がアプリに再認証する必要があることを通知する。 |

## 公開鍵をキャッシュする

以下の時間と上限は初期実装の設定値とする。PaaS の鍵取得サービスは設定済み HTTPS URL で `200 OK` と JWKS を返す。ヘッダー `X-SFU-Keyset-Revision` に発行元内で増加する非負の十進整数を返す。レスポンスには `Cache-Control: no-store` を付け、現在の公開鍵集合を一貫したスナップショットとして返す。取得側は HTTPS の証明書とホスト名を検証し、リダイレクトに追随しない。JWKS の JSON body は最大 32 KiB、鍵は最大 8 本とする。同じ `kid` の重複や、既存の `kid` と異なる公開鍵素材を含むスナップショットを採用しない。同じ版の再取得では、同じ鍵集合であることを確認する。 [RFC 7517 §4.5, §5](https://www.rfc-editor.org/rfc/rfc7517.html#section-4.5)

鍵取得の判定は [keyFetch](../quint/keyFetch.qnt)、同時要求と更新失敗は [keyCache](../quint/keyCache.qnt) で検査する。プロセスごとに定期取得の開始を分散する。発行元単位で取得を共有し、未知の `kid` ごとの記録を増やさない。署名不正で再取得しない。リージョン単位でも取得を制限し、接続受付と別の予算を使う。緊急失効は常に Room 管理側で判定する。

## 計画ローテーション

1. 運用者が新しい鍵を用意すると、PaaS は新しい `kid` で公開鍵集合と鍵台帳に追加する。署名開始予定時刻の少なくとも 60 秒前に公開し、参加を受け付けるリージョンそれぞれで新鍵を取得できることを確認する。準備が確認できなければ計画上の切替を延期する。
2. 署名鍵の選択は発行元の台帳にある一つの現用 `kid` に従う。切替時に旧鍵の署名終了時刻を記録する。発行サービスは署名結果を返す前に使用した鍵と発行判断時刻を照合し、旧鍵で新規発行が続かないようにする。検証側は許可の `iat` が該当鍵の署名期間内にあることを確かめる。生成途中に切り替わった場合は新鍵で発行をやり直せる。
3. 旧鍵は署名終了から 61 秒以上公開し、既に発行した旧鍵の grant の `exp` が過ぎるまで検証に使う。60 秒の grant 寿命に 1 秒の発行時計差を含める。公開を終えた鍵は検証用台帳で退役として扱い、`kid` を再使用しない。退役は確立済みの参加を終了しない。

## 緊急失効と通話の再認証

秘密鍵漏洩などで運用者が鍵を緊急失効させたら、発行元の台帳を更新し、既にキャッシュされた署名鍵があっても失効鍵での入室・復旧確定・送出許可の発行を止める。通常の公開期間が残っていても鍵を公開集合から外し、準備済みの代替鍵があれば切り替える。代替鍵が使えなければ、古い鍵で発行を続けず入室・再認証を利用不可と返す。失効と候補確定が競合したときは同じ台帳の版を比較し、失効が先に成立した場合は候補を採用しない。

各 Member は直近の通話許可に使った `kid` を持つ。失効した `kid` に基づく Member の送出許可を更新しない。当該 Member を入出力に含む経路の SFU に失効を通知し、送出直前に許可を再確認させる。送出許可は発行判断から最大 2 秒で失効し、更新周期は 500 ms とする。上限 100 ms の時計誤差を考慮し、SFU は `now + 100ms < permitUntil` の間だけ送出できる。信頼できる時刻を得られないときは送出を停止する。確定待ちの最大期限は送出許可を渡す前に台帳へ記録する。運用画面は、失効の台帳反映と、対象 SFU で停止を確認したか[期限で代替できる条件](../architecture/control.md)の下で管理側の時計が `now - 100ms >= permitUntil` に達したことを区別する。

SDK は現在の Member と世代に対する `session.reauthRequired` の `{memberId,generation,reason:"SIGNING_KEY_REVOKED"}` を受けたら送受信を止める。SDK は登録済みの鍵で新しい resume grant を取得し、新しい WSS で `session.resume` を行う。Room 管理側は非失効鍵の grant、元の subject と鍵、現在の世代と権限を再確認して、当該 Member の認可に使う `kid` を置き換える。SDK は最新のミュート・退出・購読取消の要求を反映してから `session.ready` を送り、管理側は現権限と許可を再確認して経路を許可する。`session.ready` の時点で再認証用 grant が失効していれば送出を保留し、期限切れなら `GRANT_EXPIRED`、緊急失効なら `GRANT_REVOKED` を返す。SDK は新しい grant で Resume からやり直す。失効前に準備した候補は、別の署名鍵であっても参加の認可版が変更された時点で取り消す。物理経路が既に使えなければ接続の復旧も行う。アプリ側で本人を再確認できない、Room の権限が終了した、または復旧猶予が切れた場合は、従来の参加の送受信を再開しない。

接続許可はシグナリングと Room の認可に使う。TURN 資格、ICE、DTLS 証明書、メディア暗号は各プロトコルの既存実装を使用し、JWT の署名鍵やブラウザの所有証明鍵を転用しない。
