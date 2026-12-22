#!/usr/bin/env bash
set -euo pipefail
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
pnpm --dir packages/javascript-sdk pack --pack-destination "$work"
printf '%s\n' '{"private":true,"type":"module"}' > "$work/package.json"
pnpm --dir "$work" add --offline --ignore-scripts "$work"/*.tgz
cat >"$work/client.ts" <<'TS'
import {createClient, type Client, type RoomHandle} from "@webrtc/javascript-sdk";
const client: Client = createClient({
  signalUrl: "wss://session.example/v1/signal",
  audience: "example",
  async getGrant({publicKey}) {
    if (publicKey.d) throw new Error("private key");
    throw new Error("no login");
  }
});
const join = (id: string): Promise<RoomHandle> => client.join(id);
if (typeof join !== "function") throw new Error();
TS
pnpm exec tsc --ignoreConfig --noEmit --strict --target ES2024 --module NodeNext "$work/client.ts"
node "$work/client.ts"
