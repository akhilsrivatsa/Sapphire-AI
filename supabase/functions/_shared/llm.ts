// Provider-neutral structured-JSON generation, used by every Edge
// Function that calls an LLM (classify-pr, explain-block). Picks the
// actual provider at runtime via the LLM_PROVIDER secret ("gemini" or
// "groq", defaults to "gemini") so the app isn't locked to one vendor --
// added 2026-08-31 after Gemini's free tier turned out to cap
// gemini-3.6-flash at 20 requests/day, far too low to develop against.
// Groq's free tier is dramatically more generous (hundreds to
// low-thousands of requests/day depending on model) and speaks an
// OpenAI-compatible structured-output API, so it's the practical
// alternative for testing -- Gemini stays the default for real usage.
//
// Callers author one schema, in this file's plain JsonSchema shape, and
// get back the already-parsed JSON response regardless of which provider
// actually served it. This is the one place either vendor's SDK/API
// shape is allowed to leak into -- classify-pr and explain-block should
// never import npm:@google/genai or call fetch("https://api.groq.com...")
// directly.

import { ApiError, GoogleGenAI, Type } from "npm:@google/genai";

export type JsonSchemaType =
  | "object"
  | "array"
  | "string"
  | "number"
  | "integer"
  | "boolean";

/// A deliberately small, provider-neutral schema shape -- just enough to
/// express everything classify-pr and explain-block actually need.
/// [type] as a two-element array (e.g. ['string', 'null']) means
/// "nullable"; every provider adapter below translates that however that
/// provider expects nullability expressed.
export interface JsonSchema {
  type: JsonSchemaType | [JsonSchemaType, "null"];
  description?: string;
  enum?: string[];
  maxLength?: number;
  properties?: Record<string, JsonSchema>;
  items?: JsonSchema;
}

export interface LlmRequest {
  systemInstruction: string;
  prompt: string;
  /// A short machine-readable name for the schema -- Groq's structured
  /// output API requires one; Gemini ignores it.
  schemaName: string;
  schema: JsonSchema;
}

/// No API key configured for whichever provider is selected.
export class LlmNotConfigured extends Error {}
/// The provider rejected the request as a rate/quota limit.
export class LlmRateLimited extends Error {}
/// The configured API key itself was rejected.
export class LlmAuthError extends Error {}
/// Any other non-2xx response from the provider.
export class LlmApiError extends Error {}
/// The provider's response wasn't valid JSON, or had no content at all.
export class LlmParseError extends Error {}

function currentProvider(): string {
  return (Deno.env.get("LLM_PROVIDER") ?? "gemini").trim().toLowerCase();
}

/// A safe cap on how many characters of source text to send in one
/// request, callers should apply themselves before building a prompt --
/// this file has no way to truncate a caller's prompt after the fact.
/// Provider-specific because the real constraint isn't the same shape
/// per provider: Gemini's free tier is stingy on *request count*
/// (20/day) but has a large context window, so a big single file is
/// fine; Groq's free tier is generous on request count but caps
/// `openai/gpt-oss-20b` at 8,000 *tokens per minute*.
///
/// The Groq number has been revised down twice after real overflows,
/// each time because chars-per-token turned out lower than the previous
/// calibration assumed: a Dart file gave ~3.24 chars/token (the original
/// 20,000-char budget was set from this); real JS/React source from a
/// different repo came in at ~2.46; JSON lockfile content (now excluded
/// entirely, see `isLockfile`) was ~2.1. 12,000 characters assumes a
/// worse ratio than any of those (~2.0) plus real headroom for the
/// system instruction, schema, and output tokens within the 8,000 TPM
/// window, rather than recalibrating to the exact boundary again. Gemini
/// keeps its original generous 100,000 -- its constraint is daily
/// request count, not a per-request token ceiling, so this number
/// doesn't need the same caution.
export function maxPromptChars(): number {
  return currentProvider() === "groq" ? 12000 : 100000;
}

