# WebRTC PaaS の仕様

参加者は、Wi-Fi が切れたり配信サーバーが交換されたりしても、同じ通話に戻れる。再接続のたびにルームへ入り直したり、視聴相手を選び直したりする必要はない。本人が止めた配信や、主催者が取り消した権限は復活させない。

## 仕様を変更する場所

振る舞いは [Quint](quint)、通信する値の形は [JSON Schema](protocol/schema.json)、証明は [Lean](Sfu) と [Quint から生成した遷移に対する証明](proofs) で管理する。変更したら [moon run spec:check](verification/formal.md) で検査する。

| 対象 | 実行できる仕様 | インターフェースと実装上の注意 |
|---|---|---|
| Room と参加 | [管理 API](quint/management.qnt)、[入室と接続交代](quint/joinSession.qnt)、[入室の取消](quint/joinOutcome.qnt)、[公開と購読](quint/pubsub.qnt) | [REST と SDK](session/api.md) |
| 認証 | [本人確認](quint/credential.qnt)、[鍵取得](quint/keyFetch.qnt)、[失効](quint/keys.qnt) | [鍵・トークン形式](session/auth.md) |
| 復旧 | [再試行](quint/retry.qnt)、[復旧期限](quint/recoveryWindow.qnt)、[再接続](quint/reconnect.qnt)、[SDK の表示](quint/clientState.qnt) | [WSS](protocol/README.md)、[復旧の計測](session/connection.md) |
| 配置と回収 | [配置](quint/placementPolicy.qnt)、[所有権](quint/ownership.qnt)、[送出停止](quint/egress.qnt) | [プロセス境界](architecture/runtime.md)、[永続化](architecture/control.md) |
| 配信 | [ICE](quint/iceOrder.qnt)、[受信確認](quint/transport.qnt)、[帯域](quint/bandwidth.qnt)、[中継](quint/relayPacket.qnt) | [メディア形式](media/transport.md)、[標準の要求](media/standards.md) |

[形式検査の範囲](verification/formal.md) と [実装の受け入れ条件](verification/acceptance.md) に、検証の前提と実機で確かめる項目を示す。

## 通話中に何が起きるか

| 参加者の状況 | SDK がアプリに伝えること | アプリが利用者に求める操作 |
|---|---|---|
| 入室したが配信はまだ届かない | 入室済みと、トラックごとの接続待ち・配信元のミュート・受信開始を区別する。 | 容量待ちなら待機を取り消せるようにする。再入室は求めない。 |
| サーバー交換中も受信できる | 同じ参加者とトラックのまま扱う。退室・再入室の通知や再生の二重化を起こさない。 | 操作を求めない。 |
| 一時的に回線が切れた | 復旧中を伝え、参加者一覧に同じ人を二重に表示させない。復旧したトラックから受信再開を伝える。 | 操作を求めない。復旧中もミュートと退出を選べる。 |
| 再接続の許可が期限切れになった | 既存の通話が有効なら維持する。SDK は許可の再取得を試み、再認証が必要な場合だけ通知する。 | 再認証が必要ならログインを案内する。 |
| 主催者が参加権限を取り消した | 送受信を停止し、参加終了とその理由を伝える。自動再接続を終了する。 | 再試行を促さない。 |
| 復旧猶予が過ぎた | 古い参加と購読を終了し、再入室が必要なことを伝える。 | 本人が希望した場合だけ新たに参加する。 |

通信が切れている間に本人がマイクをミュートしたら、SDK は手元の送信を即座に止める。端末の最新の選択とサーバーの最新の権限が両方とも許可するまで送信を再開しない。退出操作も直ちに端末で送受信と再試行を止める。サーバーからの完了応答が失われた場合は、古い参加 ID で結果を照会する。端末で停止した時点と、サーバー側の退出確定を区別する。

## アプリが操作する対象

Room の識別子に Tenant を含める。Member は参加ごとに識別する。Publication は公開元の Member と公開 ID、Subscription は Publication と購読者の組で識別する。再接続と計画移行ではこれらの ID を維持する。新しい参加と再公開には新しい ID を発行する。

公開と購読の操作例は [pubsubTests.qnt](quint/pubsubTests.qnt) で実行できる。

自分のカメラのプレビューには端末内の映像を使う。自分の音声を遅れて再生しないよう、同じ Member による自己購読は拒否する。自分の映像が見えていても、相手が受信できたことにはならない。

成立条件を満たさない操作は状態を変えない。応答が届かず同じ操作を再送したときは、同じ要求 ID と参加 ID で結果を照合する。古い操作で新しい購読を解除したり、古い接続の切断通知で新しい接続を閉じたりしない。

## 配信とサーバー交換

[接続の需要と枠の集計](quint/resources.qnt)、[並行移行](quint/migration.qnt)、[再生先の切替](quint/playback.qnt)、[退避完了](quint/evacuation.qnt) を個別に検査する。

突然停止した場合は [接続・復旧の契約](session/connection.md) に従う。容量不足、障害の繰り返し、端末からの応答停止があるときに、無瞬断や一定時間内の交換完了は保証しない。
