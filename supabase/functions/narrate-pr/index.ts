// Turns a PR into a guided narrative: a hook grounded in what the PR was
// really trying to do, then an ordered sequence of "features" -- each one
// a cluster of sections (hunks), possibly spanning multiple files or
// multiple disjoint hunks in the same file -- with a before/after/why.
// Triggered explicitly by a reviewer clicking "Walk me through this PR",
// never automatic.
//
// The atomic unit here is a *section* (one hunk), not a file -- deliberately
// different from split-pr, which groups whole files. One file often serves
// more than one concern in the same PR; grouping by file would wrongly
// lump those together. Sections are cheap, diff-text-only stats the
// frontend already has (see app/lib/diff.dart's summarizeDiff, applied per
// section instead of per file) -- same reasoning as split-pr for never
// sending full file/section *content*: prompt size stays a function of how
// many sections changed, not how large they are, which is what actually
// caused classify-pr's token-budget failures (see BACKEND.md's "Removed").
//
// Grounded, when available, in this PR's real captured AI agent context
// (Phase 11) -- the actual prompt someone gave the agent is a far better
// "what is this PR trying to do" signal than guessing from diff stats, so
// it's used for the hook, not just an optional hint the way split-pr uses
// it for its summary. Entirely optional either way: with no captured
// context at all (most PRs), everything still generates fully from diff
// stats alone, same as split-pr already does unconditionally.
//
// Cross-feature "references" (for the DAG) are deliberately NOT generated
// here yet, even though app/lib/narrate_pr_contract.dart already has the
// types and the deterministic confirmNarrateReferences() verifier ready
// for them. A real live test against Groq (openai/gpt-oss-20b) showed
// asking for hook + summary + multi-field features + a references list in
// one call reliably undercounts (7 real sections collapsed to 1 feature)
// and can even omit a required top-level key entirely -- the same class of
// "complex, many-item schema" ceiling BACKEND.md's "Removed" section
// already documented for classify-pr. references generation moves to when
// the DAG (Milestone C) actually needs it, scoped and tested on its own
// rather than bundled into this already-dense call.
//
// Provider (Gemini or Groq) is selected by ../_shared/llm.ts, not decided
// here. Relies on Supabase's own "Verify JWT" setting to reject anyone not
// signed in to SapphireAI before this code even runs.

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

interface SectionStat {
  sectionId: string;
  filePath: string;
  additions: number;
  deletions: number;
  /// Trailing context from this one hunk's own header (e.g. the "class Foo"
  /// part of "@@ -10,5 +10,7 @@ class Foo") -- singular, unlike split-pr's
  /// per-file hunkContexts list, since a section is already one hunk.
  hunkContext: string | null;
  /// Whether this section is small/trivial enough to compress to a single
  /// mention rather than a full beat -- the same isSimple signal already
  /// computed once per section by splitDiffIntoChunks (app/lib/models.dart),
  /// not recomputed here.
  isSimple: boolean;
  aiHint: string | null;
}

interface AgentContextEntry {
  filePath: string;
  prompt: string;
  reasoning: string;
}

interface NarrateRequest {
  sections: SectionStat[];
  agentContext: AgentContextEntry[];
}

// Sections can outnumber files (several hunks per file) -- a generous cap,
// same reasoning as split-pr's MAX_FILES: keeps a huge PR's prompt bounded
// without limiting an ordinary one.
const MAX_SECTIONS = 300;

