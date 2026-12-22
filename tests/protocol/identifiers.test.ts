import * as fc from "fast-check";
import { test } from "vitest";
import { validate } from "../../spec/protocol/registry.ts";

test("only UUIDv4 identifies a Join request", () => {
  fc.assert(
    fc.property(fc.uuid({ version: 4 }), fc.uuid({ version: 7 }), (v4, v7) => {
      validate("RequestId", v4);
      validate("RequestId", v7, false);
    }),
  );
});

test("wire counters are nonnegative safe integers", () => {
  for (const n of [-1, 0, Number.MAX_SAFE_INTEGER, Number.MAX_SAFE_INTEGER + 1, 0.5]) {
    validate("Counter", n, Number.isSafeInteger(n) && n >= 0);
  }
});