/// Numbers every line of [content] by its real position in the file,
/// then -- only if the whole numbered file doesn't fit in [budget] --
/// keeps a window around [startLine]-[endLine] instead of cutting from
/// the top of the file. Numbering happens *before* windowing
/// specifically so a kept line's number always matches its real position
/// in the file; numbering a window on its own would restart from 1 and
/// silently lie about which lines the model is looking at.
///
/// Found live: truncating from the start of the file (the original
/// behavior) meant a selection deep in a large file could fall entirely
/// outside the kept portion -- explain-block couldn't see the very block
/// it was asked to explain. That was already a known risk with a
/// generous budget; it became the common case the moment Groq's much
/// smaller free-tier per-request budget was added.
export function windowedNumberedContent(
  content: string,
  startLine: number,
  endLine: number,
  budget: number,
): string {
  const numbered = content.split("\n").map((line, index) =>
    `${index + 1}: ${line}`
  );
  const total = numbered.length;
  const full = numbered.join("\n");
  if (full.length <= budget) return full;

  let lo = Math.max(0, Math.min(startLine - 1, total - 1));
  let hi = Math.max(0, Math.min(endLine - 1, total - 1));
  let length = numbered.slice(lo, hi + 1).join("\n").length;
  let expandUp = true;

  while (length < budget && (lo > 0 || hi < total - 1)) {
    if (expandUp ? lo > 0 : hi >= total - 1) {
      if (lo === 0) break;
      lo--;
      length += numbered[lo].length + 1;
    } else {
      hi++;
      length += numbered[hi].length + 1;
    }
    expandUp = !expandUp;
  }

  const windowed = numbered.slice(lo, hi + 1).join("\n");
  const prefix = lo > 0 ? `… (lines 1-${lo} omitted)\n` : "";
  const suffix = hi < total - 1 ? `\n… (lines ${hi + 2}-${total} omitted)` : "";
  return prefix + windowed + suffix;
}

export function generateStructuredJson(
  request: LlmRequest,
): Promise<unknown> {
  const provider = currentProvider();
  if (provider === "groq") return generateWithGroq(request);
  if (provider === "gemini") return generateWithGemini(request);
  throw new LlmNotConfigured(
    `Unknown LLM_PROVIDER "${provider}" -- expected "gemini" or "groq".`,
  );
}

// ---------------------------------------------------------------------
// Gemini
// ---------------------------------------------------------------------

const GEMINI_TYPE_MAP: Record<JsonSchemaType, unknown> = {
  object: Type.OBJECT,
  array: Type.ARRAY,
  string: Type.STRING,
  number: Type.NUMBER,
  integer: Type.INTEGER,
  boolean: Type.BOOLEAN,
};

/// Gemini's Schema type doesn't support a type union for nullability the
/// way standard JSON Schema does -- it uses a separate `nullable: true`
/// flag alongside a single `type`. This flattens our neutral shape into
/// that.
export function toGeminiSchema(schema: JsonSchema): Record<string, unknown> {
  const nullable = Array.isArray(schema.type);
  const baseType = Array.isArray(schema.type) ? schema.type[0] : schema.type;
  const converted: Record<string, unknown> = {
    type: GEMINI_TYPE_MAP[baseType],
  };
  if (nullable) converted.nullable = true;
  if (schema.description) converted.description = schema.description;
  if (schema.enum) converted.enum = schema.enum;
  if (schema.maxLength !== undefined) {
    converted.maxLength = String(schema.maxLength);
  }
  if (schema.properties) {
    converted.properties = Object.fromEntries(
      Object.entries(schema.properties).map((
        [key, value],
      ) => [key, toGeminiSchema(value)]),
    );
    converted.required = Object.keys(schema.properties);
  }
  if (schema.items) converted.items = toGeminiSchema(schema.items);
  return converted;
}

