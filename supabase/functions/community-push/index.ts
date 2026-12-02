import { createTokenProvider, sendDelivery, verifySecret } from "./transport.mjs";

type ServiceAccount = {
  project_id: string;
  client_email: string;
  private_key: string;
};

type Delivery = {
  id: string | number;
  claim: string;
  token: string;
  notification_id: string | number;
  kind: string;
};

const endpoint = Deno.env.get("SUPABASE_URL");
const roleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const schedulerSecret = Deno.env.get("COMMUNITY_PUSH_SCHEDULER_SECRET");

function firebaseAccount(): ServiceAccount | undefined {
  try {
    const account = JSON.parse(Deno.env.get("COMMUNITY_PUSH_FIREBASE_ACCOUNT") ?? "");
    if (
      typeof account.project_id === "string" &&
      typeof account.client_email === "string" &&
      typeof account.private_key === "string"
    ) return account;
  } catch {
    // An unconfigured worker must leave all pending deliveries untouched.
  }
  return undefined;
}

const account = firebaseAccount();
const accessToken = account ? createTokenProvider(account) : undefined;

async function rpc(name: string, args: Record<string, unknown>) {
  const response = await fetch(`${endpoint}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: {
      apikey: roleKey!,
      Authorization: `Bearer ${roleKey}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(args),
    signal: AbortSignal.timeout(5000),
  });
  if (!response.ok) {
    await response.body?.cancel();
    throw new Error("Delivery storage request failed");
  }
  const body = await response.text();
  return body ? JSON.parse(body) : null;
}

Deno.serve(async (request) => {
  if (request.method !== "POST") {
    return new Response(null, { status: 405, headers: { Allow: "POST" } });
  }
  const provided = request.headers.get("x-community-push-key");
  if (!(await verifySecret(provided, schedulerSecret))) {
    return new Response(null, { status: 401 });
  }
  if (!endpoint || !roleKey || !account || !accessToken) {
    return new Response(null, { status: 503 });
  }

  try {
    const access = await accessToken();
    const rows: unknown = await rpc("community_notification_push_batch", { batch_size: 24 });
    if (!Array.isArray(rows)) throw new Error("Invalid delivery response");
    const deliveries: Delivery[] = rows;
    let finalized = 0;
    for (let offset = 0; offset < deliveries.length; offset += 6) {
      const results = await Promise.allSettled(
        deliveries.slice(offset, offset + 6).map(async (delivery) => {
          const outcome = await sendDelivery(account.project_id, access, delivery);
          await rpc("community_notification_push_finish", {
            delivery_id: delivery.id,
            claim_id: delivery.claim,
            outcome,
          });
        }),
      );
      finalized += results.filter((result) => result.status === "fulfilled").length;
    }
    // Logs and responses never include recipients, tokens, or workout content.
    return Response.json({ claimed: deliveries.length, finalized });
  } catch {
    console.error("Community push worker could not process the queue");
    return new Response(null, { status: 503 });
  }
});
