// Finds and explains real usages of one variable/identifier across a pull
// request's changed files, on demand -- the "show me how this variable is
// being used" action from the selection toolbar, replacing the old
// explain-block "track state changes" feature (which asked the model to
// invent hypothetical example scenarios rather than looking at real code).
//
// This function never searches anything itself. The frontend already found
// every real line the name appears on (a plain word-boundary text search
// across the PR's rendered diffs -- see `usage_search.dart`) and sends just
// those small snippets here. This function's only job is to explain, in
// order, how the value/state actually flows across them, grounded only in
// what it's shown.
//
// Keeping the input to just the matched lines (not whole files) is
// deliberate: sending whole-file content for every changed file is exactly
// what blew past Groq's per-request token budget in the earlier eager
// classify-pr design (see BACKEND.md). Pre-filtering client-side keeps this
// request small regardless of how large the PR's files are.
//
// Provider (Gemini or Groq) is selected by ../_shared/llm.ts, not decided
// here.
//
// Relies on Supabase's own "Verify JWT" setting (on by default for new
// functions) to reject anyone who isn't signed in to SapphireAI before
// this code even runs -- no need to re-check that here.

import {
  generateStructuredJson,
  type JsonSchema,
  LlmApiError,
  LlmAuthError,
  LlmNotConfigured,
  LlmParseError,
  LlmRateLimited,
} from "../_shared/llm.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

interface UsageLine {
  filePath: string;
  line: number;
  snippet: string;
}

interface UsageRequest {
  variableName: string;
  usages: UsageLine[];
}

// Matches the cap the frontend already applies (see `findUsages` in
// `usage_search.dart`) -- enforced again here so a malformed or
// hand-crafted request can't send an unbounded list.
const MAX_USAGES = 30;

function buildPrompt(req: UsageRequest): string {
  const listed = req.usages
    .map((u) => `${u.filePath}:${u.line}: ${u.snippet}`)
    .join("\n");

  return (
    `A reviewer selected the name \`${req.variableName}\` in a pull request and wants to understand how it's ` +
    "actually used. Here is every real line across the PR's changed files where that exact name appears, in the " +
    `order they appear in the diff:\n\n${listed}\n\n` +
    "For each line, write a short note on what happens to the value there (assigned, read, mutated, passed " +
    "along, etc). Then write a short overall summary of how the value/state actually flows across these usages " +
    "-- e.g. where it's created, what derives from it, where it ends up. Only describe what these specific lines " +
    "actually show; don't guess at behavior not visible here."
  );
}

const USAGE_SCHEMA: JsonSchema = {
  type: "object",
  properties: {
    usages: {
      type: "array",
      description:
        "one entry per input line, in the same order, each naming exactly which line it's about",
      items: {
        type: "object",
        properties: {
          filePath: { type: "string" },
          line: { type: "integer" },
          note: {
            type: "string",
            maxLength: 160,
            description:
              "short, concrete note on what happens to the value at this exact line",
          },
        },
      },
    },
    flowSummary: {
      type: "string",
      maxLength: 500,
      description:
        "short plain-English summary of how the value/state actually flows across all the listed usages",
    },
  },
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { headers: corsHeaders });
  }

  let request: UsageRequest;
  try {
    const body = await req.json();
    if (
      typeof body.variableName !== "string" || !body.variableName.trim() ||
      !Array.isArray(body.usages)
    ) {
      throw new Error("invalid request");
    }
    const usages: UsageLine[] = body.usages
      .slice(0, MAX_USAGES)
      .filter((u: unknown): u is UsageLine =>
        typeof (u as UsageLine)?.filePath === "string" &&
        typeof (u as UsageLine)?.line === "number" &&
        typeof (u as UsageLine)?.snippet === "string"
      );
    if (usages.length === 0) throw new Error("invalid request");
    request = { variableName: body.variableName.trim(), usages };
  } catch {
    return jsonResponse(
      {
        error:
          "Expected { variableName, usages: [{ filePath, line, snippet }] } in the request body.",
      },
      400,
    );
  }

  try {
    const parsed = await generateStructuredJson({
      systemInstruction:
        "You are helping a human reviewer understand how one variable is actually used across a pull request, " +
        "grounded only in the real lines they're shown -- never invent usages or behavior not present in the " +
        "given lines. Be terse and concrete.",
      prompt: buildPrompt(request),
      schemaName: "find_usage",
      schema: USAGE_SCHEMA,
    });
    return jsonResponse(parsed);
  } catch (e) {
    if (e instanceof LlmNotConfigured) {
      return jsonResponse({ error: "not_configured", message: e.message }, 501);
    }
    if (e instanceof LlmAuthError) {
      return jsonResponse(
        { error: "invalid_api_key", message: e.message },
        502,
      );
    }
    if (e instanceof LlmRateLimited) {
      return jsonResponse({ error: "rate_limited", message: e.message }, 429);
    }
    if (e instanceof LlmParseError) {
      return jsonResponse({ error: "parse_failed", message: e.message }, 502);
    }
    if (e instanceof LlmApiError) {
      return jsonResponse({ error: "llm_api_error", message: e.message }, 502);
    }
    return jsonResponse({ error: String(e) }, 500);
  }
});