function buildPrompt(request: NarrateRequest): string {
  const budget = maxPromptChars();
  const lines: string[] = [];
  let used = 0;
  for (const section of request.sections) {
    const context = section.hunkContext ? ` -- ${section.hunkContext}` : "";
    const hint = section.aiHint ? ` [agent: ${section.aiHint}]` : "";
    const simple = section.isSimple ? " [trivial]" : "";
    const line =
      `[${section.sectionId}] ${section.filePath} (+${section.additions}/-${section.deletions})${context}${hint}${simple}`;
    if (used + line.length > budget) break;
    lines.push(line);
    used += line.length + 1;
  }

  const contextSection = request.agentContext.length
    ? `What the person actually asked for, from this PR's real captured agent session (ground the hook and every "why" in this, don't guess when it's available):\n${
      request.agentContext
        .map((c) =>
          `- (${c.filePath}) prompt: "${c.prompt}" -- reasoning: ${c.reasoning}`
        )
        .join("\n")
    }\n\n`
    : "";

  return (
    `${contextSection}Here is every changed section (one hunk each) in a pull request, tagged with a stable id ` +
    "you must use exactly as given, its file, added/removed line counts, (where available) the surrounding " +
    "function/class context, and (where available) a hint from that section's own captured agent context. " +
    `A section marked [trivial] is small/mechanical -- still cover it, but it doesn't need its own feature.\n\n${
      lines.join("\n")
    }\n\n` +
    "First, write a short, concrete hook -- one or two sentences framing what this PR is actually trying to " +
    "achieve, phrased close to how the real ask above was worded when it's available, not a generic restatement " +
    "of the diff. Then a 2-4 sentence overallSummary of what actually got built.\n\n" +
    "Then group every section into features: a feature is one coherent concern, not a file. Multiple sections -- " +
    "even from different files, or multiple disjoint sections from the *same* file -- belong in one feature when " +
    "they serve the same concern. A file that serves two unrelated concerns in this PR should have its sections " +
    "split across two different features, not forced into one. Order features as the sequence you'd recommend " +
    "reading them in -- foundational pieces before what builds on them.\n\n" +
    'For each feature, write before (what this looked like/did before this PR, or "new" if it didn\'t exist), ' +
    "after (what it does now), and why (tied back to the overall goal) -- one short phrase each, concrete not " +
    "generic. This is a fast recap someone reads in a few minutes, not documentation -- every field short, no " +
    "filler, no restating the title. Assign a risk level: high only for genuine business-logic complexity or " +
    "non-obvious edge cases, medium for something worth a second look, low for everything straightforward -- " +
    "most features are low, don't inflate this.\n\n" +
    "Pick one section id to be the entryPointSectionId -- whichever section is the most natural starting point " +
    "for understanding the whole PR (often, but not always, the one triggering everything else).\n\n" +
    "Every input section id must be covered by exactly one feature's sectionIds."
  );
}

const NARRATE_SCHEMA: JsonSchema = {
  type: "object",
  properties: {
    hook: {
      type: "string",
      maxLength: 180,
      description:
        "ONE short sentence framing what this PR is trying to achieve, close to the real captured ask when available -- a recap hook, not a paragraph",
    },
    overallSummary: {
      type: "string",
      maxLength: 260,
      description: "1-2 short sentences: what actually got built -- terse",
    },
    entryPointSectionId: {
      type: "string",
      description:
        "the stable id of the section that's the natural starting point",
    },
    features: {
      type: "array",
      description:
        "every input section id must appear in exactly one feature's sectionIds, ordered as the recommended reading sequence. Keep every field genuinely short -- this is a fast recap, not documentation.",
      items: {
        type: "object",
        properties: {
          id: {
            type: "string",
            maxLength: 30,
            description: "a short, unique, stable slug for this feature",
          },
          title: { type: "string", maxLength: 50 },
          before: {
            type: "string",
            maxLength: 140,
            description: "one short phrase or sentence, not a paragraph",
          },
          after: {
            type: "string",
            maxLength: 140,
            description: "one short phrase or sentence, not a paragraph",
          },
          why: {
            type: "string",
            maxLength: 120,
            description: "one short phrase, not a paragraph",
          },
          sectionIds: {
            type: "array",
            description: "exact stable ids from the input list",
            items: { type: "string" },
          },
          risk: {
            type: ["string", "null"],
            enum: ["low", "medium", "high"],
          },
        },
      },
    },
  },
};

interface NarrateFeature {
  id?: unknown;
  sectionIds?: unknown;
  [key: string]: unknown;
}

interface NarrateResponse {
  features?: unknown;
  entryPointSectionId?: unknown;
  [key: string]: unknown;
}

