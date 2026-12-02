import assert from "node:assert/strict";
import test from "node:test";
import { createHandler, fastModel, maxRequestBytes } from "./handler.mjs";
import { parseAnswer, prepareRequest } from "./protocol.mjs";

const config = {
  supabaseUrl: "https://example.supabase.co",
  supabaseAnonKey: "test-anon",
  serviceRoleKey: "test-service-role",
  nvidiaApiKey: "test-nvidia-key",
};
const user = { id: "0ec71f80-ca85-47cc-9cdd-74eabd1a0001", email_confirmed_at: "2026-08-10T00:00:00Z" };
const bearer = "Bearer example.example.example";
const question = { operation: "intent", data: { text: "How was my last run?" } };
const exercise = { id: 11, mode: "Strength", name: "Dumbbell row", muscle: "Back" };
const raw = (answer) => ({ choices: [{ message: { content: JSON.stringify(answer), reasoning_content: "never returned" } }] });

function harness({ auth = user, quota = true, answer = { tool: "cardio", text: "Recap my last run", activity: "Running" }, providerStatus = 200, providerResponse } = {}, settings = config) {
  const calls = [];
  const handler = createHandler(settings, async (url, init) => {
    calls.push({ url, init });
    if (url.endsWith("/auth/v1/user")) return auth instanceof Response ? auth : Response.json(auth);
    if (url.endsWith("/rest/v1/rpc/workout_ai_take_quota")) return Response.json(quota);
    return (typeof providerResponse === 'function' ? providerResponse() : providerResponse) ??
      Response.json(raw(answer), { status: providerStatus });
  });
  function send(body = question, headers = { authorization: bearer, "content-type": "application/json" }) {
    return handler(new Request("https://example.supabase.co/functions/v1/workout-ai", {
      method: "POST", body: JSON.stringify(body), headers,
    }));
  }
  return { handler, calls, send };
}

test("requires a validated signed-in user before spending an NVIDIA request", async () => {
  const absent = harness();
  assert.equal((await absent.send(question, { "content-type": "application/json" })).status, 401);
  assert.equal(absent.calls.length, 0);

  const invalid = harness({ auth: Response.json({}, { status: 401 }) });
  assert.equal((await invalid.send()).status, 401);
  assert.equal(invalid.calls.length, 1);

  for (const auth of [{ ...user, email_confirmed_at: null }, { ...user, is_anonymous: true }]) {
    const unverified = harness({ auth });
    assert.equal((await unverified.send()).status, 403);
    assert.equal(unverified.calls.length, 1);
  }
});

test("checks verified identity, limits quota and uses the faster Nemotron for questions", async () => {
  const h = harness();
  const response = await h.send({ ...question, data: { ...question.data, email: "ignored", points: [{ lat: 1, lng: 1 }] } });
  assert.equal(response.status, 200);
  assert.equal(response.headers.get("cache-control"), "no-store");
  assert.deepEqual(await response.json(), { tool: "cardio", text: "Recap my last run", activity: "Running" });
  assert.equal(h.calls[0].init.headers.Authorization, bearer);
  assert.deepEqual(JSON.parse(h.calls[1].init.body), { user_id: user.id });
  assert.equal(h.calls[2].url, "https://integrate.api.nvidia.com/v1/chat/completions");
  const request = JSON.parse(h.calls[2].init.body);
  assert.equal(request.model, fastModel);
  assert.equal(request.stream, true);
  assert.equal(request.chat_template_kwargs.enable_thinking, false);
  assert.equal(h.calls[2].init.headers.Authorization, "Bearer test-nvidia-key");
  assert.deepEqual(JSON.parse(request.messages[1].content), { text: "How was my last run?" });
});

test("collects only final answer text across NVIDIA event chunks", async () => {
  const event = (delta) => `data: ${JSON.stringify({ choices: [{ delta }] })}\r\n\r\n`;
  const text = event({ reasoning_content: 'do not expose this' }) +
    event({ content: '{"tool":"answer",' }) +
    event({ content: '"text":"Rate of perceived exertion."}' }) + 'data: [DONE]\r\n\r\n';
  const bytes = new TextEncoder().encode(text);
  const stream = new ReadableStream({
    start(controller) {
      controller.enqueue(bytes.slice(0, 17));
      controller.enqueue(bytes.slice(17, 130));
      controller.enqueue(bytes.slice(130));
      controller.close();
    },
  });
  const h = harness({ providerResponse: new Response(stream, { headers: { 'Content-Type': 'text/event-stream' } }) });
  const response = await h.send();
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { tool: 'answer', text: 'Rate of perceived exertion.', activity: null });
});

test("retries a failed NVIDIA stream as JSON without consuming a second quota slot", async () => {
  let attempts = 0;
  const h = harness({ providerResponse: () => {
    attempts++;
    return attempts === 1 ? Response.json({}, { status: 503 }) : null;
  } });
  assert.equal((await h.send()).status, 200);
  assert.equal(attempts, 2);
  assert.deepEqual(h.calls.slice(2).map(call => JSON.parse(call.init.body).stream), [true, false]);
  assert.equal(h.calls.filter(call => call.url.includes('/rpc/')).length, 1);
});

