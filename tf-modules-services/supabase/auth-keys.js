// Deterministic port of supabase/supabase docker/utils/add-new-auth-keys.sh:
// the EC key pair and random parts come from Terraform state (tls_private_key,
// random_password) and iat/exp are pinned like the legacy keys in main.tf, so
// re-running this external data source never rotates keys by itself.
//
// ES256 signing uses RFC 6979 deterministic nonces: OpenSSL's crypto.sign is
// randomized, which would make this data source drift on every plan (and restart
// Kong on every apply). The math below is checked against the RFC 6979 P-256
// SHA-256 known-answer vector and OpenSSL's verifier in the module self-check.
const crypto = require("crypto");

// ---- P-256 field / group arithmetic (affine, BigInt) ----
const P = 0xffffffff00000001000000000000000000000000ffffffffffffffffffffffffn;
const N = 0xffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551n;
const A = P - 3n;
const G = [
  0x6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296n,
  0x4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5n,
];
const mod = (x, m) => ((x % m) + m) % m;
const pow = (b, e, m) => { let r = 1n; b = mod(b, m); while (e > 0n) { if (e & 1n) r = (r * b) % m; b = (b * b) % m; e >>= 1n; } return r; };
const inv = (x, m) => pow(x, m - 2n, m); // m prime
const dbl = (p) => { if (!p) return null; const l = mod((3n * p[0] * p[0] + A) * inv(2n * p[1], P), P); const x = mod(l * l - 2n * p[0], P); return [x, mod(l * (p[0] - x) - p[1], P)]; };
const add = (p, q) => { if (!p) return q; if (!q) return p; if (p[0] === q[0]) return p[1] === q[1] ? dbl(p) : null; const l = mod((q[1] - p[1]) * inv(q[0] - p[0], P), P); const x = mod(l * l - p[0] - q[0], P); return [x, mod(l * (p[0] - x) - p[1], P)]; };
const mul = (k, p) => { let r = null; while (k > 0n) { if (k & 1n) r = add(r, p); p = dbl(p); k >>= 1n; } return r; };

const octets = (x, len) => Buffer.from(x.toString(16).padStart(len * 2, "0"), "hex");
const bits2int = (b) => BigInt("0x" + b.toString("hex"));
const hmac = (k, data) => crypto.createHmac("sha256", k).update(data).digest();

// RFC 6979 deterministic k for P-256 + SHA-256 (qlen = 256 = one HMAC block)
function nonce(d, h1) {
  const xb = octets(d, 32);
  const hb = octets(mod(bits2int(h1), N), 32); // bits2octets
  let v = Buffer.alloc(32, 1), k = Buffer.alloc(32, 0);
  k = hmac(k, Buffer.concat([v, Buffer.from([0]), xb, hb])); v = hmac(k, v);
  k = hmac(k, Buffer.concat([v, Buffer.from([1]), xb, hb])); v = hmac(k, v);
  for (;;) {
    v = hmac(k, v);
    const cand = bits2int(v);
    if (cand >= 1n && cand < N) return cand;
    k = hmac(k, Buffer.concat([v, Buffer.from([0])])); v = hmac(k, v);
  }
}

function signES256(d, signingInput) {
  const h1 = crypto.createHash("sha256").update(signingInput).digest();
  const z = bits2int(h1);
  for (;;) {
    const k = nonce(d, h1);
    const pt = mul(k, G);
    const r = mod(pt[0], N);
    if (r === 0n) continue;
    let s = mod(inv(k, N) * (z + r * d), N);
    if (s === 0n) continue;
    if (s > N / 2n) s = N - s; // low-S
    return Buffer.concat([octets(r, 32), octets(s, 32)]).toString("base64url");
  }
}

let input = "";
process.stdin.on("data", (x) => (input += x));
process.stdin.on("end", () => {
  const { jwt_secret, private_key_pem, publishable_random, secret_random } = JSON.parse(input);

  const jwk = crypto.createPrivateKey(private_key_pem).export({ format: "jwk" });
  const d = BigInt("0x" + Buffer.from(jwk.d, "base64url").toString("hex"));

  // RFC 7638 thumbprint as kid (upstream uses a random UUID; any stable id works)
  const kid = crypto.createHash("sha256")
    .update(JSON.stringify({ crv: jwk.crv, kty: jwk.kty, x: jwk.x, y: jwk.y }))
    .digest("base64url");

  // legacy HS256 secret stays in both sets so old tokens/keys keep verifying
  const octKey = { kty: "oct", k: Buffer.from(jwt_secret).toString("base64url"), alg: "HS256" };
  const ecPublic = { kty: "EC", kid, use: "sig", key_ops: ["verify"], alg: "ES256", ext: true, crv: jwk.crv, x: jwk.x, y: jwk.y };
  const ecPrivate = { ...ecPublic, key_ops: ["sign", "verify"], d: jwk.d };

  const iat = 1774134000;
  const exp = 1931900400;
  const jwt = (payload) => {
    const data =
      Buffer.from(JSON.stringify({ alg: "ES256", typ: "JWT", kid })).toString("base64url") +
      "." + Buffer.from(JSON.stringify(payload)).toString("base64url");
    return data + "." + signES256(d, data);
  };

  // Legacy HS256 keys must carry a REAL HMAC signature: storage's S3 protocol
  // verifies SERVICE_KEY as a JWT (verifyJWT), so a random suffix only works
  // as an opaque Kong keyauth string and fails every S3 request.
  const hs256jwt = (payload) => {
    const data =
      Buffer.from(JSON.stringify({ alg: "HS256", typ: "JWT" })).toString("base64url") +
      "." + Buffer.from(JSON.stringify(payload)).toString("base64url");
    return data + "." + crypto.createHmac("sha256", jwt_secret).update(data).digest("base64url");
  };

  // same checksum recipe as upstream (gateway matches keys as opaque strings)
  const PROJECT_REF = "supabase-self-hosted";
  const opaqueKey = (prefix, random) => {
    const intermediate = prefix + random;
    const checksum = crypto.createHash("sha256").update(PROJECT_REF + "|" + intermediate).digest("base64url").slice(0, 8);
    return intermediate + "_" + checksum;
  };

  process.stdout.write(JSON.stringify({
    publishableKey: opaqueKey("sb_publishable_", publishable_random),
    secretKey: opaqueKey("sb_secret_", secret_random),
    anonKeyAsymmetric: jwt({ role: "anon", iss: "supabase", iat, exp }),
    serviceRoleKeyAsymmetric: jwt({ role: "service_role", iss: "supabase", iat, exp }),
    anonKeyHs256: hs256jwt({ role: "anon", iss: "supabase", iat, exp }),
    serviceKeyHs256: hs256jwt({ role: "service_role", iss: "supabase", iat, exp }),
    jwtKeys: JSON.stringify([ecPrivate, octKey]),
    jwtJwks: JSON.stringify({ keys: [ecPublic, octKey] }),
  }));
});