async function generateWithGemini(request: LlmRequest): Promise<unknown> {
  const apiKey = Deno.env.get("GEMINI_API_KEY");
  if (!apiKey) {
    throw new LlmNotConfigured(
      "No Gemini API key is set up for this SapphireAI instance yet.",
    );
  }

  try {
    const ai = new GoogleGenAI({ apiKey });
    const response = await ai.models.generateContent({
      model: Deno.env.get("GEMINI_MODEL") ?? "gemini-3.6-flash",
      contents: request.prompt,
      config: {
        systemInstruction: request.systemInstruction,
        responseMimeType: "application/json",
        responseSchema: toGeminiSchema(request.schema),
      },
    });

    const text = response.text;
    if (!text) throw new LlmParseError("Gemini's response had no content.");
    try {
      return JSON.parse(text);
    } catch {
      throw new LlmParseError("Gemini's response could not be parsed as JSON.");
    }
  } catch (e) {
    if (e instanceof LlmParseError) throw e;
    if (e instanceof ApiError) {
      if (e.status === 401 || e.status === 403) {
        throw new LlmAuthError("The configured Gemini API key was rejected.");
      }
      if (e.status === 429) {
        throw new LlmRateLimited(
          "Rate limited by Gemini -- try again shortly.",
        );
      }
      throw new LlmApiError(e.message);
    }
    throw new LlmApiError(String(e));
  }
}

// ---------------------------------------------------------------------
// Groq (OpenAI-compatible)
// ---------------------------------------------------------------------

/// Groq's structured-output "strict" mode (like OpenAI's) requires every
/// property to be listed in `required` and every object to set
/// `additionalProperties: false` -- optionality is expressed through
/// nullable types instead of omission. This enforces that automatically
/// rather than needing every schema hand-authored to satisfy it.
export function toGroqJsonSchema(schema: JsonSchema): Record<string, unknown> {
  const converted: Record<string, unknown> = { type: schema.type };
  if (schema.description) converted.description = schema.description;
  if (schema.enum) converted.enum = schema.enum;
  if (schema.maxLength !== undefined) converted.maxLength = schema.maxLength;
  if (schema.properties) {
    converted.properties = Object.fromEntries(
      Object.entries(schema.properties).map((
        [key, value],
      ) => [key, toGroqJsonSchema(value)]),
    );
    converted.required = Object.keys(schema.properties);
    converted.additionalProperties = false;
  }
  if (schema.items) converted.items = toGroqJsonSchema(schema.items);
  return converted;
}

async function generateWithGroq(request: LlmRequest): Promise<unknown> {
  const apiKey = Deno.env.get("GROQ_API_KEY");
  if (!apiKey) {
    throw new LlmNotConfigured(
      "No Groq API key is set up for this SapphireAI instance yet.",
    );
  }

  const model = Deno.env.get("GROQ_MODEL") ?? "openai/gpt-oss-20b";
  let res: Response;
  try {
    res = await fetch("https://api.groq.com/openai/v1/chat/completions", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${apiKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        model,
        messages: [
          { role: "system", content: request.systemInstruction },
          { role: "user", content: request.prompt },
        ],
        response_format: {
          type: "json_schema",
          json_schema: {
            name: request.schemaName,
            strict: true,
            schema: toGroqJsonSchema(request.schema),
          },
        },
      }),
    });
  } catch (e) {
    throw new LlmApiError(String(e));
  }

  if (res.status === 401 || res.status === 403) {
    throw new LlmAuthError("The configured Groq API key was rejected.");
  }
  if (res.status === 429) {
    throw new LlmRateLimited("Rate limited by Groq -- try again shortly.");
  }
  if (!res.ok) {
    throw new LlmApiError(await res.text());
  }

  const data = await res.json();
  const content = data?.choices?.[0]?.message?.content;
  if (typeof content !== "string") {
    throw new LlmParseError("Groq's response had no content.");
  }
  try {
    return JSON.parse(content);
  } catch {
    throw new LlmParseError("Groq's response could not be parsed as JSON.");
  }
}