test("falls back when the first model produces an unusable response", async () => {
  let attempts = 0;
  const h = harness({ providerResponse: () =>
    ++attempts === 1 ? Response.json(raw({ tool: "unknown" })) : null,
  });
  const response = await h.send();
  assert.equal(response.status, 200);
  assert.equal((await response.json()).tool, "cardio");
  assert.equal(attempts, 2);
});

test("configuration, capacity, quota and excessive inputs get safe errors", async () => {
  const setup = harness({}, { ...config, nvidiaApiKey: undefined });
  assert.equal((await (await setup.send()).json()).code, "unconfigured");
  assert.equal(setup.calls.length, 1);

  const limited = harness({ quota: false });
  assert.equal((await limited.send()).status, 429);
  assert.equal(limited.calls.length, 2);

  const large = harness();
  const response = await large.send({ ...question, padding: "𐀀".repeat(maxRequestBytes / 3) });
  assert.equal(response.status, 400);
  assert.equal(large.calls.length, 1);

  const busy = harness({ providerStatus: 429 });
  assert.equal((await (await busy.send()).json()).code, "provider_busy");

  const rejected = harness({ providerStatus: 401 });
  const denied = await rejected.send();
  assert.equal(denied.status, 503);
  assert.equal((await denied.json()).code, "provider_access");

  const malformed = harness({ answer: { tool: "delete" } });
  assert.equal((await malformed.send()).status, 502);
});

test("reduces weekly and cardio data to factual summaries", () => {
  const weekly = prepareRequest({ operation: "weekly", data: {
    current: { sessions: 3, days: 3, fiveKmPace: 341, notes: "private" },
    previous: { sessions: 2, fiveKmPace: null },
    missed: { name: "Leg day", fromDay: 2, toDay: 5, source: { entries: [exercise] } },
    computed: { finding: "Three sessions this week", move: { from: 2, to: 5 } },
  } });
  assert.deepEqual(JSON.parse(weekly.messages[1].content), {
    current: { sessions: 3, days: 3, fiveKmPace: 341 }, previous: { sessions: 2, fiveKmPace: null },
    missed: { name: "Leg day", fromDay: 2, toDay: 5 }, computed: { finding: "Three sessions this week" },
  });
  const cardio = prepareRequest({ operation: "cardio", data: {
    activity: "Running", meters: 3000, activeMillis: 1120000, autoPausedMillis: 15000, points: [{ lat: 1 }],
    splits: [{ km: 1, meters: 1000, millis: 360000, lat: 2 }],
    comparisons: [{ meters: 3200, activeMillis: 1170000, km: { notes: "private" } }],
  } });
  assert.deepEqual(JSON.parse(cardio.messages[1].content), {
    activity: "Running", meters: 3000, activeMillis: 1120000, autoPausedMillis: 15000,
    splits: [{ km: 1, meters: 1000, millis: 360000 }], comparisons: [{ meters: 3200, activeMillis: 1170000 }],
  });
});

test("history dates and selected IDs must be valid", () => {
  const input = prepareRequest({ operation: "history", data: {
    today: "2026-08-11", unit: "kg", text: "How much did I row?", choices: [exercise],
  } });
  const lookup = { exerciseId: exercise.id, start: "2026-08-01", end: "2026-08-11", metric: "maxWeight" };
  assert.deepEqual(parseAnswer(`\x60\x60\x60json\n${JSON.stringify(lookup)}\n\x60\x60\x60`, input), {
    ...lookup, minWeightKg: null, minReps: null, activity: null,
  });
  for (const bad of [
    { ...lookup, end: "2026-02-30" }, { ...lookup, exerciseId: 41 }, { ...lookup, start: "2026-08-12" },
    { ...lookup, metric: "weeklyTrainingDays" }, { ...lookup, metric: "averagePace" },
  ]) assert.throws(() => parseAnswer(JSON.stringify(bad), input));
});

test("routine previews use allowed equipment and source rows with valid set counts", () => {
  const timed = { ...exercise, id: 13, name: "Plank", mode: "Timed" };
  const input = prepareRequest({ operation: "routine", data: {
    current: [33, 13], equipment: "Dumbbell", minutes: 30, choices: [exercise, timed, { ...exercise, id: 5, equipment: "Cable" }],
    sources: [{ ...exercise, id: 33, index: 0, sets: 4 }, { ...timed, index: 1 }],
  } });
  const row = { exerciseId: 11, sourceIndex: 0, sets: 3, reps: 10 };
  assert.deepEqual(parseAnswer(JSON.stringify({ items: [row], explanation: "Fits your equipment." }), input),
    { items: [row], explanation: "Fits your equipment." });
  for (const rows of [[{ ...row, exerciseId: 5 }], [{ ...row, sourceIndex: 4 }], [row, row], [{ ...row, reps: 0 }]]) {
    assert.throws(() => parseAnswer(JSON.stringify({ items: rows }), input));
  }
});

