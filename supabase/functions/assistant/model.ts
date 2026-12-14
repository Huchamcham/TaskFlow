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
  /** Reports how each successful answer went, for the function logs. */
  report?: (message: string) => void;
}

/** Called with the text written so far while the answer streams in. */
export interface StreamHandlers {
  /** New raw text from the model. */
  onPiece: (piece: string) => void;
  /** A failed attempt already showed text; the next attempt starts over. */
  onRestart: () => void;
}

async function askOnce(
  settings: ModelSettings, model: string, messages: unknown[], stream?: StreamHandlers,
): Promise<string> {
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
        ...(stream ? { stream: true } : {}),
        // JSON mode and light thinking keep answers quick and readable. Providers that do
        // not support them reject the request, so it is sent again without them.
        ...(extras ? { response_format: { type: "json_object" }, reasoning_effort: settings.reasoningEffort ?? "low" } : {}),
      }),
      signal: AbortSignal.timeout(stream ? 60_000 : 25_000),
    });
  let response: Response;
  try {
    response = await call(true);
    if (response.status === 400 || response.status === 422) {
      (settings.log ?? console.error)(
        `Model ${model} refused JSON mode or the thinking setting (${response.status}): ` +
          `${(await response.text()).slice(0, 300)}. Sending again without them.`,
      );
      response = await call(false);
    }
  } catch (error) {
    throw new ModelError(0, `Could not reach the model: ${error}`);
  }
  if (!response.ok) throw new ModelError(response.status, (await response.text()).slice(0, 500));
  if (stream && (response.headers.get("content-type") ?? "").includes("text/event-stream") && response.body) {
    return await readStream(response.body, stream);
  }
  const data = await response.json();
  const content = String(data?.choices?.[0]?.message?.content ?? "").trim();
  if (!content) throw new ModelError(502, `Empty answer (finish reason ${data?.choices?.[0]?.finish_reason})`);
  stream?.onPiece(content);
  return content;
}

/** Reads an OpenAI-style server-sent event stream, passing on each piece of text. */
async function readStream(body: ReadableStream<Uint8Array>, stream: StreamHandlers): Promise<string> {
  const decoder = new TextDecoder();
  let pending = "";
  let content = "";
  try {
    for await (const bytes of body) {
      pending += decoder.decode(bytes, { stream: true });
      let newline: number;
      while ((newline = pending.indexOf("\n")) >= 0) {
        const line = pending.slice(0, newline).trim();
        pending = pending.slice(newline + 1);
        if (!line.startsWith("data:")) continue;
        const payload = line.slice(5).trim();
        if (payload === "[DONE]") continue;
        let event: Record<string, unknown>;
        try {
          event = JSON.parse(payload);
        } catch {
          continue;
        }
        if (event.error) throw new ModelError(500, `Stream error: ${JSON.stringify(event.error).slice(0, 300)}`);
        // deno-lint-ignore no-explicit-any
        const piece = String((event as any)?.choices?.[0]?.delta?.content ?? "");
        if (piece) {
          content += piece;
          stream.onPiece(piece);
        }
      }
    }
  } catch (error) {
    if (error instanceof ModelError) throw error;
    throw new ModelError(0, `The answer stopped arriving: ${error}`);
  }
  if (!content.trim()) throw new ModelError(502, "Empty answer");
  return content;
}

/** Models that recently said they were overloaded, with when to trust them again. */
const overloadedUntil = new Map<string, number>();
const OVERLOAD_PAUSE_MS = 2 * 60_000;

/** Forgets recent overloads (for tests). */
export function resetOverloads() {
  overloadedUntil.clear();
}

/** Asks the main model, retrying once if it is busy or unreachable, then each fallback model. */
export async function askModel(
  messages: unknown[], settings: ModelSettings, stream?: StreamHandlers,
): Promise<string> {
  const wait = settings.wait ?? ((ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms)));
  const log = settings.log ?? console.error;
  const listed = [settings.model, ...settings.fallbacks.filter((model) => model !== settings.model)];
  // Models that were overloaded in the last two minutes go last, so busy ones don't cost time.
  const now = Date.now();
  const models = [
    ...listed.filter((model) => (overloadedUntil.get(model) ?? 0) <= now),
    ...listed.filter((model) => (overloadedUntil.get(model) ?? 0) > now),
  ];
  let limited = false;
  let lastError: unknown = null;
  let shown = false;
  const handlers: StreamHandlers | undefined = stream && {
    onPiece: (piece) => {
      shown = true;
      stream.onPiece(piece);
    },
    onRestart: stream.onRestart,
  };
  for (const [index, model] of models.entries()) {
    const attempts = index === 0 ? 2 : 1;
    for (let attempt = 1; attempt <= attempts; attempt++) {
      try {
        if (shown) {
          // The last attempt failed partway; clear what it showed before trying again.
          shown = false;
          stream?.onRestart();
        }
        const started = Date.now();
        let pieces = 0;
        let firstPiece = 0;
        const counted = handlers && {
          onPiece: (piece: string) => {
            if (pieces++ === 0) firstPiece = Date.now() - started;
            handlers.onPiece(piece);
          },
          onRestart: handlers.onRestart,
        };
        const content = await askOnce(settings, model, messages, counted);
        (settings.report ?? console.log)(
          `Model ${model} answered on attempt ${attempt} in ${Date.now() - started} ms` +
            (counted ? `, first text after ${firstPiece} ms, ${pieces} pieces` : ""),
        );
        return content;
      } catch (error) {
        lastError = error;
        const status = error instanceof ModelError ? error.status : 0;
        log(`Model ${model}, attempt ${attempt}, status ${status}: ${String(error).slice(0, 400)}`);
        if (status === 429) {
          limited = true;
          break;
        }
        // Overloaded: another model is the quickest way to an answer.
        if (status === 503) {
          overloadedUntil.set(model, Date.now() + OVERLOAD_PAUSE_MS);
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
