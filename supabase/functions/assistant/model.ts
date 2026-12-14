// Talks to the AI provider (any OpenAI-compatible /chat/completions endpoint), with a retry
// and fallback models for when the free tier is busy. Network calls are injectable for tests.

/** The provider answered with an error. Status 0 means it could not be reached or timed out. */
export class ModelError extends Error {
  constructor(readonly status: number, message: string) {
    super(message);
  }
}

/** Every model was over the provider's free-plan limit. */
export class RateLimited extends Error {}

export interface ModelSettings {
  baseUrl: string;
  key: string;
  model: string;
  fallbacks: string[];
  /** How much the model thinks first. Gemini 3 accepts minimal, low, medium, or high. */
  reasoningEffort?: "minimal" | "low" | "medium" | "high";
  fetch?: typeof fetch;
  wait?: (ms: number) => Promise<void>;
  log?: (message: string) => void;
}

async function askOnce(settings: ModelSettings, model: string, messages: unknown[]): Promise<string> {
  const send = settings.fetch ?? fetch;
  const call = (extras: boolean) =>
    send(`${settings.baseUrl}/chat/completions`, {
      method: "POST",
      headers: { "Authorization": `Bearer ${settings.key}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        model,
        messages,
        temperature: 0.3,
        // Room for the answer after the model's own thinking.
        max_tokens: 2500,
        // JSON mode and light thinking keep answers quick and readable. Providers that do
        // not support them reject the request, so it is sent again without them.
        ...(extras ? { response_format: { type: "json_object" }, reasoning_effort: settings.reasoningEffort ?? "low" } : {}),
      }),
      signal: AbortSignal.timeout(25_000),
    });
  let response: Response;
  try {
    response = await call(true);
    if (response.status === 400 || response.status === 422) response = await call(false);
  } catch (error) {
    throw new ModelError(0, `Could not reach the model: ${error}`);
  }
  if (!response.ok) throw new ModelError(response.status, (await response.text()).slice(0, 500));
  const data = await response.json();
  const content = String(data?.choices?.[0]?.message?.content ?? "").trim();
  if (!content) throw new ModelError(502, `Empty answer (finish reason ${data?.choices?.[0]?.finish_reason})`);
  return content;
}

/** Asks the main model, retrying once if it is busy or unreachable, then each fallback model. */
export async function askModel(messages: unknown[], settings: ModelSettings): Promise<string> {
  const wait = settings.wait ?? ((ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms)));
  const log = settings.log ?? console.error;
  const models = [settings.model, ...settings.fallbacks.filter((model) => model !== settings.model)];
  let limited = false;
  let lastError: unknown = null;
  for (const [index, model] of models.entries()) {
    const attempts = index === 0 ? 2 : 1;
    for (let attempt = 1; attempt <= attempts; attempt++) {
      try {
        return await askOnce(settings, model, messages);
      } catch (error) {
        lastError = error;
        const status = error instanceof ModelError ? error.status : 0;
        log(`Model ${model}, attempt ${attempt}, status ${status}: ${error}`);
        if (status === 429) {
          limited = true;
          break;
        }
        // A request the provider rejects (such as an unknown model name) will not work on retry.
        if (status >= 400 && status < 500) break;
        if (attempt < attempts) await wait(1200);
      }
    }
  }
  if (limited) throw new RateLimited();
  throw lastError;
}
