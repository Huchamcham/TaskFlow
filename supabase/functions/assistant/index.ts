// TaskFlow assistant. Runs on Supabase Edge Functions and holds the AI key, so the app never does.
//
// Secrets (set with `supabase secrets set`):
//   AI_API_KEY   required. A Google AI Studio key (Gemini free tier), or any OpenAI-compatible
//                provider's key.
//   AI_BASE_URL  optional. Defaults to Gemini's OpenAI-compatible endpoint. For Groq's free plan
//                use https://api.groq.com/openai/v1
//   AI_MODEL     optional. Defaults to gemini-3.6-flash; for Groq try openai/gpt-oss-120b.
//
// Everything the model sees is read with the person's own sign-in, so Row Level Security
// limits it to what they can already see. Suggestions are checked again before they are returned,
// and the app only applies them when the person taps to confirm.

import { createClient } from "npm:@supabase/supabase-js@2";
import { buildMessages, parseOutput, readRequest, type Snapshot, validateProposals } from "./logic.ts";

const BASE_URL = (Deno.env.get("AI_BASE_URL") ?? "https://generativelanguage.googleapis.com/v1beta/openai")
  .replace(/\/$/, "");
const MODEL = Deno.env.get("AI_MODEL") ?? "gemini-3.6-flash";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

async function askModel(messages: unknown[]): Promise<string> {
  const key = Deno.env.get("AI_API_KEY");
  if (!key) throw new Error("AI_API_KEY is not set");
  const call = (structured: boolean) =>
    fetch(`${BASE_URL}/chat/completions`, {
      method: "POST",
      headers: { "Authorization": `Bearer ${key}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        model: MODEL,
        messages,
        temperature: 0.3,
        max_tokens: 1000,
        ...(structured ? { response_format: { type: "json_object" } } : {}),
      }),
      signal: AbortSignal.timeout(45_000),
    });
  // Some providers do not support JSON mode; ask again without it.
  let response = await call(true);
  if (response.status === 400 || response.status === 422) response = await call(false);
  if (response.status === 429) throw new RateLimited();
  if (!response.ok) throw new Error(`Model request failed (${response.status}): ${await response.text()}`);
  const data = await response.json();
  return String(data?.choices?.[0]?.message?.content ?? "");
}

/** The AI provider's own free-plan limit, shared by everyone using this server. */
class RateLimited extends Error {}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Use POST." }, 405);

  const authorization = req.headers.get("Authorization");
  if (!authorization) return json({ error: "Sign in to use the assistant." }, 401);
  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY")!,
    { global: { headers: { Authorization: authorization } } },
  );
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) return json({ error: "Sign in to use the assistant." }, 401);

  const request = readRequest(await req.json().catch(() => null));
  if (!request) return json({ error: "That request is not valid." }, 400);

  const spent = await supabase.rpc("tf_assistant_spend");
  if (spent.error) {
    const limited = spent.error.code === "TF011";
    return json({ error: limited ? `${spent.error.message}.` : "Could not start the assistant." }, limited ? 429 : 500);
  }

  const snapshot = await supabase.rpc("tf_workspace");
  if (snapshot.error) return json({ error: "Could not read your workspace." }, 500);

  try {
    const content = await askModel(buildMessages(snapshot.data as Snapshot, user.id, request));
    const { reply, proposals } = parseOutput(content);
    return json({
      reply: reply || "I couldn't come up with an answer. Try asking another way.",
      proposals: validateProposals(proposals, snapshot.data as Snapshot, user.id),
      remaining: spent.data,
    });
  } catch (error) {
    if (error instanceof RateLimited) {
      return json({ error: "The assistant is busy. Wait a minute and try again." }, 503);
    }
    console.error(error);
    return json({ error: "The assistant is unavailable right now. Try again in a minute." }, 502);
  }
});
