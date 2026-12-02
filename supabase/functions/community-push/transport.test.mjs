import test from "node:test";
import assert from "node:assert/strict";
import {
  createTokenProvider,
  pushPayload,
  sendDelivery,
  verifySecret,
} from "./transport.mjs";

const delivery = {
  notification_id: "9007199254740999",
  kind: "routine_share",
  token: "test-device",
  workout_title: "Private workout title",
  actor_name: "Private sender name",
};

test("push data keeps the exact inbox ID and excludes private text", () => {
  const result = pushPayload(delivery);
  assert.deepEqual(result.message.data, {
    notification_id: "9007199254740999",
    kind: "routine_share",
  });
  assert.equal(result.message.notification.body, "You received a workout template.");
  assert.doesNotMatch(JSON.stringify(result), /Private/);
  assert.equal(pushPayload({ ...delivery, kind: "constructor" }), null);
  assert.equal(pushPayload({ ...delivery, notification_id: "ABC" }), null);
});

test("a worker needs the exact scheduling secret", async () => {
  assert.equal(await verifySecret("secret", "secret"), true);
  assert.equal(await verifySecret("secret!", "secret"), false);
  assert.equal(await verifySecret("secret", undefined), false);
  assert.equal(await verifySecret(null, "secret"), false);
});

test("Firebase retries transient errors and removes only confirmed invalid tokens", async () => {
  const send = (status, code) =>
    sendDelivery("myroutine-test", "access", delivery, async (url, options) => {
      assert.match(url, /\/projects\/myroutine-test\/messages:send$/);
      assert.equal(options.headers.Authorization, "Bearer access");
      return Response.json({
        error: {
          details: [{
            "@type": "type.googleapis.com/google.firebase.fcm.v1.FcmError",
            errorCode: code,
          }],
        },
      }, { status });
    });
  assert.equal(await send(200), "sent");
  assert.equal(await send(404, "UNREGISTERED"), "invalid");
  assert.equal(await send(403, "SENDER_ID_MISMATCH"), "invalid");
  assert.equal(await send(400, "INVALID_ARGUMENT"), "failed");
  assert.equal(await send(429, "QUOTA_EXCEEDED"), "retry");
  assert.equal(await send(401, "THIRD_PARTY_AUTH_ERROR"), "retry");
  assert.equal(await send(503, "UNAVAILABLE"), "retry");
});

test("Google access tokens use a signed assertion and are reused until expiry", async () => {
  const pair = await crypto.subtle.generateKey({
    name: "RSASSA-PKCS1-v1_5",
    modulusLength: 2048,
    publicExponent: new Uint8Array([1, 0, 1]),
    hash: "SHA-256",
  }, true, ["sign", "verify"]);
  const key = Buffer.from(await crypto.subtle.exportKey("pkcs8", pair.privateKey));
  const account = {
    client_email: "push@myroutine-test.iam.gserviceaccount.com",
    private_key: "-----BEGIN PRIVATE KEY-----\n" + key.toString("base64") + "\n-----END PRIVATE KEY-----",
  };
  let now = 1_800_000_000_000;
  let calls = 0;
  const access = createTokenProvider(account, async (url, request) => {
    assert.equal(url, "https://oauth2.googleapis.com/token");
    const [header, claims, sig] = request.body.get("assertion").split(".");
    const payload = JSON.parse(Buffer.from(claims, "base64url"));
    assert.equal(payload.iss, account.client_email);
    assert.equal(payload.scope, "https://www.googleapis.com/auth/firebase.messaging");
    assert.equal(payload.exp - payload.iat, 3600);
    assert.equal(await crypto.subtle.verify(
      "RSASSA-PKCS1-v1_5",
      pair.publicKey,
      Buffer.from(sig, "base64url"),
      new TextEncoder().encode(header + "." + claims),
    ), true);
    return Response.json({ access_token: `token-${++calls}`, expires_in: 3600 });
  }, () => now);
  assert.deepEqual(await Promise.all([access(), access()]), ["token-1", "token-1"]);
  assert.equal(await access(), "token-1");
  now += 3_550_000;
  assert.equal(await access(), "token-2");
});
