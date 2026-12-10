// TaskFlow push notifications. The database queues who should hear about what; this function
// sends the queue through Firebase Cloud Messaging. Any signed-in app can ask it to run, which
// only sends what is already queued.
//
// Secret (set with tool\deploy_push.bat):
//   FCM_SERVICE_ACCOUNT  the Firebase service account key, as JSON or base64-encoded JSON.

import { createClient } from "npm:@supabase/supabase-js@2";
import { classify, type Delivery, fcmMessage, finished, type Outgoing, readServiceAccount, signedJwt } from "./logic.ts";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

let cachedToken: { value: string; expires: number } | null = null;

async function accessToken(account: NonNullable<ReturnType<typeof readServiceAccount>>): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  if (cachedToken && cachedToken.expires - 60 > now) return cachedToken.value;
  const response = await fetch(account.token_uri, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: await signedJwt(account, now),
    }),
    signal: AbortSignal.timeout(15_000),
  });
  if (!response.ok) throw new Error(`Google sign-in failed (${response.status}): ${await response.text()}`);
  const data = await response.json();
  cachedToken = { value: data.access_token, expires: now + Number(data.expires_in ?? 3600) };
  return cachedToken.value;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Use POST." }, 405);

  const authorization = req.headers.get("Authorization");
  if (!authorization) return json({ error: "Sign in first." }, 401);
  const url = Deno.env.get("SUPABASE_URL")!;
  const asCaller = createClient(url, Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY")!, {
    global: { headers: { Authorization: authorization } },
  });
  const { data: { user } } = await asCaller.auth.getUser();
  if (!user) return json({ error: "Sign in first." }, 401);

  const account = readServiceAccount(Deno.env.get("FCM_SERVICE_ACCOUNT"));
  if (!account) return json({ sent: 0, error: "Push notifications are not set up on the server." }, 503);

  const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false },
  });
  const claimed = await admin.rpc("tf_push_claim", { p_limit: 100 });
  if (claimed.error) return json({ error: "Could not read the notification queue." }, 500);
  const queue = (claimed.data ?? []) as Outgoing[];
  if (queue.length === 0) return json({ sent: 0 });

  let token: string;
  try {
    token = await accessToken(account);
  } catch (error) {
    console.error(error);
    return json({ error: "Could not reach Firebase." }, 502);
  }

  const endpoint = `https://fcm.googleapis.com/v1/projects/${account.project_id}/messages:send`;
  const done: number[] = [];
  const dead = new Set<string>();
  await Promise.all(queue.map(async (item) => {
    const results: Delivery[] = await Promise.all((item.tokens ?? []).map(async (phone) => {
      try {
        const response = await fetch(endpoint, {
          method: "POST",
          headers: { "Authorization": `Bearer ${token}`, "Content-Type": "application/json" },
          body: JSON.stringify(fcmMessage(phone, item)),
          signal: AbortSignal.timeout(15_000),
        });
        const result = classify(response.status, response.ok ? "" : await response.text());
        if (result === "dead") dead.add(phone);
        return result;
      } catch {
        return "retry" as const;
      }
    }));
    // Unfinished ones are claimed again in two minutes, up to three tries.
    if (finished(results)) done.push(item.id);
  }));

  const recorded = await admin.rpc("tf_push_done", { p_sent: done, p_dead_tokens: [...dead] });
  if (recorded.error) console.error(recorded.error);
  return json({ sent: done.length });
});
