import validate from "./server-message.js";
export class SfuError extends Error {
  readonly code: string;

  readonly retryAfterMs?: number;

  constructor(code: string, retryAfterMs?: number) {
    super(code);
    this.code = code;
    this.retryAfterMs = retryAfterMs;
  }
}

function parseMessage(wire: string) {
  const message = JSON.parse(wire);
  if (!validate(message)) throw new SfuError("BAD_REQUEST");
  // JSON.parse は同名キーを上書きするため、スキーマ検証後も元の文字列で照合する。
  const objects: Set<string>[] = [];
  for (const [token] of wire.matchAll(/"(?:[^"\\]|\\.)*"(?:\s*:)?|[{}]/g)) {
    if (token === "{") objects.push(new Set());
    else if (token === "}") objects.pop();
    else if (token.endsWith(":")) {
      const key: string = JSON.parse(token.slice(0, -1));
      const keys = objects.at(-1)!;
      if (keys.has(key)) throw new SfuError("BAD_REQUEST");
      keys.add(key);
    }
  }
  return message;
}

export class Channel {
  private readonly socket: WebSocket;
  private readonly queue: ReturnType<typeof parseMessage>[] = [];
  private invalid = false;
  private disconnected?: () => void;

  set onDisconnect(callback: () => void) {
    this.disconnected = callback;
    if (this.stopped) queueMicrotask(callback);
  }
  private wake?: () => void;
  private stopped = false;
  private listener?: (revision: number, members: string[]) => void;

  set onSnapshot(listener: (revision: number, members: string[]) => void) {
    this.listener = listener;
    while (this.queue.length && this.deliverSnapshot(this.queue[0])) this.queue.shift();
  }

  private deliverSnapshot(message: ReturnType<typeof parseMessage>) {
    if (!this.listener || message.type !== "event" || message.op !== "session.snapshot")
      return false;
    this.listener(message.body.revision, message.body.members);
    return true;
  }

  constructor(url: string) {
    this.socket = new WebSocket(url, "sfu.v1");
    this.socket.onmessage = (e) => {
      if (this.stopped) return;
      if (
        typeof e.data !== "string" ||
        new TextEncoder().encode(e.data).length > 1048576 ||
        this.queue.length >= 8
      ) {
        this.close();
        return;
      }
      let message;
      try {
        message = parseMessage(e.data);
      } catch {
        this.invalid = true;
        this.close();
        return;
      }
      if (this.deliverSnapshot(message)) return;
      this.queue.push(message);
      this.wake?.();
    };
    this.socket.onclose = this.socket.onerror = () => {
      if (this.stopped) return;
      this.stopped = true;
      this.wake?.();
      this.disconnected?.();
    };
  }

  close() {
    if (this.stopped) return;
    this.stopped = true;
    this.socket.close();
    this.wake?.();
    this.disconnected?.();
  }

  async receive(op: string, requestId?: string, wait = 10000) {
    if (!this.queue.length && !this.stopped) {
      await new Promise<void>((resolve) => {
        const timer = setTimeout(() => this.close(), wait);
        this.wake = () => {
          clearTimeout(timer);
          resolve();
        };
      });
      this.wake = undefined;
    }
    if (this.invalid) throw new SfuError("BAD_REQUEST");
    const msg = this.queue.shift();
    if (msg === undefined) throw new SfuError("DISCONNECTED");
    if (
      this.socket.protocol !== "sfu.v1" ||
      msg.op !== op ||
      msg.requestId !== requestId ||
      msg.type !== (requestId ? "response" : "event")
    )
      throw new SfuError("BAD_REQUEST");
    if (msg.status === "error") throw new SfuError(msg.error.code, msg.error.retryAfterMs);
    return msg;
  }

  send(op: string, requestId: string, body: object) {
    if (this.stopped || this.socket.readyState !== WebSocket.OPEN)
      throw new SfuError("DISCONNECTED");
    this.socket.send(JSON.stringify({ type: "request", op, requestId, body }));
  }
}
