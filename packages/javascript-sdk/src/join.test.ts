import { expect, test, vi } from "vitest";
import { JoinAttempt } from "./join.js";
import { SfuError } from "./socket.js";

test("the next lookup waits out the server delay left at the recovery deadline", async () => {
  vi.useFakeTimers();
  try {
    const started = Promise.withResolvers<void>();
    const getGrant = vi.fn(async () => {
      started.resolve();
      throw new SfuError("AUTH_UNAVAILABLE", 25_000);
    });
    const attempt = new JoinAttempt(
      {
        signalUrl: "wss://session.example/v1/signal",
        audience: "test",
        getGrant,
      },
      crypto.randomUUID(),
    );
    const first = attempt.connect({ intent: "recover" }).catch((error) => error.code);
    await started.promise;
    await vi.advanceTimersByTimeAsync(120_000);
    expect(await first).toBe("JOIN_OUTCOME_UNKNOWN");
    expect(getGrant).toHaveBeenCalledTimes(5);

    const controller = new AbortController();
    const next = attempt
      .connect({ intent: "recover", signal: controller.signal })
      .catch((error) => error.code);
    await vi.advanceTimersByTimeAsync(4_999);
    expect(getGrant).toHaveBeenCalledTimes(5);
    await vi.advanceTimersByTimeAsync(1);
    expect(getGrant).toHaveBeenCalledTimes(6);
    controller.abort();
    expect(await next).toBe("ABORTED");
  } finally {
    vi.useRealTimers();
  }
});
