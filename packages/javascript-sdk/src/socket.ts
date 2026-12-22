export class SfuError extends Error {
  readonly code: string;

  constructor(code: string) {
    super(code);
    this.code = code;
  }
}

export class Channel {
  private readonly socket: WebSocket;
  private readonly queue: string[] = [];
  private wake?: () => void;
  private stopped = false;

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
      this.queue.push(e.data);
      this.wake?.();
    };
    this.socket.onclose = this.socket.onerror = () => {
      this.stopped = true;
      this.wake?.();
    };
  }

  close() {
    this.stopped = true;
    this.socket.close();
    this.wake?.();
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
    const wire = this.queue.shift();
    if (wire === undefined) throw new SfuError("DISCONNECTED");
    const msg = JSON.parse(wire);
    if (
      this.socket.protocol !== "sfu.v1" ||
      msg.op !== op ||
      msg.requestId !== requestId ||
      msg.type !== (requestId ? "response" : "event")
    )
      throw new SfuError("BAD_REQUEST");
    if (msg.status === "error") throw new SfuError(msg.error.code);
    return msg;
  }

  send(op: string, requestId: string, body: object) {
    if (this.stopped || this.socket.readyState !== WebSocket.OPEN)
      throw new SfuError("DISCONNECTED");
    this.socket.send(JSON.stringify({ type: "request", op, requestId, body }));
  }
}
