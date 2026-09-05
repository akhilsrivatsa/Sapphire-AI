// Mirrors capture/test/session_transcript_test.dart's coverage -- same
// parsing rules, same behavior expected either side.

import * as assert from "assert";
import { test } from "node:test";
import { parseSessionTranscript } from "./sessionTranscript";

function jsonlLine(obj: unknown): string {
  return JSON.stringify(obj);
}

test("extracts a plain-text user prompt", () => {
  const jsonl = [
    jsonlLine({
      type: "user",
      timestamp: "2026-01-01T00:00:00.000Z",
      message: { content: "please fix the bug" },
    }),
  ].join("\n");

  const session = parseSessionTranscript(jsonl);
  assert.strictEqual(session.prompts.length, 1);
  assert.strictEqual(session.prompts[0].text, "please fix the bug");
});

test("ignores a tool-result message logged as type user", () => {
  const jsonl = [
    jsonlLine({
      type: "user",
      timestamp: "2026-01-01T00:00:00.000Z",
      message: {
        content: [{ type: "tool_result", tool_use_id: "1", content: "ok" }],
      },
    }),
  ].join("\n");

  const session = parseSessionTranscript(jsonl);
  assert.strictEqual(session.prompts.length, 0);
});

test("captures an Edit tool call as an edit tagged with the active prompt/reasoning", () => {
  const jsonl = [
    jsonlLine({
      type: "user",
      timestamp: "2026-01-01T00:00:00.000Z",
      message: { content: "add a greeting" },
    }),
    jsonlLine({
      type: "assistant",
      timestamp: "2026-01-01T00:00:01.000Z",
      message: {
        content: [{ type: "text", text: "Adding a greet() function." }],
      },
    }),
    jsonlLine({
      type: "assistant",
      timestamp: "2026-01-01T00:00:02.000Z",
      message: {
        content: [{
          type: "tool_use",
          name: "Edit",
          input: {
            file_path: "/repo/lib/greeting.dart",
            new_string: "String greet() => 'hi';",
          },
        }],
      },
    }),
  ].join("\n");

  const session = parseSessionTranscript(jsonl);
  assert.strictEqual(session.edits.length, 1);
  assert.strictEqual(session.edits[0].filePath, "/repo/lib/greeting.dart");
  assert.strictEqual(
    session.edits[0].resultingText,
    "String greet() => 'hi';",
  );
  assert.strictEqual(session.edits[0].reasoning, "Adding a greet() function.");
  assert.strictEqual(session.edits[0].prompt.text, "add a greeting");
});

test("skips a malformed JSONL line instead of throwing", () => {
  const jsonl = [
    "not valid json",
    jsonlLine({
      type: "user",
      timestamp: "2026-01-01T00:00:00.000Z",
      message: { content: "hello" },
    }),
  ].join("\n");

  const session = parseSessionTranscript(jsonl);
  assert.strictEqual(session.prompts.length, 1);
});

test("ignores a tool_use with no prompt yet active", () => {
  const jsonl = [
    jsonlLine({
      type: "assistant",
      timestamp: "2026-01-01T00:00:00.000Z",
      message: {
        content: [{
          type: "tool_use",
          name: "Write",
          input: { file_path: "/repo/lib/foo.dart", content: "x" },
        }],
      },
    }),
  ].join("\n");

  const session = parseSessionTranscript(jsonl);
  assert.strictEqual(session.edits.length, 0);
});
