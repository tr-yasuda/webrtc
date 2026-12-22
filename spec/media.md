# ブラウザーと SFU のメディア契約

アプリは公開と購読を `PublicationId` と `SubscriptionId` で扱う。SDK は SDP、ICE、RTP の識別子を各接続内で解決する。再接続、映像品質の変更、計画移行で、アプリが購読し直す必要はない。[適用する標準と試験](standards.md)に、ブラウザー、Rust の WebRTC アダプター、TURN の要件を示す。

## PeerConnection とシグナリング

- メディアの需要が生じた Member に、一つの採用済み `RTCPeerConnection` を持つ。復旧・計画移行では、制御側が枠と `ConnectionId` を発行したときだけ、もう一つを準備できる。SDK は ConnectionId をキーに、ブラウザーのイベントとトラックを管理する。SFU は ConnectionId をキーに SDP・ICE・DTLS・RTP の状態を管理する。
- SDK は `bundlePolicy: "max-bundle"`、`rtcpMuxPolicy: "require"`、制御側が示す `iceServers` で作成する。Unified Plan の一つの BUNDLE transport に音声と映像を載せる。製品の WSS JSON がアプリケーションデータを運ぶ。RTCDataChannel 用 m-section は製品の SDP では受け付けない。
- Offer を作るのは SDK だけとする。SDK は完全な制御 snapshot を適用し、続けて届いた追加・解除を最新状態にまとめる。接続ごとに未確定の offer を一件だけにし、作成中に変更が届いた場合は、その接続の `signalingState` が `stable` に戻ってから次の offer を作る。PC 内の ICE restart は v1 では開始しない。別の PC が新しい ICE 資格情報と DTLS 状態を作る。
- 公開は `addTransceiver(kind, {direction: "sendonly", ...})`、購読経路は `addTransceiver(kind, {direction: "recvonly"})` で準備する。生の送信元トラックは answer と送信許可の両方が得られるまで sender に取り付けない。受信トラックは `RTCTrackEvent.transceiver` の MID を使って購読経路に対応付ける。イベントの到着順、MediaStreamTrack の ID、SSRC のいずれも制御上の識別子として使わない。
- SDK は `setLocalDescription(offer)` 後に確定した MID を用いて、`negotiation.offer` にその時点の全有効 m-section の binding を付ける。公開 binding は `{mid, publicationId}`、購読 binding は `{mid, subscriptionId, routeId}` とする。停止または未使用の m-section は binding を持たない。同じ接続の MID を別の公開、購読経路に使い回さない。停止した m-section の位置・MID とポート 0 の扱いは JSEP と BUNDLE に従う。
- SFU は ConnectionId と negotiationId、制御側の現行 snapshot、m-section の MID・kind・direction・binding の一意性、両方向の共通コーデック、BUNDLE、RTCP multiplexing を検証する。未知・失効済みの公開や経路、異なる Tenant・Room・Member の binding、同じ公開を同一 PC 上で重複送信する binding を拒否する。BUNDLE のみの m-section に含まれるポート 0 は offer での拒否を意味しないため、JSEP/BUNDLE の解析結果で判定する。
- Answer は offer の各 m-section と順序を対応させ、公開を `recvonly`、購読を `sendonly` で受理する。無効な binding を含む要求は SDP 適用前に失敗させ、確立済みの媒体と binding を維持する。新規 section に共通の製品コーデックがない場合は該当 section だけをポート 0 で拒否する。既に受理している section の codec や方向を、合意を失う形で変更する offer は適用前に拒否する。SDK は拒否された section に対応する公開・購読の失敗を報告し、制御側の公開・購読を解除する。Answer が確定した要求の再送には同じ answer を返す。異なる内容を同じ ID に結び付けない。SFU の SDP 適用後に戻せない失敗が起きた場合や、SDK が answer を適用できなかった場合は、その接続を破棄して制御側の復旧手順に進む。制御側が offer を未適用と確定した場合、SDK は rollback 後、最新の snapshot から準備し直せる。

## ICE と送信開始

