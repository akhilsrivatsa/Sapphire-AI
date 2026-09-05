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
// Optionally enriched with real captured AI agent context (Phase 11 --
// ai_contexts/ai_context_activities/ai_context_evidence, already loaded
// client-side for the review page's agent-context filter). When a PR was
// built with a coding agent, its captured prompt/outcome summaries are a
// much better signal for "what is this PR actually trying to do" and
// "which layer does this file belong to" than file stats alone -- still
// short, already-bounded strings, so including them doesn't reintroduce
// the token-budget problem full file content caused.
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
  /// A short excerpt of captured AI agent context for this file, if any
  /// (e.g. that section's outcome summary) -- optional, only present
  /// when this PR actually has agent context captured for it.
  aiHint: string | null;
}

interface SplitRequest {
  files: FileStat[];
  /// Distinct prompts/reasoning summaries captured across this PR's agent
  /// context, if any -- the closest real signal for "what was this PR as
  /// a whole actually trying to do", grounding the split in the PR's
  /// real intent instead of guessing purely from file names and stats.
  overallGoalHints: string[];
}

// A PR with more files than this is truncated rather than sent in full --
// even at ~100 bytes/file this stays well inside any provider's budget,
// but an unbounded file count from a huge PR shouldn't be allowed to grow
// the prompt without limit either.
const MAX_FILES = 200;

function buildPrompt(request: SplitRequest): string {
  const budget = maxPromptChars();
  const lines: string[] = [];
  let used = 0;
  for (const file of request.files) {
    const context = file.hunkContexts.length
      ? ` -- ${file.hunkContexts.join(" | ")}`
      : "";
    const hint = file.aiHint ? ` [agent: ${file.aiHint}]` : "";
    const line =
      `${file.path} (+${file.additions}/-${file.deletions})${context}${hint}`;
    if (used + line.length > budget) break;
    lines.push(line);
    used += line.length + 1;
  }

  const goalSection = request.overallGoalHints.length
    ? `What the PR's own captured AI agent context says it was trying to do:\n${
      request.overallGoalHints.map((g) => `- ${g}`).join("\n")
    }\n\n`
    : "";

  return (
    `${goalSection}Here is every changed file in a pull request, with its added/removed line counts, (where ` +
    "available) the surrounding function/class context each of its changed hunks falls in, and (where available) " +
    `a hint from that file's own captured agent context:\n\n${
      lines.join("\n")
    }\n\n` +
    "First, write a short plain-English summary of what this whole pull request does, as if describing it to " +
    "someone who hasn't looked at it yet -- ground this in the agent context above if it was provided, rather " +
    "than guessing purely from file names.\n\n" +
    "Then decide which of two shapes actually fits this PR, and propose groups in that shape:\n\n" +
    "1. If the PR bundles multiple, mostly-unrelated changes: split into separate, non-overlapping clusters, " +
    'each file in exactly one group -- e.g. "the new rate limiter", "tests for it", "an unrelated typo fix". A ' +
    "file only tangentially related to everything else can be its own small group rather than force-fit " +
    "elsewhere.\n\n" +
    "2. If the PR is really building one feature end-to-end: instead propose overlapping depth passes through " +
    "the same feature -- start with the shape of the change (types, interfaces, scaffolding), then successively " +
    "deeper layers (core logic, integration/wiring, callers), where a file relevant to more than one layer can " +
    "appear in more than one group's filePaths. Name each layer after what it actually is in this PR, not a " +
    "fixed template -- don't force a file into a layer it doesn't belong to just to fill one out.\n\n" +
    "Either way: order the groups as the sequence you'd recommend reviewing them in -- foundational/shared " +
    "changes before the things that build on them -- and make sure every input file appears in at least one " +
    "group."
  );
}

interface SplitPrGroup {
  filePaths?: unknown;
  [key: string]: unknown;
}

interface SplitPrResponse {
  groups?: unknown;
  [key: string]: unknown;
}

/// The model is only *asked* to place every input file in at least one
/// group -- found live, it doesn't reliably do that (a real test run
/// silently dropped more than half the input files from the response).
/// Rather than trust compliance, this deterministically checks afterward
/// and appends a fallback "Other changes" group for anything missed, so
/// a file is never just silently absent from the Split tab.
function fillMissingFiles(parsed: unknown, allPaths: string[]): unknown {
  if (typeof parsed !== "object" || parsed === null) return parsed;
  const response = parsed as SplitPrResponse;
  const groups = Array.isArray(response.groups)
    ? response.groups as SplitPrGroup[]
    : [];

  const covered = new Set<string>();
  for (const group of groups) {
    if (!Array.isArray(group.filePaths)) continue;
    for (const path of group.filePaths) {
      if (typeof path === "string") covered.add(path);
    }
  }

  const missing = allPaths.filter((path) => !covered.has(path));
  if (missing.length === 0) return parsed;

  return {
    ...response,
    groups: [
      ...groups,
      {
        title: "Other changes",
        summary:
          "Files not placed in another group by the model -- included here so nothing is silently left out.",
        filePaths: missing,
      },
    ],
  };
}

const SPLIT_SCHEMA: JsonSchema = {
  type: "object",
  properties: {
    overallSummary: {
      type: "string",
      maxLength: 500,
      description:
        "plain-English summary of what the whole pull request does, before it's broken into groups -- grounded in any provided agent context",
    },
    groups: {
      type: "array",
      description:
        "at most 8 groups, ordered as the recommended review sequence; every input file path must appear in at least one group's filePaths -- more than one when the split is depth-layered rather than clustered by concern",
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
              "plain-English summary of what this specific group of changes does, or what to focus on in this pass if this is a depth layer",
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

  let request: SplitRequest;
  try {
    const body = await req.json();
    if (!Array.isArray(body.files) || body.files.length === 0) {
      throw new Error("invalid request");
    }
    const files: FileStat[] = body.files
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
        aiHint: typeof f.aiHint === "string" && f.aiHint.trim()
          ? f.aiHint.trim().slice(0, 300)
          : null,
      }));
    if (files.length === 0) throw new Error("invalid request");
    const overallGoalHints: string[] = Array.isArray(body.overallGoalHints)
      ? body.overallGoalHints
        .filter((g: unknown) => typeof g === "string" && g.trim())
        .map((g: string) => g.trim().slice(0, 400))
        .slice(0, 8)
      : [];
    request = { files, overallGoalHints };
  } catch {
    return jsonResponse(
      {
        error:
          "Expected { files: [{ path, additions, deletions, hunkContexts?, aiHint? }], overallGoalHints? } in the request body.",
      },
      400,
    );
  }

  try {
    const parsed = await generateStructuredJson({
      systemInstruction:
        "You are helping a human reviewer split a pull request into smaller, independently reviewable pieces -- " +
        "purely for their own review process, not something pushed back to GitHub. When real captured agent " +
        "context is provided, ground your summary and grouping in what it actually says the PR was trying to " +
        "do, rather than guessing purely from file names. Be terse and concrete.",
      prompt: buildPrompt(request),
      schemaName: "split_pr",
      schema: SPLIT_SCHEMA,
    });
    const filled = fillMissingFiles(
      parsed,
      request.files.map((f) => f.path),
    );
    return jsonResponse(filled);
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
