import { deepStrictEqual as assertEquals, ok as assert } from "node:assert";
import { base64url, classify, fcmMessage, finished, pemToDer, readServiceAccount, signedJwt } from "./logic.ts";

async function testAccount() {
  const keys = await crypto.subtle.generateKey(
    { name: "RSASSA-PKCS1-v1_5", modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: "SHA-256" },
    true,
    ["sign", "verify"],
  );
  const der = new Uint8Array(await crypto.subtle.exportKey("pkcs8", keys.privateKey));
  let binary = "";
  for (const byte of der) binary += String.fromCharCode(byte);
  const pem = `-----BEGIN PRIVATE KEY-----\n${btoa(binary).match(/.{1,64}/g)!.join("\n")}\n-----END PRIVATE KEY-----\n`;
  return { keys, json: JSON.stringify({ project_id: "taskflow-test", client_email: "push@test.iam", private_key: pem }) };
}

Deno.test("the service account is read as JSON or base64", async () => {
  const { json } = await testAccount();
  const plain = readServiceAccount(json);
  assertEquals(plain?.project_id, "taskflow-test");
  assertEquals(plain?.token_uri, "https://oauth2.googleapis.com/token");
  assertEquals(readServiceAccount(btoa(json))?.client_email, "push@test.iam");
  assertEquals(readServiceAccount("not a key"), null);
  assertEquals(readServiceAccount('{"project_id":"x"}'), null);
  assertEquals(readServiceAccount(undefined), null);
});

Deno.test("the sign-in token is a valid RS256 JWT for Firebase Messaging", async () => {
  const { keys, json } = await testAccount();
  const account = readServiceAccount(json)!;
  const jwt = await signedJwt(account, 1_800_000_000);
  const [header, claims, signature] = jwt.split(".");
  const decode = (part: string) =>
    JSON.parse(atob(part.replace(/-/g, "+").replace(/_/g, "/").padEnd(Math.ceil(part.length / 4) * 4, "=")));
  assertEquals(decode(header), { alg: "RS256", typ: "JWT" });
  const body = decode(claims);
  assertEquals(body.iss, "push@test.iam");
  assertEquals(body.scope, "https://www.googleapis.com/auth/firebase.messaging");
  assertEquals(body.exp - body.iat, 3600);
  const padded = signature.replace(/-/g, "+").replace(/_/g, "/").padEnd(Math.ceil(signature.length / 4) * 4, "=");
  const raw = Uint8Array.from(atob(padded), (c) => c.charCodeAt(0));
  const valid = await crypto.subtle.verify("RSASSA-PKCS1-v1_5", keys.publicKey, raw,
    new TextEncoder().encode(`${header}.${claims}`));
  assert(valid, "signature verifies");
  assert(pemToDer(account.private_key).length > 1000);
  assertEquals(base64url("hi?"), "aGk_");
});

Deno.test("messages carry the task so tapping opens it", () => {
  const message = fcmMessage("phone-1", {
    id: 1, title: "Lead assigned you a task", body: "Write the post · Launch",
    data: { project: "p1", task: "t1", extra: null }, tokens: ["phone-1"],
  });
  assertEquals(message.message.token, "phone-1");
  assertEquals(message.message.data, { project: "p1", task: "t1" });
  assertEquals(message.message.notification.title, "Lead assigned you a task");
  assertEquals(message.message.android.notification, { tag: "task-t1" });
});

Deno.test("Firebase answers decide what is retried and which phones are dropped", () => {
  assertEquals(classify(200, ""), "sent");
  assertEquals(classify(404, '{"error":{"status":"NOT_FOUND","details":[{"errorCode":"UNREGISTERED"}]}}'), "dead");
  assertEquals(classify(400, "The registration token is not a valid FCM registration token"), "dead");
  assertEquals(classify(503, "unavailable"), "retry");
  assertEquals(classify(429, "quota"), "retry");
  assertEquals(classify(400, "Invalid JSON payload"), "sent");
  assert(finished(["sent", "dead"]));
  assert(!finished(["sent", "retry"]));
  assert(finished([]));
});
