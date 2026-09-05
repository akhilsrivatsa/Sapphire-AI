// Mirrors capture/test/manifest_builder_test.dart's coverage -- same
// provenance/disagreement rules, same behavior expected either side.

import * as assert from "assert";
import * as fs from "fs";
import * as os from "os";
import * as path from "path";
import { test } from "node:test";
import { buildManifest } from "./manifestBuilder";
import { ParsedSession, TranscriptPrompt } from "./sessionTranscript";

function prompt(index: number, text: string): TranscriptPrompt {
  return { index, timestamp: new Date(2026, 0, 1, 0, 0, index), text };
}

function withTempRepo(fn: (repoRoot: string) => void): void {
  const repoRoot = fs.mkdtempSync(
    path.join(os.tmpdir(), "sapphireai-capture-test-"),
  );
  try {
    fn(repoRoot);
  } finally {
    fs.rmSync(repoRoot, { recursive: true, force: true });
  }
}

test("marks a file as agent-generated when the current content still matches the last edit", () => {
  withTempRepo((repoRoot) => {
    const filePath = path.join(repoRoot, "greeting.dart");
    const finalText = "String greet() => 'hi';";
    fs.writeFileSync(filePath, finalText);

    const p0 = prompt(0, "add a greeting");
    const session: ParsedSession = {
      prompts: [p0],
      edits: [{
        filePath,
        timestamp: new Date(2026, 0, 1),
        resultingText: finalText,
        prompt: p0,
        reasoning: "Adding a greet function.",
      }],
    };

    const result = buildManifest(session, repoRoot, new Set(["greeting.dart"]));
    assert.strictEqual(result.sections.length, 1);
    assert.strictEqual(result.sections[0].provenance, "agent");
    assert.strictEqual(result.sections[0].disagreementDetected, false);
  });
});

test("marks a file as mixed when the current content no longer matches the last edit", () => {
  withTempRepo((repoRoot) => {
    const filePath = path.join(repoRoot, "greeting.dart");
    fs.writeFileSync(filePath, "String greet() => 'hello there';"); // edited by a human since

    const p0 = prompt(0, "add a greeting");
    const session: ParsedSession = {
      prompts: [p0],
      edits: [{
        filePath,
        timestamp: new Date(2026, 0, 1),
        resultingText: "String greet() => 'hi';",
        prompt: p0,
        reasoning: null,
      }],
    };

    const result = buildManifest(session, repoRoot, new Set(["greeting.dart"]));
    assert.strictEqual(result.sections[0].provenance, "mixed");
  });
});

test("flags disagreement when a file was touched across more than one prompt", () => {
  withTempRepo((repoRoot) => {
    const filePath = path.join(repoRoot, "greeting.dart");
    fs.writeFileSync(filePath, "second");

    const p0 = prompt(0, "first prompt");
    const p1 = prompt(1, "second prompt");
    const session: ParsedSession = {
      prompts: [p0, p1],
      edits: [
        {
          filePath,
          timestamp: new Date(2026, 0, 1),
          resultingText: "first",
          prompt: p0,
          reasoning: null,
        },
        {
          filePath,
          timestamp: new Date(2026, 0, 2),
          resultingText: "second",
          prompt: p1,
          reasoning: null,
        },
      ],
    };

    const result = buildManifest(session, repoRoot, new Set(["greeting.dart"]));
    assert.strictEqual(result.sections[0].disagreementDetected, true);
    assert.strictEqual(result.sections[0].promptVersion, 2);
    assert.ok(result.sections[0].disagreementSummary?.includes("2 separate prompts"));
  });
});

test("skips a file the session touched but that is not part of this diff", () => {
  withTempRepo((repoRoot) => {
    const filePath = path.join(repoRoot, "unrelated.dart");
    fs.writeFileSync(filePath, "x");

    const p0 = prompt(0, "prompt");
    const session: ParsedSession = {
      prompts: [p0],
      edits: [{
        filePath,
        timestamp: new Date(2026, 0, 1),
        resultingText: "x",
        prompt: p0,
        reasoning: null,
      }],
    };

    const result = buildManifest(session, repoRoot, new Set(["other.dart"]));
    assert.strictEqual(result.sections.length, 0);
  });
});

test("skips and reports a file that no longer exists on disk", () => {
  withTempRepo((repoRoot) => {
    const filePath = path.join(repoRoot, "gone.dart");
    // deliberately never created

    const p0 = prompt(0, "prompt");
    const session: ParsedSession = {
      prompts: [p0],
      edits: [{
        filePath,
        timestamp: new Date(2026, 0, 1),
        resultingText: "x",
        prompt: p0,
        reasoning: null,
      }],
    };

    const result = buildManifest(session, repoRoot, new Set(["gone.dart"]));
    assert.strictEqual(result.sections.length, 0);
    assert.strictEqual(result.skippedFiles.length, 1);
    assert.ok(result.skippedFiles[0].includes("no longer exists"));
  });
});
