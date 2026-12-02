import { parseAnswer, prepareRequest } from "./protocol.mjs";

const nvidiaUrl = "https://integrate.api.nvidia.com/v1/chat/completions";
export const fastModel = "nvidia/nemotron-3.5-lightning-30b-a3b";
export const maxRequestBytes = 65536;

const needsPlanning = new Set(["routine", "createRoutine"]);
const tokenLimits = { intent: 450, history: 300, set: 260, weekly: 450, cardio: 500, routine: 650, createRoutine: 900 };
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const userBearer = /^Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/i;

function reply(status, payload, headers = {}) {
  return Response.json(payload, { status, headers: { "Cache-Control": "no-store", ...headers } });
}

async function readProviderAnswer(response) {
  if (!(response.headers.get("content-type") ?? "").includes("text/event-stream")) {
    return (await response.json())?.choices?.[0]?.message?.content;
  }
  if (!response.body) throw new Error("missing provider stream");
  const reader = response.body.pipeThrough(new TextDecoderStream()).getReader();
  let buffer = "";
  let content = "";
  let seen = 0;
  try {
    while (true) {
      const { value, done } = await reader.read();
      if (done) break;
      seen += value.length;
      if (seen > 262144) throw new Error("provider stream too large");
      buffer += value;
      const lines = buffer.split("\n");
      buffer = lines.pop();
      for (const line of lines) {
        if (!line.startsWith("data:")) continue;
        const event = line.slice(5).trim();
        if (event === "[DONE]") return content;
        if (!event) continue;
        const chunk = JSON.parse(event);
        if (chunk.error) throw new Error("provider stream failed");
        const text = chunk.choices?.[0]?.delta?.content;
        if (typeof text === "string") content += text;
        if (content.length > 12000) throw new Error("provider answer too large");
      }
    }
    return content;
  } finally {
    void reader.cancel().catch(() => {});
    reader.releaseLock();
  }
}

const isTimeout = (error) => error?.name === "TimeoutError" || error?.name === "AbortError";
const routineAnswerIssues = new Map([
  ["new routine item", "Use each supplied exercise ID at most once and choose an integer from 1 to 6 for sets."],
  ["new routine movement target", "Use one positive integer field called target: seconds for Timed and Cardio mode, 1–30 reps for every other mode."],
  ["new routine time", "Shorten the routine to fit the requested time, including rests."],
]);

async function readRequest(request) {
  if (!/^application\/json(?:\s*;|$)/i.test(request.headers.get("content-type") ?? "") ||
    Number(request.headers.get("content-length")) > maxRequestBytes || !request.body) throw new Error("request size or format");
  const reader = request.body.getReader();
  const decoder = new TextDecoder("utf-8", { fatal: true });
  let length = 0;
  let data = "";
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      length += value.byteLength;
      if (length > maxRequestBytes) throw new Error("request size");
      data += decoder.decode(value, { stream: true });
    }
    return JSON.parse(data + decoder.decode());
  } catch (error) {
    void reader.cancel().catch(() => {});
    throw error;
  } finally {
    reader.releaseLock();
  }
}

