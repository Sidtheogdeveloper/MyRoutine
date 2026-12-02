const oauthUrl = "https://oauth2.googleapis.com/token";
const messagingScope = "https://www.googleapis.com/auth/firebase.messaging";
const timeout = 8000;
const encoder = new TextEncoder();

const alerts = {
  routine_share: "You received a workout template.",
  follow_request: "You have a new follow request.",
  new_post: "Someone you follow made a new post.",
};

function base64url(bytes) {
  return btoa(String.fromCharCode(...bytes))
    .replaceAll("+", "-")
    .replaceAll("/", "_")
    .replace(/=+$/, "");
}

const encodeJson = (value) => base64url(encoder.encode(JSON.stringify(value)));

export async function verifySecret(provided, expected) {
  if (!expected || !provided) return false;
  const [left, right] = await Promise.all(
    [provided, expected].map((value) =>
      crypto.subtle.digest("SHA-256", encoder.encode(value))
    ),
  );
  const a = new Uint8Array(left);
  const b = new Uint8Array(right);
  let differences = 0;
  for (let i = 0; i < a.length; i++) differences |= a[i] ^ b[i];
  return differences === 0;
}

export function createTokenProvider(account, fetcher = fetch, clock = Date.now) {
  let cached;
  let pending;

  async function issue() {
    const now = Math.floor(clock() / 1000);
    const privateKey = Uint8Array.from(
      atob(account.private_key.replace(/-----[^-]+-----|\s+/g, "")),
      (character) => character.charCodeAt(0),
    );
    const key = await crypto.subtle.importKey(
      "pkcs8",
      privateKey,
      { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
      false,
      ["sign"],
    );
    const assertion = [
      encodeJson({ alg: "RS256", typ: "JWT" }),
      encodeJson({
        iss: account.client_email,
        scope: messagingScope,
        aud: oauthUrl,
        iat: now,
        exp: now + 3600,
      }),
    ].join(".");
    const signature = await crypto.subtle.sign(
      "RSASSA-PKCS1-v1_5",
      key,
      encoder.encode(assertion),
    );
    const response = await fetcher(oauthUrl, {
      method: "POST",
      body: new URLSearchParams({
        grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
        assertion: assertion + "." + base64url(new Uint8Array(signature)),
      }),
      signal: AbortSignal.timeout(timeout),
    });
    if (!response.ok) throw new Error("Google token request failed");
    const result = await response.json();
    if (
      typeof result.access_token !== "string" ||
      !Number.isFinite(result.expires_in) ||
      result.expires_in <= 0
    ) throw new Error("Google returned an invalid token response");
    return { access: result.access_token, expires: clock() + result.expires_in * 1000 };
  }

  return async function accessToken() {
    if (cached && clock() < cached.expires - 60_000) return cached.access;
    pending ??= issue().then((value) => cached = value).finally(() => pending = undefined);
    return (await pending).access;
  };
}

export function pushPayload(row) {
  const notificationId = String(row.notification_id);
  if (!Object.hasOwn(alerts, row.kind) || !/^\d+$/.test(notificationId)) {
    return null;
  }
  return {
    message: {
      token: row.token,
      notification: { title: "MyRoutine", body: alerts[row.kind] },
      data: { notification_id: notificationId, kind: row.kind },
      android: {
        ttl: "21600s",
        notification: { channel_id: "myroutine_community", tag: `community-${notificationId}` },
      },
      apns: {
        headers: { "apns-collapse-id": `community-${notificationId}` },
        payload: { aps: { sound: "default" } },
      },
    },
  };
}

export async function sendDelivery(project, access, row, fetcher = fetch) {
  const payload = pushPayload(row);
  if (!payload) return "failed";
  let response;
  try {
    response = await fetcher(
      `https://fcm.googleapis.com/v1/projects/${encodeURIComponent(project)}/messages:send`,
      {
        method: "POST",
        headers: {
          Authorization: `Bearer ${access}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify(payload),
        signal: AbortSignal.timeout(timeout),
      },
    );
  } catch {
    return "retry";
  }
  if (response.ok) {
    await response.body?.cancel().catch(() => {});
    return "sent";
  }
  const failure = await response.json().catch(() => ({}));
  const details = failure.error?.details;
  const code = Array.isArray(details)
    ? details.find((value) =>
      value?.["@type"] === "type.googleapis.com/google.firebase.fcm.v1.FcmError"
    )?.errorCode
    : undefined;
  if (code === "UNREGISTERED" || code === "SENDER_ID_MISMATCH") return "invalid";
  if (
    response.status >= 500 || [401, 403, 429].includes(response.status) ||
    code === "THIRD_PARTY_AUTH_ERROR"
  ) return "retry";
  return "failed";
}
