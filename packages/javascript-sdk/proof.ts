function encode(data: Uint8Array) {
  return btoa(String.fromCharCode(...data))
    .replaceAll("+", "-")
    .replaceAll("/", "_")
    .replace(/=+$/, "");
}

function part(value: unknown) {
  return encode(new TextEncoder().encode(JSON.stringify(value)));
}

export async function identity() {
  const keys = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, false, [
    "sign",
    "verify",
  ]);
  const { kty, crv, x, y } = await crypto.subtle.exportKey("jwk", keys.publicKey);
  return {
    publicKey: { kty, crv, x, y },
    async sign(token: string, aud: string, nonce: string) {
      const payload = token.split(".")[1].replaceAll("-", "+").replaceAll("_", "/");
      const claims = JSON.parse(
        new TextDecoder().decode(Uint8Array.from(atob(payload), (c) => c.charCodeAt(0))),
      );
      if (claims.aud !== aud || typeof claims.jti !== "string") throw new Error("invalid grant");
      const input =
        part({ alg: "ES256", typ: "sfu-proof+jwt" }) + "." + part({ aud, nonce, jti: claims.jti });
      const signature = await crypto.subtle.sign(
        { name: "ECDSA", hash: "SHA-256" },
        keys.privateKey,
        new TextEncoder().encode(input),
      );
      return input + "." + encode(new Uint8Array(signature));
    },
  };
}
