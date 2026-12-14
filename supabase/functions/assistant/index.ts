// TaskFlow assistant. Runs on Supabase Edge Functions and holds the AI key, so the app never does.
//
// Secrets (set with `supabase secrets set`):
//   AI_API_KEY   required. A Google AI Studio key (Gemini free tier), or any OpenAI-compatible
//                provider's key.
//   AI_BASE_URL  optional. Defaults to Gemini's OpenAI-compatible endpoint. For Groq's free plan
//                use https://api.groq.com/openai/v1
//   AI_MODEL     optional. Defaults to gemini-3.5-flash-lite, which is quick and rarely
//                overloaded on the free tier; for Groq try openai/gpt-oss-120b.
//   AI_FALLBACK_MODELS  optional, comma-separated. Tried when the main model is busy or over
//                its free quota. Defaults to gemini-3.6-flash on Gemini.
//
// Everything the model sees is read with the person's own sign-in, so Row Level Security
// limits it to what they can already see. Suggestions are checked again before they are returned,
// and the app only applies them when the person taps to confirm.

import { createClient } from "npm:@supabase/supabase-js@2";
import { buildMessages, parseOutput, readRequest, ReplyExtractor, type Snapshot, validateProposals } from "./logic.ts";
import { askModel, RateLimited } from "./model.ts";

const BASE_URL = (Deno.env.get("AI_BASE_URL") ?? "https://generativelanguage.googleapis.com/v1beta/openai")
  .replace(/\/$/, "");
const MODEL = Deno.env.get("AI_MODEL") ?? "gemini-3.5-flash-lite";
// Tried when the main model is busy or over its free quota. Each Gemini model has its own
// free quota, so a lighter one is usually available when the main one is not.
const FALLBACK_MODELS = (Deno.env.get("AI_FALLBACK_MODELS") ??
  (BASE_URL.includes("generativelanguage") ? "gemini-3.6-flash" : ""))
  .split(",").map((model) => model.trim()).filter((model) => model && model !== MODEL);

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

const MODEL_SETTINGS = { baseUrl: BASE_URL, model: MODEL, fallbacks: FALLBACK_MODELS };

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Use POST." }, 405);

  const startedAt = Date.now();
  const authorization = req.headers.get("Authorization");
  if (!authorization) return json({ error: "Sign in to use the assistant." }, 401);
  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY")!,
    { global: { headers: { Authorization: authorization } } },
  );
  const request = readRequest(await req.json().catch(() => null));
  if (!request) return json({ error: "That request is not valid." }, 400);

  // These three do not depend on each other, so they run at the same time.
  const [auth, spent, snapshot] = await Promise.all([
    supabase.auth.getUser(),
    supabase.rpc("tf_assistant_spend"),
    supabase.rpc("tf_workspace"),
  ]);
  const user = auth.data.user;
  if (!user) return json({ error: "Sign in to use the assistant." }, 401);
  if (spent.error) {
    const limited = spent.error.code === "TF011";
    return json({ error: limited ? `${spent.error.message}.` : "Could not start the assistant." }, limited ? 429 : 500);
  }
  if (snapshot.error) return json({ error: "Could not read your workspace." }, 500);

  const key = Deno.env.get("AI_API_KEY");
  if (!key) {
    console.error("AI_API_KEY is not set");
    return json({ error: "The assistant is unavailable right now. Try again in a minute." }, 502);
  }
  const messages = buildMessages(snapshot.data as Snapshot, user.id, request);
  const contextSize = JSON.stringify(messages).length;
  console.log(`Ready to ask the model after ${Date.now() - startedAt} ms (${request.mode}, ` +
    `${request.stream ? "streaming" : "single reply"}, ${contextSize} characters of context)`);
  const settings = {
    ...MODEL_SETTINGS,
    key,
    // Quick questions need little thinking; summaries and subtask ideas get a bit more.
    reasoningEffort: request.mode === "chat" ? "minimal" as const : "low" as const,
  };
  const finish = (content: string) => {
    const { reply, proposals } = parseOutput(content);
    return {
      reply: reply || "I couldn't come up with an answer. Try asking another way.",
      proposals: validateProposals(proposals, snapshot.data as Snapshot, user.id),
      remaining: spent.data,
    };
  };
  const failure = (error: unknown) => {
    if (error instanceof RateLimited) return "The assistant is busy. Wait a minute and try again.";
    console.error(error);
    return "The assistant is unavailable right now. Try again in a minute.";
  };

  if (request.stream) {
    // Server-sent events: the reply text as it is written, then the checked result.
    //   {"type":"text","text":"<reply so far>"}  {"type":"restart"}
    //   {"type":"done","reply":…,"proposals":[…],"remaining":n}  {"type":"error","error":"…"}
    const encoder = new TextEncoder();
    const body = new ReadableStream<Uint8Array>({
      async start(controller) {
        const send = (event: unknown) => controller.enqueue(encoder.encode(`data: ${JSON.stringify(event)}\n\n`));
        let extractor = new ReplyExtractor();
        let shown = "";
        try {
          const content = await askModel(messages, settings, {
            onPiece: (piece) => {
              const added = extractor.feed(piece);
              if (!added) return;
              shown += added;
              send({ type: "text", text: shown });
            },
            onRestart: () => {
              extractor = new ReplyExtractor();
              shown = "";
              send({ type: "restart" });
            },
          });
          send({ type: "done", ...finish(content) });
          console.log(`Finished after ${Date.now() - startedAt} ms; ${shown.length} characters shown while writing`);
        } catch (error) {
          send({ type: "error", error: failure(error) });
        }
        controller.close();
      },
    });
    return new Response(body, {
      headers: { ...cors, "Content-Type": "text/event-stream", "Cache-Control": "no-cache" },
    });
  }

  try {
    return json(finish(await askModel(messages, settings)));
  } catch (error) {
    return json({ error: failure(error) }, error instanceof RateLimited ? 503 : 502);
  }
});