1. SDK と SFU は offer/answer を適用してから、その記述に対応するリモート candidate を ICE エージェントに渡す。先着した candidate は、認証済みの現行 ConnectionId、negotiationId、usernameFragment が確認できるものだけを上限付きで保留する。未知・終了済みの接続と以前の ICE 資格情報は破棄する。再交渉中も、資格情報が同じなら確立済みの ICE transport と candidate 集合を維持する。
2. WSS の `ice.candidate` は `connectionId`、`negotiationId`、`ordinal`、`candidate: {candidate, sdpMid, usernameFragment}` を運ぶ。方向ごとに ConnectionId・negotiationId・ICE ufrag の組で序数を 0 から振り、再送時は同じ序数と内容を使う。受信側は未受信の序数がある間は後続を保留し、昇順で一度ずつ適用する。ICE 世代と candidate の集合は SDP 交換回数から独立して追跡し、同じ世代の SDP に含まれる candidate を別メッセージで重複適用しない。
3. 空文字の `candidate` を BUNDLE transport の end-of-candidates として、その `sdpMid` と `usernameFragment` を付けて送る。ブラウザーの `icecandidate` における `candidate === null` は gathering の集約通知なので、WSS へ送らない。End-of-candidates または当該 checklist の nomination 後は、同じ ICE 世代の candidate を追加送信しない。WSS が切れていた間の未確定 candidate が必要なら、保存した同じメッセージを再送する。欠損が解消せず接続期限を過ぎた場合は候補を取り消す。
4. ブラウザーと SFU が ICE と DTLS を確立し、SFU が受け取った DTLS 証明書と認証済み SDP の fingerprint を照合した後で、SRTP/SRTCP を扱う。SDK は当該 PC の `connectionState === "connected"` と最新の answer を適用済みであることを `connection.ready` で報告する。制御側は SFU 側の接続状態も確認する。ICE pair 選択、DTLS 接続、`track` 発火だけでは公開や再生の開始を記録しない。
5. SDK は端末の最新の意図、制御側の権限、最新の binding に従い `replaceTrack` で送信元を取り付ける。SFU は採用済みまたは制御側が指定した対向準備経路のみを送出対象とする。回線が一時的に `disconnected` になる場合、SDK は [復旧の契約](connection.md) に従う。WSS の切断だけで SRTP が健全な PC を閉じない。

ブラウザーに UDP 到達性があるときは直接 ICE を試し、UDP が通らないときは TURN over TCP/TLS でも同じ公開・購読を提供する。TURN 資格情報は接続許可のトークンと分け、安全なシグナリングで配布する。TURN の認証と割当の期限により、許可が切れた資格情報で新規割当を作れない。資格情報、SDP、candidate の生値は運用ログと利用者向け診断から除く。

## 音声と映像

Room 内の各トラック種別は共通の転送形式を用いる。v1 の製品プロファイルは Opus `48000/2` の RTP 表記と VP8 `90000` とし、映像は同じコーデックの独立した simulcast 層を扱う。オーディオの SDK 試験素材はモノラルでも Opus の SDP は `48000/2` になる。公開の `source` が `microphone`、`camera`、`screen` のどれかに応じて、SDK と SFU が次の初期設定を選ぶ。SDK はコーデックの指定に `setCodecPreferences` を使える場合に使用し、SFU は受信・送信両方向の answer をこのプロファイルに絞る。Opus の `maxptime` と `maxaveragebitrate` は区間の送信条件として検査し、上流が送る Opus packet を再符号化せずに扱える条件を各下流で交渉する。互換形式のない公開または購読は、公開 ID・購読 ID に紐付く `UNSUPPORTED_MEDIA` を通知する。健全な他のトラックは継続する。

| 種別 | SDK の初期送信設定 | SFU の購読者ごとの選択 |
|---|---|---|
| マイク | Opus 1 stream。Answer の初期設定は `ptime=20` と `usedtx=0` を選ぶ。無音区間はミュートと区別する。 | 音声に先に帯域を割り当てる。 |
| カメラ | VP8 simulcast。初期の上限は `low` 180 kbps / 15 fps / 縮小率 4、`mid` 500 kbps / 24 fps / 縮小率 2、`high` 1.5 Mbps / 30 fps / 縮小率 1。 | SDP で成立し、現在受信できる RID から選ぶ。 |
| 画面共有 | VP8 1 stream、初期の上限は 1.5 Mbps / 15 fps。 | 画面の解像度を保てる単層を使い、帯域不足時は映像を一時停止する。 |

