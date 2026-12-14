import { deepStrictEqual as assertEquals, ok as assert, rejects } from "node:assert";
import { askModel, ModelError, RateLimited, resetOverloads } from "./model.ts";

/** A streamed answer in OpenAI's server-sent event format, split into the given pieces. */
function streamed(pieces: string[], { failAfter }: { failAfter?: number } = {}) {
  const encoder = new TextEncoder();
  let sent = 0;
  const body = new ReadableStream<Uint8Array>({
    pull(controller) {
      if (failAfter !== undefined && sent === failAfter) {
        controller.error(new Error("connection reset"));
        return;
      }
      if (sent < pieces.length) {
        const event = { choices: [{ delta: { content: pieces[sent++] } }] };
        controller.enqueue(encoder.encode(`data: ${JSON.stringify(event)}\n\n`));
      } else {
        controller.enqueue(encoder.encode("data: [DONE]\n\n"));
        controller.close();
      }
    },
  });
  return new Response(body, { headers: { "Content-Type": "text/event-stream" } });
}

/** A fake provider that answers each call from a script, and records the models asked. */
function provider(script: Array<number | string | Error | Response>) {
  resetOverloads();
  const asked: string[] = [];
  const bodies: Record<string, unknown>[] = [];
  const fakeFetch = (async (_url: string, init: RequestInit) => {
    const body = JSON.parse(String(init.body));
    asked.push(body.model);
    bodies.push(body);
    const next = script.shift();
    if (next instanceof Error) throw next;
    if (next instanceof Response) return next;
    if (typeof next === "number") return new Response("busy", { status: next });
    return new Response(JSON.stringify({ choices: [{ message: { content: next ?? "" } }] }), { status: 200 });
  }) as typeof fetch;
  const settings = {
    baseUrl: "https://ai.test", key: "k", model: "main", fallbacks: ["lite"],
    fetch: fakeFetch, wait: async () => {}, log: () => {}, report: () => {},
  };
  return { asked, bodies, settings };
}

Deno.test("a failing model is retried once, then the fallback model answers", async () => {
  const { asked, settings } = provider([500, 500, '{"reply":"hi"}']);
  assertEquals(await askModel([], settings), '{"reply":"hi"}');
  assertEquals(asked, ["main", "main", "lite"]);
});

Deno.test("an overloaded model is skipped at once, and tried last for a while", async () => {
  const { asked, settings } = provider([503, '{"reply":"from lite"}', '{"reply":"lite again"}']);
  assertEquals(await askModel([], settings), '{"reply":"from lite"}');
  assertEquals(asked, ["main", "lite"], "no second try of the overloaded model");
  assertEquals(await askModel([], settings), '{"reply":"lite again"}');
  assertEquals(asked, ["main", "lite", "lite"], "the next question goes to the available model first");
});

Deno.test("a model over its quota goes straight to the fallback", async () => {
  const { asked, settings } = provider([429, '{"reply":"from lite"}']);
  assertEquals(await askModel([], settings), '{"reply":"from lite"}');
  assertEquals(asked, ["main", "lite"]);
});

Deno.test("when every model is over its quota, the app is told it is busy", async () => {
  const { settings } = provider([429, 429]);
  await rejects(askModel([], settings), RateLimited);
});

Deno.test("network failures and timeouts are retried", async () => {
  const { asked, settings } = provider([new TypeError("network down"), '{"reply":"ok"}']);
  assertEquals(await askModel([], settings), '{"reply":"ok"}');
  assertEquals(asked, ["main", "main"]);
});

Deno.test("providers without JSON mode get the request again without extras", async () => {
  const { bodies, settings } = provider([400, '{"reply":"plain"}']);
  assertEquals(await askModel([], settings), '{"reply":"plain"}');
  assert(bodies[0].response_format && bodies[0].reasoning_effort === "low");
  assert(!("response_format" in bodies[1]) && !("reasoning_effort" in bodies[1]));
});

Deno.test("the thinking level can be lowered for quick questions", async () => {
  const { bodies, settings } = provider(['{"reply":"quick"}']);
  await askModel([], { ...settings, reasoningEffort: "minimal" });
  assertEquals(bodies[0].reasoning_effort, "minimal");
});

Deno.test("an empty answer counts as a failure and moves on", async () => {
  resetOverloads();
  const { asked, settings } = provider(["", "", '{"reply":"lite"}']);
  assertEquals(await askModel([], settings), '{"reply":"lite"}');
  assertEquals(asked, ["main", "main", "lite"]);
});

Deno.test("if everything fails, the last error is reported", async () => {
  const { settings } = provider([500, 500, 500]);
  await rejects(askModel([], settings), (error) => error instanceof ModelError && error.status === 500);
});

Deno.test("streamed answers are passed on piece by piece", async () => {
  const { bodies, settings } = provider([streamed(['{"reply":"Hel', 'lo"', ',"proposals":[]}'])]);
  const pieces: string[] = [];
  const content = await askModel([], settings, { onPiece: (p) => pieces.push(p), onRestart: () => {} });
  assertEquals(content, '{"reply":"Hello","proposals":[]}');
  assertEquals(pieces, ['{"reply":"Hel', 'lo"', ',"proposals":[]}']);
  assertEquals(bodies[0].stream, true);
});

Deno.test("a stream that breaks partway starts over, and the app is told to clear it", async () => {
  const { asked, settings } = provider([
    streamed(['{"reply":"Half'], { failAfter: 1 }),
    streamed(['{"reply":"Whole answer"}']),
  ]);
  const events: string[] = [];
  const content = await askModel([], settings, {
    onPiece: (p) => events.push(`piece:${p}`),
    onRestart: () => events.push("restart"),
  });
  assertEquals(content, '{"reply":"Whole answer"}');
  assertEquals(events, ['piece:{"reply":"Half', "restart", 'piece:{"reply":"Whole answer"}']);
  assertEquals(asked, ["main", "main"]);
});
