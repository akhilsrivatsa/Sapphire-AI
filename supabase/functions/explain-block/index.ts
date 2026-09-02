// Explains one selected block of a diff, on demand -- the primary
// "understand this code" interaction (see BACKEND.md's Phase A). Never
// called automatically; only when a reviewer selects a section and asks.
// Unlike explain-pr (whole-PR, secondary/optional), this is scoped to
// exactly the lines the reviewer is looking at, and stays terse -- no AI
// fluff, no unsolicited narrative beyond what was asked for.
//
// "How is this variable actually used" is a separate on-demand action --
// see find-usage/index.ts -- rather than a mode of this function. It used
// to live here as a variableName-triggered "state trace", but that asked
// the model to invent hypothetical example scenarios rather than looking
// at real usages; find-usage is grounded in the PR's actual code instead.
//
// Every response also includes a risk assessment (level + a concrete
// reason) -- "flagging complicated/risky code paths" from BACKEND.md's
// Phase A, folded into this same on-demand call rather than a separate
// button/endpoint, since it's the same trigger (a reviewer asking about
// a selected block) and the same "no unsolicited output" rule.
//
// Provider (Gemini or Groq) is selected by ../_shared/llm.ts, not decided
// here -- see that file for why both exist.
//
// The frontend sends the file's full content directly (it already has it)
// rather than this function fetching from GitHub -- same pattern as
// explain-pr and classify-pr.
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
  maxPromptChars,
  windowedNumberedContent,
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

interface ExplainRequest {
  filePath: string;
  content: string;
  startLine: number;
  endLine: number;
}

function buildPrompt(req: ExplainRequest): string {
  const numbered = windowedNumberedContent(
    req.content,
    req.startLine,
    req.endLine,
    maxPromptChars(),
  );

  return (
    `Here is the content of ${req.filePath}, every line prefixed with its real line number in the file (a long ` +
    `file may have some lines omitted -- omissions are noted, and the reviewer's selection below is always kept ` +
    `in full):\n\n${numbered}\n\n` +
    `The reviewer selected lines ${req.startLine}-${req.endLine} and wants that specific block explained. ` +
    "Focus only on that block -- use the rest of the file only as context for understanding it (e.g. what a called " +
    "function does, what a type looks like). Don't describe the whole file."
  );
}

const EXPLAIN_SCHEMA: JsonSchema = {
  type: "object",
  properties: {
    explanation: {
      type: "string",
      maxLength: 700,
      description:
        "plain-English explanation of just the selected block -- what it does and why, especially any non-obvious " +
        "logic. Don't restate what's already obvious from reading the code. No filler, no restating the question.",
    },
    notableVariables: {
      type: "array",
      description:
        "names of variables in the selected block worth digging into further with a separate 'show usage' " +
        "action -- empty if none are especially interesting",
      items: { type: "string" },
    },
    risk: {
      type: "object",
      description:
        "how risky/complicated this specific block is for a reviewer to reason about",
      properties: {
        level: {
          type: "string",
          enum: ["low", "medium", "high"],
          description:
            "high: genuine business-logic complexity, non-obvious edge cases, or meaningful state mutation. " +
            "medium: some complexity worth a second look. low: straightforward, easy to verify by reading.",
        },
        reason: {
          type: "string",
          maxLength: 300,
          description:
            "a short, concrete justification -- for medium/high, name the actual non-obvious thing (a tricky " +
            "conditional, a mutation, a subtle interaction), not vague hand-waving. For low, briefly say why it's " +
            'straightforward rather than just restating "low".',
        },
      },
    },
  },
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { headers: corsHeaders });
  }

  let request: ExplainRequest;
  try {
    const body = await req.json();
    if (
      typeof body.filePath !== "string" ||
      typeof body.content !== "string" ||
      typeof body.startLine !== "number" ||
      typeof body.endLine !== "number"
    ) {
      throw new Error("invalid request");
    }
    request = {
      filePath: body.filePath,
      content: body.content,
      startLine: body.startLine,
      endLine: body.endLine,
    };
  } catch {
    return jsonResponse(
      {
        error:
          "Expected { filePath, content, startLine, endLine } in the request body.",
      },
      400,
    );
  }

  try {
    const parsed = await generateStructuredJson({
      systemInstruction:
        "You are helping a human reviewer quickly understand one specific piece of a pull request they selected. " +
        "Be terse and concrete -- this is read on demand by someone actively reviewing code, not a report. Never " +
        "restate what a well-named identifier already makes obvious. Most code is low risk -- reserve medium/high " +
        "for genuine complexity, not routine changes; don't inflate risk to seem thorough.",
      prompt: buildPrompt(request),
      schemaName: "explain_block",
      schema: EXPLAIN_SCHEMA,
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