/// Same fix split-pr already needed for the same known failure mode: the
/// model is only *asked* to cover every section, it doesn't reliably do
/// it. Anything left uncovered gets a deterministic fallback feature
/// (one per missed section, titled from its own hunk context) appended,
/// rather than silently vanishing from the story.
function fillMissingSections(
  parsed: unknown,
  sections: SectionStat[],
): unknown {
  if (typeof parsed !== "object" || parsed === null) return parsed;
  const response = parsed as NarrateResponse;
  const features = Array.isArray(response.features)
    ? response.features as NarrateFeature[]
    : [];

  const covered = new Set<string>();
  for (const feature of features) {
    if (!Array.isArray(feature.sectionIds)) continue;
    for (const id of feature.sectionIds) {
      if (typeof id === "string") covered.add(id);
    }
  }

  const missing = sections.filter((s) => !covered.has(s.sectionId));
  if (missing.length === 0) return parsed;

  const fallbackFeatures = missing.map((section, index) => ({
    id: `uncovered-${index}-${section.sectionId.slice(0, 8)}`,
    title: section.hunkContext
      ? `Also changed: ${section.hunkContext}`
      : `Also changed in ${section.filePath}`,
    before: "Not covered by the generated narrative.",
    after: "See the real diff for this section.",
    why: "",
    sectionIds: [section.sectionId],
    risk: null,
  }));

  return {
    ...response,
    features: [...features, ...fallbackFeatures],
  };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { headers: corsHeaders });
  }

  let request: NarrateRequest;
  try {
    const body = await req.json();
    if (!Array.isArray(body.sections) || body.sections.length === 0) {
      throw new Error("invalid request");
    }
    const sections: SectionStat[] = body.sections
      .slice(0, MAX_SECTIONS)
      .filter((s: unknown): s is SectionStat =>
        typeof (s as SectionStat)?.sectionId === "string" &&
        typeof (s as SectionStat)?.filePath === "string" &&
        typeof (s as SectionStat)?.additions === "number" &&
        typeof (s as SectionStat)?.deletions === "number"
      )
      .map((s: SectionStat) => ({
        sectionId: s.sectionId,
        filePath: s.filePath,
        additions: s.additions,
        deletions: s.deletions,
        hunkContext: typeof s.hunkContext === "string" && s.hunkContext.trim()
          ? s.hunkContext.trim().slice(0, 200)
          : null,
        isSimple: s.isSimple === true,
        aiHint: typeof s.aiHint === "string" && s.aiHint.trim()
          ? s.aiHint.trim().slice(0, 300)
          : null,
      }));
    if (sections.length === 0) throw new Error("invalid request");
    const agentContext: AgentContextEntry[] = Array.isArray(body.agentContext)
      ? body.agentContext
        .filter((c: unknown): c is AgentContextEntry =>
          typeof (c as AgentContextEntry)?.prompt === "string" &&
          typeof (c as AgentContextEntry)?.reasoning === "string" &&
          typeof (c as AgentContextEntry)?.filePath === "string"
        )
        .map((c: AgentContextEntry) => ({
          filePath: c.filePath,
          prompt: c.prompt.trim().slice(0, 400),
          reasoning: c.reasoning.trim().slice(0, 400),
        }))
        .filter((c: AgentContextEntry) => c.prompt.length > 0)
        .slice(0, 20)
      : [];
    request = { sections, agentContext };
  } catch {
    return jsonResponse(
      {
        error:
          "Expected { sections: [{ sectionId, filePath, additions, deletions, hunkContext?, isSimple?, aiHint? }], agentContext? } in the request body.",
      },
      400,
    );
  }

  try {
    const parsed = await generateStructuredJson({
      systemInstruction:
        "You are helping a human reviewer quickly understand a pull request as a guided story, grouped by " +
        "feature/concern rather than by file. When real captured agent context is provided, ground the hook " +
        "and every explanation in what it actually says was being built, rather than guessing from file names " +
        "and stats alone. Every field is short by design -- write like a fast recap, not documentation; a clipped " +
        "phrase beats a full sentence. Be terse and concrete. Cover every section given -- don't drop any.",
      prompt: buildPrompt(request),
      schemaName: "narrate_pr",
      schema: NARRATE_SCHEMA,
    });
    const filled = fillMissingSections(parsed, request.sections);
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