送信設定の数値は製品の実装初期値で、転送帯域や利用者に約束する品質を表さない。ブラウザーや送信元が 3 層を作れない場合は、合意できた RID を使う。Simulcast が成立しない場合はカメラを一層で開始し、その上限は `mid` の初期設定を使う。SDK は `setParameters` により合意済みの encoding の帯域・フレームレートや `active` を変更できる。[確立した simulcast の層数](https://www.w3.org/TR/2025/REC-webrtc-20250313/#simulcast-functionality)を絞った sender は再交渉でも元の層数に戻せない。層数を増やす場合は新しい transceiver に必要な `sendEncodings` を設定して交渉する。コーデック変更も SDP を交渉する。素材の差し替えが既存条件を超えて `replaceTrack` に失敗したときは旧素材を維持できれば維持し、新しい offer を作るか失敗を返す。

### RTP、RTCP と送出順序

- SFU は上流で SRTP/SRTCP を終端し、下流の接続で保護し直す。上流の transport、MID、RID、SSRC、拡張 ID、PT を対応表で解決し、購読経路の PT、SSRC、MID、拡張 ID、シーケンス番号と RTP timestamp へ変換する。PT と拡張 ID は接続・方向ごとの SDP で決定する。下流に上流の transport-wide sequence number を渡さない。媒体の秘密性はブラウザーと SFU の接続ごとに保護する。
- 各購読経路が送出する映像は一層とする。層変更時、SFU は候補層のデコーダーを開始できるキーフレームが揃うまで旧層を継続する。緊急時は旧層を止めて新層のキーフレームを要求する。切替時に下流の SSRC、RTP sequence の連続性と timestamp の再生順を保ち、VP8 payload header の PictureID と TL0PICIDX が存在する場合は連続するよう付け替える。32/16 bit カウンターの折返しは RFC の順序で扱う。上流の CNAME と Sender Report に対応した A/V 時間を保ち、独立した公開元同士には同期を要求しない。各公開元の CNAME は送信先 PC ごとに生成した短命の CNAME へ対応付け、同一公開元の音声・映像は下流で同じ CNAME を使う。
- SFU は下流の RR、NACK、PLI、FIR、輻輳フィードバックをその下流の SSRC と接続で処理する。再送は期限内の送出履歴を使い、合意した RTX PT と RTX SSRC の対応で行う。別購読者の再送系列、古い route、解除後のパケットを共有しない。キャッシュミスでデコードの再開に必要なら上流に PLI を送り、同一ソースの同時要求を集約する。SR、RR、SDES、BYE はライブラリの各 RTP セッションで処理し、上流 RTCP パケットを下流へそのままコピーしない。
- 下流ごとに、受信者のフィードバックを使う輻輳制御と paced な送信キューを持つ。RFC 8888 の CCFB（`a=rtcp-fb:* ack ccfb`）を両側が交渉できる場合は、各下流でそれを使用する。CCFB を交渉できなければ、SDP で合意した TWCC を使用する。フィードバックを二重に帯域推定へ適用しない。両方の経路で `rtc-interceptor` の `Gcc` と `CongestionControlInterceptor` を使用する。利用できない場合も RR の区間損失と RTCP の RFC 8083 circuit breaker を消費する。帯域推定器のない RR 経路は初回 300 kbps から開始し、有効な RR 区間で損失率が 10% 以上なら現在値を 0.7 倍、2% 以下なら 5% 増やし、それ以外は維持する。下限と上限は 32 kbps と 2 Mbps とする。circuit breaker が発動した経路は送出を止め、制御側へ経路異常を伝える。合意した TMMBR や SDP の受信帯域制限がより低い上限を示す場合も従う。
- SFU は推定帯域の 85% 以内に、音声、必要な RTCP・RTX、映像の順で帯域を割り当てる。複数映像の初期優先順は画面共有、カメラとし、同種は安定した SubscriptionId 順とする。各層は設定上限と、直前 1 秒の実送信率の大きい方で予算を取り、最も高い収まる層を選ぶ。音声を割り当てた後に最小層も収まらなければ、その映像は一時停止する。下げる判断は次の制御周期で適用し、上げる判断は 2 秒続けて条件を満たした後で適用する。周期の初期値は 200 ms とする。キューは音声 60 ms、映像 120 ms の期限を超えたパケットを捨てる。映像は未送出のフレーム単位で裁定し、参照フレームの欠落を起こしたら次のデコード可能な出発点を待つ。RTCP の制御用送信に常に余地を残す。
- SFU 間の同一 Publication の中継は宛先 SFU ごとに共有する。宛先に必要な層の集合を送る。購読者の設定変更で、宛先に必要な層がなくなったらその層を止める。最後の購読が消えたら経路を解放する。中継の容量不足はブラウザー下流の帯域推定と別に扱い、下位の層を選ぶか映像を止める。再送、RTCP、移行の準備経路で使う帯域も容量の判定に含める。

## SFU 間の中継

一つの公開を別の SFU で複数人が購読する場合、制御側は `(PublicationId, 宛先 SFU)` の採用済み中継を一つにまとめる。公開者移行の準備中に限り、異なる公開元 ConnectionId から同じ宛先へ候補中継を追加できる。中継を共有しても、宛先 SFU のブラウザー向け送出の許可と再送履歴は購読ごとに分ける。

各中継は、公開元 SFU が宛先 SFU へ開く持続的な QUIC 接続を一つ使う。互いのサービス証明書を TLS 1.3 で検証し、検証済みの SFU ID が制御側の割当と一致するときだけ採用する。ALPN は `sfu-relay/1` とし、0-RTT では要求も媒体も受け付けない。RTP は QUIC DATAGRAM、制御は公開元が開く単一の双方向 stream で送る。QUIC/TLS と輻輳制御は Rust の `quinn-proto` と `rustls` に委譲し、ソケットに渡す直前の送出権限は SFU が判定する。[QUIC](https://www.rfc-editor.org/rfc/rfc9000.html)、[QUIC の TLS](https://www.rfc-editor.org/rfc/rfc9001.html)、[QUIC DATAGRAM](https://www.rfc-editor.org/rfc/rfc9221.html)、[quinn-proto](https://docs.rs/quinn-proto/0.11.19/quinn_proto/)

制御 stream の一件は 4 byte big-endian の本文長と続く UTF-8 JSON オブジェクトとする。本文は 32 KiB 以下。各メッセージは `{op,relayId,epoch,body}` で、`relayId` は小文字 UUIDv4、`epoch` は JSON の安全な整数とする。制御側が公開元 ConnectionId、宛先 SFU、`PublicationId`、割当世代、送出期限を記録する。両 SFU はその記録に基づく現行の許可だけを使用し、相手の自己申告で許可を作らない。QUIC が切れた場合は、制御側が新しい epoch を発行してから接続し直す。送出期限を過ぎた接続は、権限の確認なしに延長しない。

| `op` と方向 | 本文と結果 |
|---|---|
| `open` 公開元 → 宛先 | `{publicationId,sourceConnectionId,layers}`。各 `layers[]` は `{rid,ssrc,payloadType,extensions}`。一つの epoch が持つ層は最大 3。単層の `rid` は `null`。Layer index はこの配列の 0 始まりの添字。拡張は受け取る可能性がある `{id,uri}[]` を列挙する。上流の SSRC が SDP で分からなければ、最初の認証済み RTP で対応が確定した層から開く。既に通知した layer index で RID、SSRC、PT を置き換えない。これらの対応が変わったら、新しい epoch で開き直す。 |
| `opened` 宛先 → 公開元 | `{layerIndices}` で受信する層を返す。割当、期限、QUIC DATAGRAM の合意、媒体の対応を確認し、受信準備を完了してから送る。公開元は受信するまで RTP を送らない。 |
| `layers.add` 公開元 → 宛先 | `{layers}`。後から SSRC と RID の対応が判明した層を既存の層一覧の末尾に追加する。宛先が `layers.set` で index を要求してから送信する。 |
| `layers.set` 宛先 → 公開元 | `{layerIndices}`。必要な層の集合を置き換える。空集合は全層の一時停止を示す。 |
| `senderReport` 公開元 → 宛先 | `{layerIndex,rtpTimestamp,ntpSeconds,ntpFraction}`。3 つの timestamp 成分は unsigned 32-bit の整数とする。宛先はこれを使って購読経路の Sender Report を生成する。 |
| `keyFrame.request` 宛先 → 公開元 | `{layerIndex}`。公開元が当該層のキーフレームを既存の RTP source へ要求する。 |
| `close` 双方向、`closed` 逆方向 | 本文は `{}`。受け手は当該 epoch の送出と再組立てを停止し、残った媒体を捨ててから `closed` を返す。制御側は応答消失に備えて送出 lease の最終期限を保持する。 |
| `error` 双方向 | `{code}`。値は `stale`、`forbidden`、`unsupported`、`invalid` のいずれか。当該 epoch を停止する。 |

DATAGRAM の先頭 36 byte は順に `version:u8=1`、`relayId:16 bytes`（UUID の標準バイト順）、`epoch:u64`、`serial:u64`、`layerIndex:u8`、`fragmentIndex:u8`、`fragmentCount:u8`。整数は network byte order とする。後続は SRTP 認証を終えた元の RTP パケットの bytes。上流の RTX は元の系列に戻してから扱う。RTP パケットごとに serial を 0 から振り、同じ接続の epoch 内で再利用しない。元の RTP パケットは最大 4096 byte。QUIC が示す DATAGRAM 上限から 36 byte を引いた範囲で分割し、1～8 片の範囲で `fragmentIndex` を 0 から順に振る。分割できないパケットは破棄して記録する。

宛先は `opened` を送った現行 epoch の DATAGRAM だけを受け付ける。各 layer の RTP SSRC・PT を `open` の内容と照合する。分割片は同じ serial・layer index・fragment count の片だけをまとめ、最初の片から 40 ms または台帳で確認した当該中継の送出許可期限の早い方までに揃わなければ破棄する。再組立てには中継ごとに最大 256 パケットを保持する。最大受信 serial から 4095 以内を受信範囲とし、再組立てを完了した serial をその範囲で記録する。重複やそれ以前の遅延片で同じ RTP パケットを二度配信しない。DATAGRAM の再送は行わず、映像のデコード再開に必要な場合だけキーフレームを要求する。中継単位の輻輳を QUIC で制御し、送信待ちの媒体が期限を過ぎたら破棄する。

停止の対象となる中継では、送出直前の検査に失敗した時点で未送信の QUIC DATAGRAM を破棄する。該当データを transport 内部から個別に除けない場合は、I/O への受渡しを止めて中継の QUIC 接続を閉じ、当該 epoch を再利用しない。中継上の `closed` が配送できなければ、停止後に管理側への応答で確認を返す。宛先も旧 epoch のデータや閉鎖済み購読を送出しない。最大長の RTP 分割、fragment の欠落・遅着、再接続後の旧 epoch の到着、最後の購読の解除と中継の回収を試験する。

## 移行で新しい受信経路を確認する

制御側は、購読 ID、公開元・購読先の ConnectionId と両端の準備試行、現在の権限と購読条件、その試験経路の中継 epoch を一つの `routeId` に対応付ける。いずれかが変わったら新しい routeId を発行する。WSS snapshot の `routes` が、対象購読者に `subscriptionId`、`routeId`、`publisherConnectionId`、`subscriberConnectionId`、`phase`、`mediaStatus` を伝える。SFU はその route に対応する送出の成立を記録する。

1. 購読者移行では候補 PC 上に、公開者移行では各購読者の既存 PC 上に、新しい受信 transceiver を一つ増やす。SDK は offer を作って候補経路を固有の MID に関連付ける。現在の採用済み経路の MID と受信トラックは保持する。公開側 SDK は現行の snapshot で本人が active、公開が有効かつミュートされておらず、当該 preparing 接続の公開 MID が answer で受理されたことを試験送信の許可とする。SFU 内部の転送許可は別途必要になる。準備期限中は、公開・購読の双方で最新権限とローカル意図が許す media を、指定された候補経路へ試験送出できる。
2. SDK は候補の受信トラックにだけ結び付いた `RTCRtpReceiver.getStats()` を参照する。映像は inbound RTP の `framesDecoded` が 1 以上増えたとき、音声は同じ inbound RTP report の `totalSamplesReceived - concealedSamples` が増えたときに受信を報告する。新しい report の初期値は 0 とする。必要なら候補映像を利用者に見えない muted・playsInline の video 要素でデコードする。可搬性とバックグラウンド時の挙動は実ブラウザーで検証する。必須の統計が得られない場合、タイムアウト時の処理に従う。
3. SDK は `subscription.received` で `{subscriptionId, routeId, connectionId, negotiationId, mid}` を送る。制御側は現行の両端 ConnectionId、関連する権限・購読条件・試行と照合し、さらに SFU の当該 MID への試験送出実績を必要とする。以前の routeId からの報告は適用しない。採用前に候補の受信喪失が判明した場合は確認を失効させる。本人の候補 PC が失敗した場合はその PC について `connection.failed` を送る。公開者側の候補が失敗した場合は、公開者または SFU の失敗通知で確認を失効させる。購読者は相手の PC を閉じず、旧経路を維持する。NegotiationId はその MID の binding を受理した交渉と照合する。別のトラックを追加する再交渉だけでは受信確認を失効させない。受信報告は切替時の再生途切れを抑えるために使う。これを認可の根拠にしたり、ブラウザーの再生や端末のスピーカー出力の証明として扱ったりしない。無関係な Member や購読の変更で有効な報告を消さない。
4. 制御側は移行の全対象経路について現在の受信確認を揃える。公開者がミュート中、対象購読がない、または帯域のため制御側で映像を一時停止済みで当該経路の `mediaStatus` が `paused` の場合は、対象が再開するまで受信確認を待たない。待機中にミュート解除や経路変更が確定した場合、切替判定を取り直す。
5. Snapshot が新しい route を `active` と伝えたら、SDK は同じ SubscriptionId の出力を切り替える。SDK は旧トラックを無効にしてから、アプリに新しい `receiving.track` を通知する。アプリは購読ごとに一つの再生先を持ち、その割当を差し替える。候補接続の audio は採用前に再生しない。古い binding と試験経路は解除する。準備が失敗したら候補だけを閉じる。旧接続がすでに失われている場合は同じ Member の復旧として扱う。

## ミュート、解除、再生の状態

- SDK はアプリ所有の入力から専用のトラックを clone して sender に取り付ける。SDK は本人がミュートした時点で自ら所有する全 clone を無効にし、稼働中・準備中の全 sender で `replaceTrack(null)` を行う。無効化中にブラウザーが生成しうる無音・黒画面と、実際の収録データの送出を区別する。遅れて成功した `replaceTrack` や offer に対しても、最新の意図が許可しなければ収録トラックを付けない。
- 購読解除または退出を選んだときは、SDK が対象の受信トラックを即時無効化して、古い通知が出力を戻さないようにする。SFU は ingress、queue 追加、ネットワーク送出、SFU 間中継、再送のすべてで、現在の公開・購読・両端接続世代・lease を確認する。古い試験経路も同じ条件で遮断する。Rust adapter は、再送とペーサーを含む出力を I/O 層に渡すまで binding の所有情報を保持する。パケットをソケットへ渡す直前に許可と期限を再検査し、書き込みの再試行でも評価し直す。TCP の部分書き込みの後で送出許可を失った場合は、残りのバイトを送らず当該 TCP 接続を閉じる。制御側は [停止 ACK と期限による代替の条件](control.md) を全送出元で満たしてから成功を返す。切替だけで終了した経路にも同じ送出時検査を行う。[接続と復旧の契約](connection.md)
- SDK はトラック単位で、購読設定済み、媒体待ち、受信確認済み、送信元ミュート、帯域による一時停止を区別する。経路の `mediaStatus: "flowing"` は SFU が送出していることを表す。SDK は当該受信を観測してから受信確認済みとする。受信確認後でも `HTMLMediaElement.play()` が自動再生制限で拒否されたら、アプリから利用者の操作で再生を再試行できるようにする。再生の測定は受信の測定と分け、映像は表示コールバック、音声はメディア要素の再生状態と音声サンプルの進行を記録する。端末のスピーカーから音が出たかは、試験端末で音声素材の再生を確認する。

## 初回接続と旧経路を失ったときの採用

初回接続と障害復旧では、相手が未接続でも本人の接続を確立できるようにする。本人の有効な binding、SFU の接続完了、SDK の `connection.ready`、管理側の権限・期限と適用証跡が揃えば、その接続を採用する。相手の受信待ちで他の購読まで止めない。既に通話できる経路を置き換える場合だけ、前節の受信確認を採用の条件に加える。公開者と購読者が同時に移る場合は、各候補と相手の現接続の組を先に準備する。片方が採用されたら他方の候補から新しい現接続への経路を再確認する。

採用後に追加された購読や初回の有効経路でも、SDK は同じ受信統計を確認するまで `receiving` を通知しない。接続は成立したが媒体が来ない場合は、ミュート、帯域停止、公開元の未接続、鍵の再認証を区別する。それらの理由がなく、送出可能になってから準備期限と同じ時間を過ぎても受信を確認できない場合は、対象 binding と SFU の送出実績を再照合し、映像ならキーフレームを再要求する。次の同じ期間でも受信できなければ対象購読を `failed` とし、他の通話は維持する。接続自体が失敗したら直ちに復旧に進む。
