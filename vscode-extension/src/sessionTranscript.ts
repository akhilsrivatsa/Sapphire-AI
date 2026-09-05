// A faithful TypeScript port of capture/lib/session_transcript.dart --
// kept in sync deliberately, not reinvented, since the parsing rules
// (what counts as a real prompt vs. a tool result, which prompt/
// reasoning an edit is tagged with) are exactly the same regardless of
// which runtime reads the transcript.

/** One prompt a person typed into a Claude Code session, in the order it was sent. */
export interface TranscriptPrompt {
  index: number;
  timestamp: Date;
  text: string;
}

/**
 * One file edit the assistant made (an `Edit` or `Write` tool call), with
 * the prompt that was active when it happened and whatever reasoning
 * text the assistant had most recently written.
 */
export interface TranscriptEdit {
  filePath: string;
  timestamp: Date;
  /**
   * The exact resulting text for the edited region -- for `Write`, the
   * whole file; for `Edit`, just the replacement text (not the whole
   * file, since `Edit` only ever replaces one exact snippet).
   */
  resultingText: string;
  prompt: TranscriptPrompt;
  reasoning: string | null;
}

/**
 * A parsed Claude Code session: every prompt sent, and every file edit
 * made, each edit tagged with the prompt and reasoning active at the
 * time.
 */
export interface ParsedSession {
  prompts: TranscriptPrompt[];
  edits: TranscriptEdit[];
}

/** Every edit for one file, in the order they happened. */
export function editsForFile(
  session: ParsedSession,
  filePath: string,
): TranscriptEdit[] {
  return session.edits.filter((edit) => edit.filePath === filePath);
}

/** Every distinct file touched by at least one edit. */
export function touchedFiles(session: ParsedSession): Set<string> {
  return new Set(session.edits.map((edit) => edit.filePath));
}

/**
 * Reads a Claude Code `.jsonl` session transcript and extracts every
 * prompt and every file edit from it.
 *
 * Claude Code logs each content block (a text explanation, a tool call, a
 * prompt) as its own line rather than nesting everything under one
 * "turn" -- so this walks the file in chronological order, keeping track
 * of "the most recent prompt" and "the most recent reasoning text," and
 * tags each edit with whatever those were at the moment the edit
 * happened.
 */
export function parseSessionTranscript(jsonlContent: string): ParsedSession {
  const entries: Array<{ timestamp: Date; entry: Record<string, unknown> }> =
    [];
  for (const line of jsonlContent.split("\n")) {
    if (!line.trim()) continue;
    let entry: Record<string, unknown>;
    try {
      entry = JSON.parse(line) as Record<string, unknown>;
    } catch {
      continue; // a malformed line shouldn't stop the whole capture
    }
    const timestampRaw = entry.timestamp;
    if (typeof timestampRaw !== "string") continue;
    const timestamp = new Date(timestampRaw);
    if (Number.isNaN(timestamp.getTime())) continue;
    entries.push({ timestamp, entry });
  }
  entries.sort((a, b) => a.timestamp.getTime() - b.timestamp.getTime());

  const prompts: TranscriptPrompt[] = [];
  const edits: TranscriptEdit[] = [];
  let currentPrompt: TranscriptPrompt | null = null;
  let currentReasoning: string | null = null;

  for (const { timestamp, entry } of entries) {
    const type = entry.type;
    const message = entry.message as Record<string, unknown> | undefined;
    const content = message?.content;

    if (type === "user") {
      const promptText = extractPlainText(content);
      if (promptText == null) continue; // a tool result, not a real prompt
      currentPrompt = { index: prompts.length, timestamp, text: promptText };
      prompts.push(currentPrompt);
      currentReasoning = null; // reasoning from before this prompt no longer applies
      continue;
    }

    if (type !== "assistant" || !Array.isArray(content)) continue;
    for (const block of content) {
      if (typeof block !== "object" || block === null) continue;
      const typed = block as Record<string, unknown>;
      if (typed.type === "text") {
        const text = typed.text;
        if (typeof text === "string" && text.trim()) {
          currentReasoning = text.trim();
        }
      } else if (typed.type === "tool_use") {
        const edit = editFromToolUse(
          typed,
          timestamp,
          currentPrompt,
          currentReasoning,
        );
        if (edit) edits.push(edit);
      }
    }
  }

  return { prompts, edits };
}

/**
 * Pulls the plain-text prompt out of a user message's content, or null if
 * this message is actually a tool result (which is also logged with
 * `type: "user"` in Claude Code's transcript format, not a real prompt).
 */
function extractPlainText(content: unknown): string | null {
  if (typeof content === "string") {
    const trimmed = content.trim();
    return trimmed === "" ? null : trimmed;
  }
  if (!Array.isArray(content)) return null;

  const textParts: string[] = [];
  for (const block of content) {
    if (
      block && typeof block === "object" &&
      (block as Record<string, unknown>).type === "text"
    ) {
      const text = (block as Record<string, unknown>).text;
      if (typeof text === "string") textParts.push(text);
    }
  }
  if (textParts.length === 0) return null; // only tool_result blocks present
  const joined = textParts.join("\n").trim();
  return joined === "" ? null : joined;
}

function editFromToolUse(
  block: Record<string, unknown>,
  timestamp: Date,
  currentPrompt: TranscriptPrompt | null,
  reasoning: string | null,
): TranscriptEdit | null {
  if (currentPrompt == null) return null; // an edit with no known prompt isn't useful to report
  const name = block.name;
  const input = block.input;
  if (typeof input !== "object" || input === null) return null;
  const typedInput = input as Record<string, unknown>;

  const filePath = typedInput.file_path;
  if (typeof filePath !== "string") return null;

  let resultingText: unknown;
  if (name === "Edit") {
    resultingText = typedInput.new_string;
  } else if (name === "Write") {
    resultingText = typedInput.content;
  } else {
    return null; // not a file-editing tool call
  }
  if (typeof resultingText !== "string") return null;

  return {
    filePath,
    timestamp,
    resultingText,
    prompt: currentPrompt,
    reasoning,
  };
}
