import { JoinAttempt } from "./join.js";
import { Room } from "./room.js";
import { test, expect, vi } from "vitest";
import * as fc from "fast-check";
import { createClient, SfuError } from "./index.js";

const signalUrl = "wss://session.example/v1/signal";
test("aborting before join never asks for a grant", async () => {
  const getGrant = vi.fn();
  const client = createClient({ signalUrl, audience: "test", getGrant });
  await expect(
    client.join(crypto.randomUUID(), { signal: AbortSignal.abort() }),
  ).rejects.toMatchObject({ code: "ABORTED" });
  expect(getGrant).not.toHaveBeenCalled();
});
test("parallel calls share a request without sharing it across clients", async () => {
  await fc.assert(
    fc.asyncProperty(
      fc.integer({ min: 2, max: 12 }),
      fc.uuid({ version: 4 }),
      async (count, id) => {
        const keys = new Set<string>();
        const getGrant = vi.fn(async ({ publicKey }: { publicKey: JsonWebKey }) => {
          keys.add(JSON.stringify(publicKey));
          throw new Error("not signed in");
        });
        const options = { signalUrl, audience: "test", getGrant };
        const a = createClient(options),
          b = createClient(options);
        const results = await Promise.allSettled([
          ...Array.from({ length: count }, () => a.join(id)),
          b.join(id),
        ]);
        expect(results.every((r) => r.status === "rejected")).toBe(true);
        expect(getGrant).toHaveBeenCalledTimes(2);
        expect(keys.size).toBe(2);
      },
    ),
    { numRuns: 32 },
  );
});
test("a grant for another signaling URL is never presented", async () => {
  const getGrant = async () => ({
    signalUrl: "wss://other.example",
    token: "not.a.grant",
    expiresAt: 0,
  });
  await expect(
    createClient({ signalUrl, audience: "test", getGrant }).join(crypto.randomUUID()),
  ).rejects.toMatchObject({ code: "GRANT_INVALID" });
});

test("canceling inside getGrant stops waiting for a grant that never settles", async () => {
  const controller = new AbortController();
  const client = createClient({
    signalUrl,
    audience: "test",
    getGrant() {
      controller.abort();
      return new Promise<never>(() => {});
    },
  });
  await expect(
    client.join(crypto.randomUUID(), { signal: controller.signal }),
  ).rejects.toMatchObject({
    code: "ABORTED",
  });
});

test("canceling before transmission interrupts the retry delay", async () => {
  vi.useFakeTimers();
  try {
    const controller = new AbortController();
    const asked = Promise.withResolvers<void>();
    const getGrant = vi.fn(async () => {
      asked.resolve();
      throw new SfuError("INTERNAL_UNAVAILABLE", 30000);
    });
    const pending = createClient({ signalUrl, audience: "test", getGrant }).join(
      crypto.randomUUID(),
      { signal: controller.signal },
    );
    const result = pending.catch((error) => error.code);
    await asked.promise;
    await vi.advanceTimersByTimeAsync(0);
    controller.abort();
    await vi.advanceTimersByTimeAsync(0);
    expect(await Promise.race([result, Promise.resolve("still waiting")])).toBe("ABORTED");
    expect(getGrant).toHaveBeenCalledTimes(1);
  } finally {
    vi.useRealTimers();
  }
});

test("cleanup of a canceled join preserves a newer join for the same room", async () => {
  const client = createClient({ signalUrl, audience: "test", getGrant: vi.fn() });
  const id = crypto.randomUUID();
  const controller = new AbortController();
  const channel = {
    send: vi.fn(),
    close: vi.fn(),
    onSnapshot: vi.fn(),
    onDisconnect: vi.fn(),
    receive: vi.fn().mockResolvedValue({
      status: "ok",
      body: { memberId: "me", status: "ended", reason: "left" },
    }),
  };
  const session = { channel, memberId: "me", members: ["me"], revision: 1 };
  const connect = vi
    .spyOn(JoinAttempt.prototype, "connect")
    .mockResolvedValue(session)
    .mockImplementationOnce(async () => {
      controller.abort();
      return session;
    });
  let newer!: ReturnType<typeof client.join>;
  const leave = Room.prototype.leave;
  const leaving = vi.spyOn(Room.prototype, "leave").mockImplementationOnce(async function (
    this: Room,
  ) {
    await leave.call(this);
    newer = client.join(id);
  });
  try {
    await expect(client.join(id, { signal: controller.signal })).rejects.toMatchObject({
      code: "ABORTED",
    });
    expect(await client.join(id)).toBe(await newer);
    expect(connect).toHaveBeenCalledTimes(2);
  } finally {
    leaving.mockRestore();
    connect.mockRestore();
  }
});

test("a backward wall clock adjustment does not extend the join retry window", async () => {
  vi.useFakeTimers();
  try {
    const asked = Promise.withResolvers<void>();
    const getGrant = vi.fn(async () => {
      asked.resolve();
      throw new SfuError("AUTH_UNAVAILABLE", 120000);
    });
    const client = createClient({ signalUrl, audience: "test", getGrant });
    const result = client.join(crypto.randomUUID()).catch((error) => error.code);
    await asked.promise;
    await vi.advanceTimersByTimeAsync(0);
    vi.setSystemTime(Date.now() - 60000);
    await vi.advanceTimersByTimeAsync(120000);
    expect(getGrant).toHaveBeenCalledTimes(1);
    expect(await Promise.race([result, Promise.resolve("still waiting")])).toBe(
      "JOIN_OUTCOME_UNKNOWN",
    );
  } finally {
    vi.useRealTimers();
  }
});

test("canceling a concurrent caller leaves the original join in progress", async () => {
  const grant = Promise.withResolvers<never>();
  const getGrant = vi.fn(() => grant.promise);
  const client = createClient({ signalUrl, audience: "test", getGrant });
  const id = crypto.randomUUID();
  const controller = new AbortController();
  const original = client.join(id);
  await vi.waitFor(() => expect(getGrant).toHaveBeenCalledOnce());
  const aborted = client.join(id, { signal: AbortSignal.abort() });
  const waiting = client.join(id, { signal: controller.signal });
  controller.abort();
  grant.reject(new SfuError("REAUTH_REQUIRED"));
  const results = await Promise.allSettled([original, aborted, waiting]);
  expect(results).toMatchObject(
    ["REAUTH_REQUIRED", "ABORTED", "ABORTED"].map((code) => ({
      status: "rejected",
      reason: { code },
    })),
  );
  expect(getGrant).toHaveBeenCalledTimes(1);
});
