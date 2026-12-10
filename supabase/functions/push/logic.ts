// Pure helpers for the push function, kept separate so they can be tested without a network.

export type ServiceAccount = {
  project_id: string;
  client_email: string;
  private_key: string;
  token_uri: string;
};

export type Outgoing = {
  id: number;
  title: string;
  body: string;
  data: Record<string, unknown>;
  tokens: string[];
};

/** Reads the Firebase service account from the secret, as JSON or base64-encoded JSON. */
export function readServiceAccount(raw: string | undefined | null): ServiceAccount | null {
  if (!raw) return null;
  let text = raw.trim();
  if (!text.startsWith("{")) {
    try {
      text = new TextDecoder().decode(Uint8Array.from(atob(text), (c) => c.charCodeAt(0)));
    } catch {
      return null;
    }
  }
  try {
    const data = JSON.parse(text);
    if (typeof data?.project_id !== "string" || typeof data?.client_email !== "string" ||
        typeof data?.private_key !== "string") return null;
    return {
      project_id: data.project_id,
      client_email: data.client_email,
      private_key: data.private_key,
      token_uri: typeof data.token_uri === "string" ? data.token_uri : "https://oauth2.googleapis.com/token",
    };
  } catch {
    return null;
  }
}

export function base64url(input: Uint8Array | string): string {
  const bytes = typeof input === "string" ? new TextEncoder().encode(input) : input;
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export function pemToDer(pem: string): Uint8Array<ArrayBuffer> {
  const body = pem.replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  return Uint8Array.from(atob(body), (c) => c.charCodeAt(0));
}

/** A signed JWT that Google exchanges for a short-lived Firebase Messaging access token. */
export async function signedJwt(account: ServiceAccount, nowSeconds: number): Promise<string> {
  const header = base64url(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const claims = base64url(JSON.stringify({
    iss: account.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: account.token_uri,
    iat: nowSeconds,
    exp: nowSeconds + 3600,
  }));
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToDer(account.private_key),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(`${header}.${claims}`));
  return `${header}.${claims}.${base64url(new Uint8Array(signature))}`;
}

/** The FCM v1 request body for one phone. Tapping it opens the task in the app. */
export function fcmMessage(token: string, item: Outgoing) {
  const data: Record<string, string> = {};
  for (const [key, value] of Object.entries(item.data ?? {})) {
    if (value !== null && value !== undefined) data[key] = String(value);
  }
  return {
    message: {
      token,
      notification: { title: item.title, body: item.body },
      data,
      android: {
        priority: "HIGH",
        // Newer notifications about the same task replace older ones.
        notification: data.task ? { tag: `task-${data.task}` } : {},
      },
    },
  };
}

export type Delivery = "sent" | "dead" | "retry";

/** How to treat Firebase's answer for one phone. */
export function classify(status: number, body: string): Delivery {
  if (status >= 200 && status < 300) return "sent";
  if (status === 404 || body.includes("UNREGISTERED")) return "dead";
  if (status === 400 && /registration token/i.test(body)) return "dead";
  if (status === 429 || status >= 500) return "retry";
  // Other errors (bad request, sender mismatch) will not succeed on retry.
  return status === 403 && body.includes("SENDER_ID_MISMATCH") ? "dead" : "sent";
}

/** A notification is finished once every phone either received it or is gone. */
export function finished(results: Delivery[]): boolean {
  return results.every((result) => result !== "retry");
}
