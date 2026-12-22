# WebRTC PaaS

アプリに音声・映像の通話機能を組み込むためのサービスです。アプリはルームと参加者を指定し、サービスが接続先の選択や切断後の復旧を受け持つ設計です。

現在はローカル環境で、ルームの作成から JavaScript SDK による入室、取消、退出までを実行できます。接続先の SFU の選択、SDP の交換、音声・映像の転送は[仕様](spec/README.md)の段階です。

## ルームに参加するまで

1. アプリのバックエンドが [session-server](apps/session-server) の管理 API でルームを作成します。
2. アプリが [JavaScript SDK](packages/javascript-sdk/src/index.ts) の `client.join(roomId)` を呼ぶと、SDK は `getGrant` を通じてバックエンドに参加許可を求めます。管理用の資格情報はバックエンドに残ります。
3. SDK は参加許可を使って WebSocket で入室を要求します。session-server は [room-membership](packages/room-membership) の判定に従って参加状態を etcd に保存し、SDK に参加者一覧を返します。
4. アプリは入室後に受け取った `RoomHandle` の `leave()` で退出します。入室の完了前なら `AbortSignal` で取り消せます。

## 応答が届かなかったら

入室の応答が届く前に利用者が取り消した場合、入室と取消のどちらが先にサーバーへ届くかは分かりません。session-server は同じ要求 ID で両者を照合し、取消が先に届いた場合も結果を保存します。遅れて届いた入室要求で参加者が残るのを防ぎます。

この順序の違いを [Quint のモデル](spec/quint/joinOutcome.qnt)で検査し、[入退室の結合試験](e2e/session.mjs)で SDK とサーバーの振る舞いを確かめています。

## 設計と検証

- [管理 API と SDK](spec/session/api.md) と [シグナリング](spec/protocol/README.md) に、アプリとサービスの間でやり取りするデータと失敗時の扱いをまとめています。
- [実装の担当範囲](spec/architecture/runtime.md) から、各操作の処理と、メディア接続を含む構成をたどれます。
- [形式検査の範囲](spec/verification/formal.md) と [受け入れ条件](spec/verification/acceptance.md) に、モデルで検証する性質と実機で確かめる条件を示しています。
