import { test } from "node:test";
import { createServer } from "node:http";
import { fileURLToPath } from "node:url";
import { spawn } from "node:child_process";
import { createHash, X509Certificate } from "node:crypto";
import { readFileSync, mkdtempSync, rmSync } from "node:fs";
import { once } from "node:events";
import { tmpdir } from "node:os";
import { join } from "node:path";
import assert from "node:assert/strict";
import { start } from "./fixture.mjs";

test("Chrome joins and leaves from a registered app origin", { timeout: 30000 }, async (t) => {
  const app = createServer();
  app.listen(0, "127.0.0.1");
  await once(app, "listening");
  t.after(() => app.close());
  const url = "http://127.0.0.1:" + app.address().port;
  const { room, cert } = await start(t, url);
  const { roomId, options, ledger } = await room();
  const result = Promise.withResolvers();
  app.on("request", async (req, res) => {
    if (req.url === "/") {
      res.setHeader("Content-Type", "text/html");
      return res.end(`<script type="module">
        import {createClient} from "/index.js";
        try {
          const client=createClient({... ${JSON.stringify(options)},getGrant:async ({publicKey})=>
            (await fetch("/grant",{method:"POST",body:JSON.stringify(publicKey)})).json()});
          const handle=await client.join("${roomId}");
          await handle.leave();
          await fetch("/"+handle.getState().status);
        }catch{await fetch("/failed");}
      </script>`);
    }
    if (/^\/[a-z-]+\.js$/.test(req.url)) {
      res.setHeader("Content-Type", "text/javascript");
      const entry = import.meta.resolve("@webrtc/javascript-sdk");
      return res.end(readFileSync(fileURLToPath(new URL("." + req.url, entry))));
    }
    if (req.url === "/grant" && req.headers.origin === url) {
      let bytes = "";
      for await (const chunk of req) bytes += chunk;
      res.setHeader("Cache-Control", "no-store");
      return res.end(JSON.stringify(await options.getGrant({ publicKey: JSON.parse(bytes) })));
    }
    if (req.url === "/ended" || req.url === "/failed") result.resolve(req.url);
    res.end();
  });
  const dir = mkdtempSync(join(tmpdir(), "session-browser-"));
  const pin = createHash("sha256")
    .update(new X509Certificate(cert).publicKey.export({ type: "spki", format: "der" }))
    .digest("base64");
  const browser = spawn(
    process.env.CHROME ?? "google-chrome",
    [
      "--headless",
      "--disable-background-networking",
      "--no-first-run",
      "--user-data-dir=" + dir,
      "--ignore-certificate-errors-spki-list=" + pin,
      url,
    ],
    { stdio: "ignore" },
  );
  const done = once(browser, "exit");
  t.after(async () => {
    if (browser.exitCode === null && browser.signalCode === null) browser.kill();
    await done;
    rmSync(dir, { recursive: true, force: true, maxRetries: 3 });
  });
  assert.equal(await Promise.race([result.promise, done.then(() => "Chrome exited")]), "/ended");
  const entries = Object.values(ledger().members);
  assert.equal(entries.length, 1);
  assert.equal(entries[0].reason, "left");
});
