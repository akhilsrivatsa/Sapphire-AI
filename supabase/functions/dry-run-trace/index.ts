// Simulates one selected block of a diff running against sample input
// values, on demand -- the "Dry run" toolbar action. This is the
// simulated interpretation of the "live debugger" idea flagged (but
// deliberately left unscoped) in BACKEND.md: the model narrates what each
// meaningful line does and what every tracked variable's value becomes,
// given either reviewer-supplied sample inputs or ones it invents itself.
// It is explicitly NOT real code execution -- there's no sandboxed
// runtime for arbitrary PR code here, and that's a much larger,
// separate infrastructure project. The frontend labels every result as a
// simulation, not a verified trace.
//
// Returns the whole step sequence in one response, not one step per
// call -- the frontend's "Next"/"Prev" buttons walk the already-fetched
// array client-side. A block is small and bounded (already selected by
// the reviewer), so there's nothing to gain from re-calling the LLM on
// every click, only latency and wasted quota.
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

interface DryRunRequest {
  filePath: string;
  content: string;
  startLine: number;
  endLine: number;
  /// Freeform text from the reviewer, e.g. "amount = '12.50', count = 3"
  /// -- deliberately not pre-parsed into a structured map. Letting the
  /// model itself interpret whatever the reviewer typed (however
  /// phrased) is simpler and more forgiving than requiring one exact
  /// syntax client-side. Null/empty means "invent your own sample
  /// inputs".
  inputsText: string | null;
}

function buildPrompt(req: DryRunRequest): string {
  const numbered = windowedNumberedContent(
    req.content,
    req.startLine,
    req.endLine,
    maxPromptChars(),
  );

  const inputsInstruction = req.inputsText
    ? `The reviewer provided these sample input values (interpret however they're phrased): ${req.inputsText}`
    : "The reviewer didn't provide sample input values -- invent plausible, simple ones yourself.";

  return (
    `Here is the content of ${req.filePath}, every line prefixed with its real line number in the file (a long ` +
    `file may have some lines omitted -- omissions are noted, and the reviewer's selection below is always kept ` +
    `in full):\n\n${numbered}\n\n` +
    `The reviewer selected lines ${req.startLine}-${req.endLine} and wants a step-by-step simulation of that ` +
    `block running. ${inputsInstruction}\n\n` +
    "Walk through the block in execution order. For each line that meaningfully changes state (an assignment, " +
    "a mutation, a branch taken), report that line's number and the current value of every variable that's " +
    "relevant at that point. Only simulate the selected block itself -- treat any function it calls as a black " +
    "box unless its behavior is obvious from its name or from context in the file. Be honest about where the " +
    "real behavior is uncertain rather than guessing confidently."
  );
}

const DRY_RUN_SCHEMA: JsonSchema = {
  type: "object",
  properties: {
    inputs: {
      type: "array",
      description:
        "the sample input values actually used for this simulation, whether reviewer-provided or invented",
      items: {
        type: "object",
        properties: {
          name: { type: "string" },
          value: { type: "string", maxLength: 80 },
        },
      },
    },
    steps: {
      type: "array",
      description:
        "at most 12 steps, in execution order, one per line that meaningfully changes state",
      items: {
        type: "object",
        properties: {
          line: {
            type: "integer",
            description: "the real line number this step is about",
          },
          note: {
            type: "string",
            maxLength: 140,
            description: "short, concrete note on what happens at this line",
          },
          variables: {
            type: "array",
            description: "every variable relevant at this point, at most 6",
            items: {
              type: "object",
              properties: {
                name: { type: "string" },
                value: { type: "string", maxLength: 80 },
              },
            },
          },
        },
      },
    },
  },
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { headers: corsHeaders });
  }

  let request: DryRunRequest;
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
      inputsText: typeof body.inputsText === "string" && body.inputsText.trim()
        ? body.inputsText.trim()
        : null,
    };
  } catch {
    return jsonResponse(
      {
        error:
          "Expected { filePath, content, startLine, endLine, inputsText? } in the request body.",
      },
      400,
    );
  }

  try {
    const parsed = await generateStructuredJson({
      systemInstruction:
        "You are simulating, step by step, what one selected block of a pull request's code does for a human " +
        "reviewer -- this is an illustrative simulation, not real code execution, so be clear internally about " +
        "where behavior is genuinely uncertain rather than inventing confident detail. Be terse and concrete.",
      prompt: buildPrompt(request),
      schemaName: "dry_run_trace",
      schema: DRY_RUN_SCHEMA,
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
