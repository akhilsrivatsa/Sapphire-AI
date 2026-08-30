// Sends a PR's diffs + real file content to Claude and returns a
// structured explanation: an overall plain-English summary, plus
// per-file insights (what non-obvious logic does, and which other
// changed files it connects to -- real callers, related variables,
// complex business logic explained in plain English).
//
// Explicitly opt-in from the frontend (a person clicks something like
// "Explain this PR") -- this sends real code to a third-party LLM
// (Anthropic), which is why it's never automatic or triggered just by
// opening a PR. Uses the repo owner's own Anthropic API key
// (ANTHROPIC_API_KEY secret), not a shared SapphireAI key -- the cost of
// running this is the owner's to control, same reasoning as why
// tree-sitter (not an LLM) was chosen for the always-on classification
// work -- see DESIGN.md phase 9's decision record.
//
// The frontend sends the file data directly (it already has it, having
// fetched the PR through whichever path -- public or the GitHub App --
// already resolved public/private access) rather than this function
// re-fetching from GitHub itself, so this has no GitHub-specific code
// at all.
//
// Relies on Supabase's own "Verify JWT" setting (on by default for new
// functions) to reject anyone who isn't signed in to SapphireAI before
// this code even runs — no need to re-check that here.

import Anthropic from 'npm:@anthropic-ai/sdk';
import { zodOutputFormat } from 'npm:@anthropic-ai/sdk/helpers/zod';
import { z } from 'npm:zod';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

const FlowStepSchema = z.object({
  order: z.number().int().describe('reading order within this flow, starting at 1'),
  filePath: z.string().describe('the changed file this step is about'),
  title: z.string().describe('a short label -- the function, variable, or concept this step is about'),
  explanation: z
    .string()
    .describe(
      'plain-English explanation of what this code does and why -- especially useful for non-obvious logic ' +
        'like complex conditionals or business rules, not just restating what a name already says',
    ),
  relatedFilePaths: z
    .array(z.string())
    .describe(
      'other files changed in this same PR that this connects to (e.g. a function defined here and called ' +
        'there, or a variable shared across both), empty if none',
    ),
});

const PrAnalysisSchema = z.object({
  summary: z
    .string()
    .describe('2-4 sentence plain-English overview of what this PR actually does and why, for someone about to review it'),
  flows: z
    .array(
      z.object({
        entryPoint: z
          .object({
            filePath: z.string(),
            title: z.string().describe('the specific function, class, or concept to start with'),
            reason: z.string().describe('why this is the right place to start reading, not somewhere else'),
          })
          .describe('the best place to start reading this particular flow'),
        steps: z
          .array(FlowStepSchema)
          .describe('the recommended reading order after this flow’s entry point, tracing how control and data actually move'),
      }),
    )
    .describe(
      'One or more independent reading paths through this PR. Most PRs have exactly one coherent flow -- use one. ' +
        'But when a PR genuinely bundles unrelated changes (e.g. an unrelated typo fix alongside a real feature, or ' +
        'two unconnected features in one PR), report them as separate flows, each with its own entry point, rather ' +
        "than forcing a single narrative that pretends unrelated files connect when they don't. A file only " +
        'belongs in one flow.',
    ),
  dataFlowTrace: z
    .string()
    .nullable()
    .describe(
      'only when sample input was provided in the request: a step-by-step, plain-English trace of what happens to ' +
        'that specific input as it moves through the changed code -- which function receives it first, how it gets ' +
        'transformed at each step, where it ends up. This is Claude reasoning through the code, not a real ' +
        'execution -- null when no sample input was given.',
    ),
});

interface RequestFile {
  path: string;
  diffText: string | null;
  content: string | null;
}

// A hard cap on how much source text gets sent per file -- a PR could
// include one huge generated or vendored file; truncating keeps that
// from silently blowing up the request size or cost, at the price of a
// less complete analysis for that one outlier file.
const MAX_CHARS_PER_FILE = 20000;

function buildPrompt(files: RequestFile[], sampleInput: string | null): string {
  const parts = files.map((file) => {
    const trimmedContent =
      file.content && file.content.length > MAX_CHARS_PER_FILE
        ? `${file.content.slice(0, MAX_CHARS_PER_FILE)}\n… (truncated, file is longer)`
        : file.content;
    const contentSection = trimmedContent ? `Full file content:\n${trimmedContent}` : '(full content unavailable for this file)';
    return `## ${file.path}\n\nDiff:\n${file.diffText ?? '(no diff, e.g. a binary file)'}\n\n${contentSection}`;
  });

  const sampleInputSection = sampleInput
    ? `\n\n---\n\nThe reviewer also provided this sample input to trace through the changed code:\n\n${sampleInput}\n\n` +
      'Reason step by step about what would actually happen to this specific input as it moves through the changed ' +
      "code -- fill in dataFlowTrace with that. Be honest if the code's actual behavior for this input is unclear or " +
      "depends on something not shown here, rather than guessing confidently."
    : '';

  return `Here is a pull request with the following changed files:\n\n${parts.join('\n\n---\n\n')}${sampleInputSection}`;
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response(null, { headers: corsHeaders });
  }

  let files: RequestFile[];
  let sampleInput: string | null;
  try {
    const body = await req.json();
    if (!Array.isArray(body.files) || body.files.length === 0) throw new Error('missing files');
    files = body.files;
    sampleInput = typeof body.sampleInput === 'string' && body.sampleInput.trim() ? body.sampleInput.trim() : null;
  } catch {
    return jsonResponse(
      { error: 'Expected { files: [{ path, diffText, content }], sampleInput?: string } in the request body.' },
      400,
    );
  }

  const apiKey = Deno.env.get('ANTHROPIC_API_KEY');
  if (!apiKey) {
    return jsonResponse(
      { error: 'not_configured', message: 'No Anthropic API key is set up for this SapphireAI instance yet.' },
      501,
    );
  }

  try {
    const client = new Anthropic({ apiKey });
    const response = await client.messages.parse({
      model: 'claude-opus-5',
      max_tokens: 16000,
      system:
        'You are helping a human reviewer quickly understand a pull request before they review it line by line. ' +
        'Focus on real signal: how variables and functions connect across the changed files, what callers use what, ' +
        'and especially what non-obvious business logic (complex conditionals, edge cases, why a value is computed ' +
        "the way it is) actually does. Don't restate what's already obvious from reading the code -- only report " +
        'things that genuinely save the reviewer time.',
      messages: [{ role: 'user', content: buildPrompt(files, sampleInput) }],
      output_config: { format: zodOutputFormat(PrAnalysisSchema) },
    });

    if (!response.parsed_output) {
      return jsonResponse({ error: 'parse_failed', message: "Claude's response could not be parsed into the expected shape." }, 502);
    }

    return jsonResponse(response.parsed_output);
  } catch (e) {
    if (e instanceof Anthropic.AuthenticationError) {
      return jsonResponse({ error: 'invalid_api_key', message: 'The configured Anthropic API key was rejected.' }, 502);
    }
    if (e instanceof Anthropic.RateLimitError) {
      return jsonResponse({ error: 'rate_limited', message: 'Rate limited by Anthropic -- try again shortly.' }, 429);
    }
    if (e instanceof Anthropic.APIError) {
      return jsonResponse({ error: 'anthropic_api_error', message: e.message }, 502);
    }
    return jsonResponse({ error: String(e) }, 500);
  }
});
