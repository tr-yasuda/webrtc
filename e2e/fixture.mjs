import { execFileSync, spawn } from "node:child_process";
import { createHash, randomBytes, randomUUID, generateKeyPairSync } from "node:crypto";
import { once } from "node:events";
import { mkdtempSync, rmSync } from "node:fs";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { setDefaultCACertificates } from "node:tls";
import { setTimeout as sleep } from "node:timers/promises";
import assert from "node:assert/strict";
import { validate } from "../spec/protocol/registry.ts";

async function port() {
  const server = createServer().listen(0, "127.0.0.1");
  await once(server, "listening");
  const { port } = server.address();
  server.close();
  return port;
}

function tenant() {
  const secret = randomBytes(32);
  const id = randomUUID();
  return {
    bearer: id + "." + secret.toString("base64url"),
    record: {
      id,
      tenant: randomUUID(),
      digest: createHash("sha256").update(secret).digest("hex"),
      expires: Math.floor(Date.now() / 1000) + 3600,
      operations: ["create", "grant", "read"],
    },
  };
}

export async function start(t, appOrigin) {
  const directory = mkdtempSync(join(tmpdir(), "join-"));
  const processes = [];
  t.after(async () => {
    for (const child of processes.reverse()) {
      if (child.exitCode === null && child.signalCode === null) {
        const done = once(child, "exit");
        child.kill();
        await done;
      }
    }
    rmSync(directory, { recursive: true });
  });
  const endpoint = "http://127.0.0.1:" + (await port());
  const peer = "http://127.0.0.1:" + (await port());
  const db = spawn(
    "etcd",
    [
      "--data-dir",
      directory,
      "--listen-client-urls",
      endpoint,
      "--advertise-client-urls",
      endpoint,
      "--listen-peer-urls",
      peer,
      "--initial-advertise-peer-urls",
      peer,
      "--initial-cluster",
      "default=" + peer,
    ],
    { stdio: "ignore" },
  );
  processes.push(db);
  for (let i = 0; ; i++) {
    if (
      await fetch(endpoint + "/health").then(
        (r) => r.ok,
        () => false,
      )
    )
      break;
    assert(i < 100 && db.exitCode === null, "etcd did not start");
    await sleep(100);
  }
  const origin = "https://127.0.0.1:" + (await port());
  const signalUrl = origin.replace("https:", "wss:") + "/v1/signal";
  const audience = "test-sfu";
  const { privateKey } = generateKeyPairSync("ec", { namedCurve: "prime256v1" });
  const key = privateKey.export({ type: "pkcs8", format: "pem" });
  const cert = execFileSync(
    "bash",
    [
      "-c",
      'cat | openssl req "$@"',
      "req",
      "-x509",
      "-new",
      "-key",
      "/dev/stdin",
      "-subj",
      "/CN=localhost",
      "-addext",
      "subjectAltName=IP:127.0.0.1",
      "-days",
      "1",
    ],
    { input: key, encoding: "utf8" },
  );
  setDefaultCACertificates([cert]);
  const issuer = generateKeyPairSync("ec", { namedCurve: "prime256v1" });
  const tenants = [tenant(), tenant()];
  const config = {
    endpoint,
    origin,
    appOrigin: appOrigin ?? origin,
    signalUrl,
    audience,
    key,
    cert,
    signingKey: issuer.privateKey.export({ type: "pkcs8", format: "pem" }),
    verificationKey: issuer.publicKey.export({ type: "spki", format: "pem" }),
    credentials: tenants.map((v) => v.record),
  };
  function launch(address = origin) {
    const child = spawn("../target/debug/session-server", [], {
      stdio: ["pipe", "ignore", "inherit"],
    });
    processes.push(child);
    child.stdin.end(JSON.stringify({ ...config, origin: address }));
    return child;
  }

  async function ready(server) {
    for (let i = 0; ; i++) {
      if (
        await fetch(origin).then(
          () => true,
          () => false,
        )
      )
        break;
      assert(i < 300 && server.exitCode === null, "control did not start");
      await sleep(100);
    }
  }
  let server = launch();
  await ready(server);

  async function restart() {
    const exited = once(server, "exit");
    server.kill("SIGKILL");
    await exited;
    server = launch();
    await ready(server);
  }

  async function secondServer() {
    return launch("https://127.0.0.1:" + (await port()));
  }

  async function api(path, body, index = 0, id = randomUUID(), scheme = "Bearer ") {
    const response = await fetch(origin + "/v1/rooms" + path, {
      method: body ? "POST" : "GET",
      headers: {
        authorization: scheme + tenants[index].bearer,
        "content-type": "application/json",
        "idempotency-key": id,
      },
      body: JSON.stringify(body),
    });
    return { status: response.status, body: await response.json() };
  }
  async function room() {
    const id = randomUUID();
    const result = await api("", {}, 0, id);
    assert.equal(result.status, 201);
    validate("Room", result.body);
    assert.deepEqual(await api("", {}, 0, id), result);
    const { roomId, tenantId } = result.body;
    assert.equal(tenantId, tenants[0].record.tenant);
    async function getGrant({ publicKey }) {
      const body = {
        purpose: "join",
        subject: "fixture",
        publicKey,
        permissions: { publish: true, subscribe: true },
      };
      const path = "/" + roomId + "/grants";
      assert.equal((await api(path, body, 1)).status, 404);
      const response = await api(path, body);
      assert.equal(response.status, 201);
      validate("Grant", response.body);
      return response.body;
    }
    async function storeEnded(ids, revision) {
      const prefix = "/v1/" + tenantId + "/rooms/" + roomId + "/";
      const encoded = (text) => Buffer.from(text).toString("base64");
      const put = (path, value) => ({
        request_put: { key: encoded(prefix + path), value: encoded(JSON.stringify(value)) },
      });
      const ended = {
        owner: 0,
        resume_until: null,
        reason: "left",
        permissions: { publish: true, subscribe: true },
      };
      const success = ids.map((id) => put("members/" + id, ended));
      success.push(put("revision", revision));
      const response = await fetch(endpoint + "/v3/kv/txn", {
        method: "POST",
        body: JSON.stringify({ success }),
      });
      assert.equal(response.status, 200);
      assert.equal((await response.json()).succeeded, true);
    }
    function ledger() {
      const prefix = "/v1/" + tenantId + "/rooms/" + roomId + "/";
      const response = JSON.parse(
        execFileSync(
          "etcdctl",
          ["--endpoints", endpoint, "get", prefix, "--prefix", "-w", "json"],
          { encoding: "utf8" },
        ),
      );
      const members = {},
        canceled = [];
      for (const row of response.kvs ?? []) {
        const path = Buffer.from(row.key, "base64").toString().slice(prefix.length);
        assert(!/^(slots|relays|turn)\//.test(path));
        const value = JSON.parse(Buffer.from(row.value, "base64").toString());
        if (path.startsWith("members/")) members[path.slice(8)] = value;
        if (path.startsWith("joins/") && value.canceled) canceled.push(path);
      }
      return { members, canceled };
    }
    return {
      roomId,
      ledger,
      storeEnded,
      options: { signalUrl, audience, getGrant },
      member: (id, index) => api("/" + roomId + "/members/" + id, undefined, index),
    };
  }
  return { origin, room, cert, api, restart, secondServer };
}
