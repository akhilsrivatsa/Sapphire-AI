// Structural classification for a PR's changed files: what kind of code
// each part is (function/class/variable/branch/loop), and which named
// definitions are referenced elsewhere in the same PR (a real call graph,
// scoped to this PR only -- not the whole repo). This is the eager,
// runs-on-load half of code understanding (see BACKEND.md's "Planned"
// section) -- it's what powers the code-kind filter and "may relate to"
// links, replacing the tree-sitter version removed 2026-08-31.
//
// Uses Gemini instead of a real parser deliberately: tree-sitter only ever
// covered 5 languages, and a real GitHub PR can be in anything. The
// trade-off is accepted ~90% accuracy for 100% language coverage -- see
// docs/changes/0021-remove-tree-sitter.md for the reasoning.
//
// The frontend sends full file content directly (it already has it, via
// resolveRawContent) rather than this function fetching from GitHub itself
// -- same pattern as explain-pr.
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

interface RequestFile {
  path: string;
  content: string;
}

interface DefinitionOut {
  name: string | null;
  kind: 'function' | 'class' | 'variable' | 'branch' | 'loop';
  startLine: number;
  endLine: number;
}

interface ReferenceOut {
  name: string;
  line: number;
}

interface FileClassification {
  path: string;
  definitions: DefinitionOut[];
  references: ReferenceOut[];
}

// A hard cap on how much source text gets sent per file -- a PR could
// include one huge generated or vendored file; truncating keeps that from
// silently blowing up the request size or cost, at the price of a less
// complete analysis for that one outlier file.
//
// Raised from 20,000 to 100,000 on 2026-08-31 after live-testing against
// this repo's own review_page.dart (52,326 chars): the old cap silently
// cut off everything past roughly the file's first third, so real diff
// chunks later in the file got no definitions at all to match against --
// not a containment-strictness issue, a truncation one. 100,000 covers
// files several times the size of anything currently in this repo, well
// within Gemini's real context window.
const MAX_CHARS_PER_FILE = 100000;

// Prepends a line number to every line, 1-indexed -- feeding the model
// numbers that are already there is what makes its reported line numbers
// trustworthy, rather than asking it to count from scratch (the same
// reason Read-style tools and Cursor return correct line numbers).
function numberLines(content: string): string {
  return content
    .split('\n')
    .map((line, index) => `${index + 1}: ${line}`)
    .join('\n');
}

function buildPrompt(files: RequestFile[]): string {
  const parts = files.map((file) => {
    const trimmed = file.content.length > MAX_CHARS_PER_FILE
      ? `${file.content.slice(0, MAX_CHARS_PER_FILE)}\n… (truncated, file is longer)`
      : file.content;
    return `## ${file.path}\n\n${numberLines(trimmed)}`;
  });
  return (
    'Here are the changed files from one pull request. Every line is prefixed with its line number -- ' +
    'use those numbers directly in your output, do not recompute them.\n\n' +
    `${parts.join('\n\n---\n\n')}`
  );
}

const CLASSIFICATION_SCHEMA = {
  type: Type.OBJECT,
  properties: {
    files: {
      type: Type.ARRAY,
      items: {
        type: Type.OBJECT,
        properties: {
          path: { type: Type.STRING, description: 'must exactly match one of the file paths given in the prompt' },
          definitions: {
            type: Type.ARRAY,
            description:
              'every function, class, top-level or meaningfully-scoped variable, if/else branch, and loop in this file',
            items: {
              type: Type.OBJECT,
              properties: {
                name: {
                  type: Type.STRING,
                  nullable: true,
                  description: 'the identifier name, e.g. a function or variable name -- null for a branch or loop with no natural name',
                },
                kind: { type: Type.STRING, enum: ['function', 'class', 'variable', 'branch', 'loop'] },
                startLine: { type: Type.INTEGER, description: 'the first line of this construct, inclusive' },
                endLine: {
                  type: Type.INTEGER,
                  description: 'the last line of this construct, inclusive -- must cover the whole body, not just the signature line',
                },
              },
              required: ['kind', 'startLine', 'endLine'],
            },
          },
          references: {
            type: Type.ARRAY,
            description: 'every place a named definition (function or variable) from anywhere in this PR is used/called in this file',
            items: {
              type: Type.OBJECT,
              properties: {
                name: { type: Type.STRING, description: 'the name being referenced' },
                line: { type: Type.INTEGER, description: 'the line this reference occurs on' },
              },
              required: ['name', 'line'],
            },
          },
        },
        required: ['path', 'definitions', 'references'],
      },
    },
  },
  required: ['files'],
};

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response(null, { headers: corsHeaders });
  }

  let files: RequestFile[];
  try {
    const body = await req.json();
    if (!Array.isArray(body.files) || body.files.length === 0) throw new Error('missing files');
    for (const file of body.files) {
      if (typeof file.path !== 'string' || typeof file.content !== 'string') {
        throw new Error('invalid file entry');
      }
    }
    files = body.files;
  } catch {
    return jsonResponse({ error: 'Expected { files: [{ path, content }] } in the request body.' }, 400);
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
      contents: buildPrompt(files),
      config: {
        systemInstruction:
          'You are classifying the structure of source code from a pull request for a code review tool. ' +
          'Be precise about line ranges -- a definition\'s endLine must be the actual last line of its full body, ' +
          'not an estimate. Only report references that are real uses of a name (a call, or reading/writing a ' +
          'variable), not the name appearing in a comment or string.',
        responseMimeType: 'application/json',
        responseSchema: CLASSIFICATION_SCHEMA,
      },
    });

    const text = response.text;
    if (!text) {
      return jsonResponse({ error: 'parse_failed', message: "Gemini's response had no content." }, 502);
    }

    let parsed: { files: FileClassification[] };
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
