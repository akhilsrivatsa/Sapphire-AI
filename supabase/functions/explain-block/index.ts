// Explains one selected block of a diff, on demand -- the primary
// "understand this code" interaction (see BACKEND.md's Phase A). Never
// called automatically; only when a reviewer selects a section and asks.
// Unlike explain-pr (whole-PR, secondary/optional), this is scoped to
// exactly the lines the reviewer is looking at, and stays terse -- no AI
// fluff, no unsolicited narrative beyond what was asked for.
//
// Also handles the variable-state-trace request: given a variable name
// (from this same block), asks for 2-3 concrete example scenarios showing
// that variable's actual value at each step, rather than an abstract
// description of "how it changes". Same call shape either way -- a
// variableName in the request just adds the stateTrace field to the
// response.
//
// The frontend sends the file's full content directly (it already has it)
// rather than this function fetching from GitHub -- same pattern as
// explain-pr and classify-pr.
//
// Relies on Supabase's own "Verify JWT" setting (on by default for new
// functions) to reject anyone who isn't signed in to SapphireAI before
// this code even runs -- no need to re-check that here.

import { GoogleGenAI, Type, ApiError } from 'npm:@google/genai';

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

interface ExplainRequest {
  filePath: string;
  content: string;
  startLine: number;
  endLine: number;
  variableName: string | null;
}

// Raised from 20,000 to 100,000 on 2026-08-31 alongside classify-pr's
// same fix -- this one is worse when too low, since content is truncated
// from the start of the file: if the reviewer's selected startLine/endLine
// falls past the cutoff, this function can't see the very block it's
// being asked to explain. 100,000 covers files several times the size of
// anything currently in this repo; still not a guarantee for an
// arbitrarily large file with a selection near the end, but a real
// improvement over the old cap.
const MAX_CHARS_PER_FILE = 100000;

function numberLines(content: string): string {
  return content
    .split('\n')
    .map((line, index) => `${index + 1}: ${line}`)
    .join('\n');
}

function buildPrompt(req: ExplainRequest): string {
  const trimmed = req.content.length > MAX_CHARS_PER_FILE
    ? `${req.content.slice(0, MAX_CHARS_PER_FILE)}\n… (truncated, file is longer)`
    : req.content;

  const base =
    `Here is the full content of ${req.filePath}, every line prefixed with its line number:\n\n${numberLines(trimmed)}\n\n` +
    `The reviewer selected lines ${req.startLine}-${req.endLine} and wants that specific block explained. ` +
    'Focus only on that block -- use the rest of the file only as context for understanding it (e.g. what a called ' +
    "function does, what a type looks like). Don't describe the whole file.";

  if (!req.variableName) return base;

  return (
    `${base}\n\n` +
    `The reviewer also specifically wants to understand how the variable \`${req.variableName}\` changes. ` +
    'Give 2-3 concrete example scenarios (different sample inputs or conditions) and, for each, trace the actual ' +
    'value of that variable step by step as it moves through the selected code. Be honest if the real behavior for ' +
    "a scenario is unclear or depends on something not shown here, rather than guessing confidently."
  );
}

const EXPLAIN_SCHEMA = {
  type: Type.OBJECT,
  properties: {
    explanation: {
      type: Type.STRING,
      maxLength: '700',
      description:
        'plain-English explanation of just the selected block -- what it does and why, especially any non-obvious ' +
        "logic. Don't restate what's already obvious from reading the code. No filler, no restating the question.",
    },
    notableVariables: {
      type: Type.ARRAY,
      description:
        'names of variables in the selected block whose state changes in a way worth tracing further -- empty if ' +
        'none are especially interesting (e.g. the block has no meaningful state changes)',
      items: { type: Type.STRING },
    },
    stateTrace: {
      type: Type.OBJECT,
      nullable: true,
      description: 'only present when the request asked about a specific variable',
      properties: {
        variableName: { type: Type.STRING },
        examples: {
          type: Type.ARRAY,
          items: {
            type: Type.OBJECT,
            properties: {
              scenario: { type: Type.STRING, description: 'the sample input or condition for this example' },
              steps: {
                type: Type.ARRAY,
                items: { type: Type.STRING },
                description: "the variable's value at each meaningful step, in order, plain English",
              },
            },
            required: ['scenario', 'steps'],
          },
        },
      },
      required: ['variableName', 'examples'],
    },
  },
  required: ['explanation', 'notableVariables'],
};

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response(null, { headers: corsHeaders });
  }

  let request: ExplainRequest;
  try {
    const body = await req.json();
    if (
      typeof body.filePath !== 'string' ||
      typeof body.content !== 'string' ||
      typeof body.startLine !== 'number' ||
      typeof body.endLine !== 'number'
    ) {
      throw new Error('invalid request');
    }
    request = {
      filePath: body.filePath,
      content: body.content,
      startLine: body.startLine,
      endLine: body.endLine,
      variableName: typeof body.variableName === 'string' && body.variableName.trim() ? body.variableName.trim() : null,
    };
  } catch {
    return jsonResponse(
      { error: 'Expected { filePath, content, startLine, endLine, variableName? } in the request body.' },
      400,
    );
  }

  const apiKey = Deno.env.get('GEMINI_API_KEY');
  if (!apiKey) {
    return jsonResponse(
      { error: 'not_configured', message: 'No Gemini API key is set up for this SapphireAI instance yet.' },
      501,
    );
  }

  try {
    const ai = new GoogleGenAI({ apiKey });
    const response = await ai.models.generateContent({
      model: 'gemini-3.6-flash',
      contents: buildPrompt(request),
      config: {
        systemInstruction:
          'You are helping a human reviewer quickly understand one specific piece of a pull request they selected. ' +
          'Be terse and concrete -- this is read on demand by someone actively reviewing code, not a report. Never ' +
          'restate what a well-named identifier already makes obvious.',
        responseMimeType: 'application/json',
        responseSchema: EXPLAIN_SCHEMA,
      },
    });

    const text = response.text;
    if (!text) {
      return jsonResponse({ error: 'parse_failed', message: "Gemini's response had no content." }, 502);
    }

    let parsed: unknown;
    try {
      parsed = JSON.parse(text);
    } catch {
      return jsonResponse({ error: 'parse_failed', message: "Gemini's response could not be parsed as JSON." }, 502);
    }

    return jsonResponse(parsed);
  } catch (e) {
    if (e instanceof ApiError) {
      if (e.status === 401 || e.status === 403) {
        return jsonResponse({ error: 'invalid_api_key', message: 'The configured Gemini API key was rejected.' }, 502);
      }
      if (e.status === 429) {
        return jsonResponse({ error: 'rate_limited', message: 'Rate limited by Gemini -- try again shortly.' }, 429);
      }
      return jsonResponse({ error: 'gemini_api_error', message: e.message }, 502);
    }
    return jsonResponse({ error: String(e) }, 500);
  }
});