const freshRoutine = {
  operation: "createRoutine",
  data: {
    text: "How can I develop visible abs? Make me a 15-minute core workout.",
    minutes: 15,
    equipment: ["Dumbbell", "Bodyweight"],
    daysPerWeek: 3,
    choices: [
      { ...exercise, equipment: "Dumbbell", name: "Dumbbell Dead Bug" },
      { ...exercise, id: 13, equipment: "Bodyweight", mode: "Timed", name: "Plank" },
      { ...exercise, id: 19, equipment: "Cable", name: "Cable Crunch" },
    ],
  },
};

const coreRoutine = {
  name: "Core Foundations",
  finding: "Core training builds strength. Visible abs also depend on body composition and genetics.",
  suggestion: "Rest between sets and choose a difficulty that preserves your form.",
  items: [{ exerciseId: 11, sets: 2, reps: 8 }, { exerciseId: 13, sets: 2, seconds: 30 }],
};

test("intent can route a combined goal and new workout to routine creation", async () => {
  const goal = freshRoutine.data.text;
  const h = harness({ answer: { tool: "createRoutine", text: goal } });
  const response = await h.send({ operation: "intent", data: { text: goal } });
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { tool: "createRoutine", text: goal, activity: null });
  assert.match(JSON.parse(h.calls[2].init.body).messages[0].content, /fitness goal or advice with a request for a new routine/);
});

test("creating a routine returns both coaching and a preview using permitted catalog IDs", async () => {
  const h = harness({ answer: coreRoutine });
  const response = await h.send(freshRoutine);
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), {
    ...coreRoutine,
    items: [{ ...coreRoutine.items[0], seconds: 0 }, { ...coreRoutine.items[1], reps: 0 }],
  });
  const payload = JSON.parse(JSON.parse(h.calls[2].init.body).messages[1].content);
  assert.deepEqual(payload.choices.map((row) => row.id), [11, 13]);
  assert.equal(payload.daysPerWeek, 3);
});

test("routine creation rejects impossible or mismatched movement targets", () => {
  const input = prepareRequest(freshRoutine);
  const [rep, timed] = coreRoutine.items;
  for (const items of [
    [], [rep, rep], [{ ...rep, exerciseId: 19 }], [{ ...rep, exerciseId: 4 }],
    [{ ...rep, sets: 7 }], [{ ...rep, reps: 0 }],
    [{ ...timed, seconds: 0 }], [{ ...timed, seconds: 160, sets: 6 }],
  ]) assert.throws(() => parseAnswer(JSON.stringify({ ...coreRoutine, items }), input));
  const mixedTargets = { ...coreRoutine, items: [{ ...rep, seconds: 30 }, { ...timed, reps: 10 }] };
  assert.deepEqual(parseAnswer(JSON.stringify(mixedTargets), input).items, [
    { ...rep, seconds: 0 }, { ...timed, reps: 0 },
  ]);
  const singleTargets = { ...coreRoutine, items: [
    { exerciseId: rep.exerciseId, sets: rep.sets, target: rep.reps },
    { exerciseId: timed.exerciseId, sets: timed.sets, target: timed.seconds },
  ] };
  assert.deepEqual(parseAnswer(JSON.stringify(singleTargets), input).items, [
    { ...rep, seconds: 0 }, { ...timed, reps: 0 },
  ]);
  assert.throws(() => prepareRequest({ ...freshRoutine, data: { ...freshRoutine.data, daysPerWeek: 8 } }));
  assert.deepEqual(parseAnswer(JSON.stringify({ clarify: "What equipment can you use?" }), input), {
    clarify: "What equipment can you use?",
  });
});

test("routine creation handles equipment aliases and combinations without assuming extra equipment", () => {
  const combined = { ...freshRoutine.data, equipment: ["Dumbbells", "Benches", "No equipment"], choices: [
    ...freshRoutine.data.choices,
    { ...exercise, id: 24, equipment: "Dumbbell;Bench" },
    { ...exercise, id: 26, equipment: "Dumbbell;Barbell" },
  ] };
  assert.deepEqual(prepareRequest({ operation: "createRoutine", data: combined }).data.choices.map(({ id }) => id), [11, 13, 24]);
});

test("set previews never accept unknown IDs or invalid set values", () => {
  const input = prepareRequest({ operation: "set", data: { text: "Dumbbell row 20 kg x 12", unit: "kg", choices: [exercise] } });
  const row = { exerciseId: 11, unit: "kg", reps: 12, load: 20 };
  assert.deepEqual(parseAnswer(JSON.stringify(row), input), { ...row, seconds: null, distanceKm: null, rpe: null, assistance: null });
  for (const bad of [{ ...row, exerciseId: -3 }, { ...row, load: null }, { ...row, rpe: 15 }]) {
    assert.throws(() => parseAnswer(JSON.stringify(bad), input));
  }
});