export function createHandler(config, fetcher = fetch) {
  const { supabaseUrl, supabaseAnonKey, serviceRoleKey, nvidiaApiKey } = config;
  const url = supabaseUrl?.replace(/\/$/, "");

  return async (request) => {
    if (request.method !== "POST") return reply(405, { code: "method_not_allowed" }, { Allow: "POST" });
    const bearer = request.headers.get("authorization");
    if (!bearer || bearer.length > 8192 || !userBearer.test(bearer)) {
      return reply(401, { code: "sign_in", message: "Sign in to use online coaching." });
    }
    if (!url || !supabaseAnonKey) return reply(503, { code: "unconfigured", message: "Online coaching is being set up." });

    let user;
    try {
      const response = await fetcher(`${url}/auth/v1/user`, {
        headers: { Authorization: bearer, apikey: supabaseAnonKey },
        signal: AbortSignal.timeout(5000),
        redirect: "error",
      });
      if ([400, 401, 403].includes(response.status)) {
        await response.body?.cancel();
        return reply(401, { code: "sign_in", message: "Sign in again to use online coaching." });
      }
      if (!response.ok) {
        await response.body?.cancel();
        throw new Error("auth response");
      }
      user = await response.json();
    } catch {
      return reply(503, { code: "auth_unavailable", message: "Account verification is temporarily unavailable." });
    }
    if (typeof user?.id !== "string" || !uuid.test(user.id) || user.is_anonymous === true ||
      typeof user.email_confirmed_at !== "string" || !Number.isFinite(Date.parse(user.email_confirmed_at))) {
      return reply(403, { code: "verify_email", message: "Verify your email to use online coaching." });
    }

    let prepared;
    try {
      prepared = prepareRequest(await readRequest(request));
    } catch {
      return reply(400, { code: "invalid_input", message: "This coaching request could not be read." });
    }
    if (!serviceRoleKey || !nvidiaApiKey?.trim()) {
      return reply(503, { code: "unconfigured", message: "Online coaching is being set up." });
    }

    try {
      const response = await fetcher(`${url}/rest/v1/rpc/workout_ai_take_quota`, {
        method: "POST",
        headers: { Authorization: `Bearer ${serviceRoleKey}`, apikey: serviceRoleKey, "Content-Type": "application/json" },
        body: JSON.stringify({ user_id: user.id }),
        signal: AbortSignal.timeout(5000),
        redirect: "error",
      });
      if (!response.ok) {
        await response.body?.cancel();
        throw new Error("quota response");
      }
      const allowed = await response.json();
      if (allowed === false) return reply(429, { code: "quota", message: "You’ve reached the online coaching limit. Try again later." });
      if (allowed !== true) throw new Error("quota response");
    } catch {
      return reply(503, { code: "quota_unavailable", message: "Online coaching is temporarily unavailable." });
    }

    const operation = prepared.operation;
    const attempts = needsPlanning.has(operation) ? [10000, 8000] : [6500, 6500];
    let failure = { status: 503, code: "provider_unavailable", message: "Nemotron couldn’t be reached. Try again shortly." };
    let messages = prepared.messages;
    for (const [attempt, timeout] of attempts.entries()) {
      const model = fastModel;
      const stream = attempt === 0;
      try {
        const provider = await fetcher(nvidiaUrl, {
          method: "POST",
          headers: { Authorization: `Bearer ${nvidiaApiKey.trim()}`, "Content-Type": "application/json", Accept: stream ? "text/event-stream" : "application/json" },
          body: JSON.stringify({
            model,
            messages,
            temperature: 0.2,
            max_tokens: tokenLimits[operation],
            stream,
            chat_template_kwargs: { enable_thinking: false },
          }),
          signal: AbortSignal.timeout(timeout),
          redirect: "error",
        });
        if (!provider.ok) {
          void provider.body?.cancel().catch(() => {});
          console.warn("workout-ai provider HTTP", { operation, model, status: provider.status });
          if (provider.status === 401) {
            return reply(503, { code: "provider_access", message: "Online coaching is temporarily unavailable." });
          }
          if (provider.status === 429) {
            return reply(429, { code: "provider_busy", message: "Nemotron is busy. Try again shortly." });
          }
          failure = { status: 503, code: "provider_unavailable", message: "Nemotron couldn’t complete the request. Try again shortly." };
          if (provider.status < 500 && provider.status !== 408) break;
          continue;
        }
        try {
          return reply(200, parseAnswer(await readProviderAnswer(provider), prepared));
        } catch (error) {
          if (isTimeout(error)) throw error;
          failure = { status: 502, code: "invalid_answer", message: "Nemotron’s answer was incomplete. Try again." };
          const hint = routineAnswerIssues.get(error?.message);
          const correction = hint ?? "Return exactly one complete JSON object with the required fields and types.";
          const [system, user] = prepared.messages;
          messages = [{ ...system, content: `${system.content} ${correction}` }, user];
          const reason = hint ? error.message : error instanceof SyntaxError ? "invalid_json" : "invalid_shape";
          console.warn("workout-ai invalid answer", { operation, model, reason });
        }
      } catch (error) {
        failure = isTimeout(error)
          ? { status: 504, code: "provider_timeout", message: "Nemotron took too long to respond." }
          : { status: 503, code: "provider_unavailable", message: "Nemotron couldn’t be reached. Try again shortly." };
        console.warn("workout-ai provider error", { operation, model, code: failure.code });
      }
    }
    const { status, ...details } = failure;
    return reply(status, details);
  };
}
