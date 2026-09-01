// Structural classification for a PR's changed files: what kind of code
// each part is (function/class/variable/branch/loop), and which named
// definitions are referenced elsewhere in the same PR (a real call graph,
// scoped to this PR only -- not the whole repo). This is the eager,
// runs-on-load half of code understanding (see BACKEND.md's "Planned"
// section) -- it's what powers the code-kind filter and "may relate to"
// links, replacing the tree-sitter version removed 2026-08-31.
//
// Uses an LLM instead of a real parser deliberately: tree-sitter only
// ever covered 5 languages, and a real GitHub PR can be in anything. The
// trade-off is accepted ~90% accuracy for 100% language coverage -- see
// docs/changes/0021-remove-tree-sitter.md for the reasoning.
//
// Provider (Gemini or Groq) is selected by ../_shared/llm.ts, not decided
// here -- see that file for why both exist.
//
// The frontend sends full file content directly (it already has it, via
// resolveRawContent) rather than this function fetching from GitHub
// itself -- same pattern as explain-pr.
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

interface RequestFile {
  path: string;
  content: string;
}

// Prepends a line number to every line, 1-indexed -- feeding the model
// numbers that are already there is what makes its reported line numbers
// trustworthy, rather than asking it to count from scratch (the same
// reason Read-style tools and Cursor return correct line numbers).
function numberLines(content: string): string {
  return content
    .split("\n")
    .map((line, index) => `${index + 1}: ${line}`)
    .join("\n");
}

// Spends a shared character budget (see maxPromptChars in
// ../_shared/llm.ts) across every changed file combined, not per file --
// classify-pr batches the whole PR into one request, so a per-file-only
// cap doesn't prevent the total request from still overflowing a
// provider's real limit. Found live: a single real 83,550-character file
// alone blew through Groq's free-tier 8,000-tokens-per-minute cap for
// gpt-oss-20b in one request. Once the budget runs out, remaining files
// are skipped entirely (not silently truncated mid-file) so whichever
// files are included stay complete and useful rather than every file
// being partially cut off.
function buildPrompt(files: RequestFile[]): string {
  const budget = maxPromptChars();
  let used = 0;
  const parts: string[] = [];
  for (const file of files) {
    if (used >= budget) break;
    const remaining = budget - used;
    const trimmed = file.content.length > remaining
      ? `${file.content.slice(0, remaining)}\n… (truncated, file is longer)`
      : file.content;
    parts.push(`## ${file.path}\n\n${numberLines(trimmed)}`);
    used += trimmed.length;
  }
  return (
    "Here are the changed files from one pull request. Every line is prefixed with its line number -- " +
    "use those numbers directly in your output, do not recompute them.\n\n" +
    `${parts.join("\n\n---\n\n")}`
  );
}

const CLASSIFICATION_SCHEMA: JsonSchema = {
  type: "object",
  properties: {
    files: {
      type: "array",
      items: {
        type: "object",
        properties: {
          path: {
            type: "string",
            description:
              "must exactly match one of the file paths given in the prompt",
          },
          definitions: {
            type: "array",
            description:
              "every function, class, top-level or meaningfully-scoped variable, if/else branch, and loop in this file",
            items: {
              type: "object",
              properties: {
                name: {
                  type: ["string", "null"],
                  description:
                    "the identifier name, e.g. a function or variable name -- null for a branch or loop with no natural name",
                },
                kind: {
                  type: "string",
                  enum: ["function", "class", "variable", "branch", "loop"],
                },
                startLine: {
                  type: "integer",
                  description: "the first line of this construct, inclusive",
                },
                endLine: {
                  type: "integer",
                  description:
                    "the last line of this construct, inclusive -- must cover the whole body, not just the signature line",
                },
              },
            },
          },
          references: {
            type: "array",
            description:
              "every place a named definition (function or variable) from anywhere in this PR is used/called in this file",
            items: {
              type: "object",
              properties: {
                name: {
                  type: "string",
                  description: "the name being referenced",
                },
                line: {
                  type: "integer",
                  description: "the line this reference occurs on",
                },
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

  let files: RequestFile[];
  try {
    const body = await req.json();
    if (!Array.isArray(body.files) || body.files.length === 0) {
      throw new Error("missing files");
    }
    for (const file of body.files) {
      if (typeof file.path !== "string" || typeof file.content !== "string") {
        throw new Error("invalid file entry");
      }
    }
    files = body.files;
  } catch {
    return jsonResponse({
      error: "Expected { files: [{ path, content }] } in the request body.",
    }, 400);
  }

  try {
    const parsed = await generateStructuredJson({
      systemInstruction:
        "You are classifying the structure of source code from a pull request for a code review tool. " +
        "Be precise about line ranges -- a definition's endLine must be the actual last line of its full body, " +
        "not an estimate. Only report references that are real uses of a name (a call, or reading/writing a " +
        "variable), not the name appearing in a comment or string.",
      prompt: buildPrompt(files),
      schemaName: "pull_request_classification",
      schema: CLASSIFICATION_SCHEMA,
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
