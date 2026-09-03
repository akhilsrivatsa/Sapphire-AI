// Proposes splitting a PR's changed files into smaller, independently
// reviewable logical groups -- an internal SapphireAI concept only,
// never pushed back to GitHub as real pull requests. Triggered
// explicitly by a reviewer clicking "Split this PR", never automatic.
//
// Unlike explain-block/find-usage/dry-run-trace, this genuinely needs to
// see the PR's overall shape to propose a sensible grouping -- it can't
// be scoped down to one selection the way those are. That's closer to
// the eager, whole-PR classify-pr approach that kept failing in practice
// (see BACKEND.md's "Removed" section: token-budget overflows, a
// lockfile blowing the budget on its own, and finally a genuine
// model-capability ceiling on complex nested schemas). The fix here is
// to never send full file *content* at all -- only file paths plus
// cheap change-size stats and hunk-header context lines, computed
// client-side from diffs the frontend already has. That keeps the
// prompt's size a function of how many files changed, not how large
// those files are, which is what actually caused every prior overflow.
//
// Provider (Gemini or Groq) is selected by ../_shared/llm.ts, not
// decided here.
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

interface FileStat {
  path: string;
  additions: number;
  deletions: number;
  /// Trailing context from this file's hunk headers (e.g. the "class Foo"
  /// part of "@@ -10,5 +10,7 @@ class Foo") -- cheap structural signal
  /// about *where* in the file something changed, without needing the
  /// diff body itself.
  hunkContexts: string[];
}

interface SplitRequest {
  files: FileStat[];
}

// A PR with more files than this is truncated rather than sent in full --
// even at ~100 bytes/file this stays well inside any provider's budget,
// but an unbounded file count from a huge PR shouldn't be allowed to grow
// the prompt without limit either.
const MAX_FILES = 200;

function buildPrompt(files: FileStat[]): string {
  const budget = maxPromptChars();
  const lines: string[] = [];
  let used = 0;
  for (const file of files) {
    const context = file.hunkContexts.length
      ? ` -- ${file.hunkContexts.join(" | ")}`
      : "";
    const line =
      `${file.path} (+${file.additions}/-${file.deletions})${context}`;
    if (used + line.length > budget) break;
    lines.push(line);
    used += line.length + 1;
  }

  return (
    "Here is every changed file in a pull request, with its added/removed line counts and (where available) " +
    `the surrounding function/class context each of its changed hunks falls in:\n\n${
      lines.join("\n")
    }\n\n` +
    "First, write a short plain-English summary of what this whole pull request does, as if describing it to " +
    "someone who hasn't looked at it yet. Then propose splitting the files into a small number of smaller, " +
    'logically independent groups that could each be reviewed on their own -- e.g. "the new rate limiter", ' +
    '"tests for it", "an unrelated typo fix". Group by what the change is actually doing, not just by folder. ' +
    "A file that's only tangentially related to everything else can be its own small group rather than " +
    "force-fit elsewhere. Order the groups as the sequence you'd recommend reviewing them in -- foundational/" +
    "shared changes before the things that build on them. Every input file must appear in exactly one group."
  );
}

const SPLIT_SCHEMA: JsonSchema = {
  type: "object",
  properties: {
    overallSummary: {
      type: "string",
      maxLength: 500,
      description:
        "plain-English summary of what the whole pull request does, before it's broken into groups",
    },
    groups: {
      type: "array",
      description:
        "at most 8 groups, ordered as the recommended review sequence; every input file path must appear in exactly one group's filePaths",
      items: {
        type: "object",
        properties: {
          title: {
            type: "string",
            maxLength: 80,
            description: "a short, concrete name for this group",
          },
          summary: {
            type: "string",
            maxLength: 400,
            description:
              "plain-English summary of what this specific group of changes does",
          },
          filePaths: {
            type: "array",
            description: "exact file paths from the input list",
            items: { type: "string" },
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

  let files: FileStat[];
  try {
    const body = await req.json();
    if (!Array.isArray(body.files) || body.files.length === 0) {
      throw new Error("invalid request");
    }
    files = body.files
      .slice(0, MAX_FILES)
      .filter((f: unknown): f is FileStat =>
        typeof (f as FileStat)?.path === "string" &&
        typeof (f as FileStat)?.additions === "number" &&
        typeof (f as FileStat)?.deletions === "number"
      )
      .map((f: FileStat) => ({
        path: f.path,
        additions: f.additions,
        deletions: f.deletions,
        hunkContexts: Array.isArray(f.hunkContexts)
          ? f.hunkContexts.filter((c) => typeof c === "string").slice(0, 5)
          : [],
      }));
    if (files.length === 0) throw new Error("invalid request");
  } catch {
    return jsonResponse(
      {
        error:
          "Expected { files: [{ path, additions, deletions, hunkContexts? }] } in the request body.",
      },
      400,
    );
  }

  try {
    const parsed = await generateStructuredJson({
      systemInstruction:
        "You are helping a human reviewer split a pull request into smaller, independently reviewable logical " +
        "pieces -- purely for their own review process, not something pushed back to GitHub. Group by what the " +
        "code actually does, not just file location. Be terse and concrete.",
      prompt: buildPrompt(files),
      schemaName: "split_pr",
      schema: SPLIT_SCHEMA,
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
