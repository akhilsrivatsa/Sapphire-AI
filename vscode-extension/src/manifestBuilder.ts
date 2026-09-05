// A faithful TypeScript port of capture/lib/manifest_builder.dart --
// builds the same section shape capture-context's Section interface
// expects, so this extension and the CLI stay interchangeable clients
// of the same backend contract.
//
// Deliberately conservative about what it reports, same as the Dart
// version: only files the AI actually edited get an entry; provenance is
// a real text comparison (does the AI's last edit for this file still
// appear verbatim in the current file?), not a guess; confidenceLabel
// and evidence are honest placeholders, not fabricated.

import * as fs from "fs";
import * as path from "path";
import {
  editsForFile,
  ParsedSession,
  touchedFiles,
  TranscriptEdit,
} from "./sessionTranscript";

export interface BuiltActivity {
  kind: string;
  title: string;
  detail: string;
  timeLabel: string;
}

export interface BuiltSection {
  filePath: string;
  startLine: null;
  provenance: "agent" | "mixed";
  agentName: string;
  modelName: string;
  capturedAtLabel: string;
  promptVersion: number;
  prompt: string;
  reasoningSummary: string;
  outcomeSummary: string;
  confidenceLabel: string;
  disagreementDetected: boolean;
  disagreementSummary?: string;
  activities: BuiltActivity[];
  evidence: never[];
}

export interface ManifestBuildResult {
  sections: BuiltSection[];
  skippedFiles: string[];
}

export function buildManifest(
  session: ParsedSession,
  repoRoot: string,
  changedFilePaths: Set<string>,
): ManifestBuildResult {
  const sections: BuiltSection[] = [];
  const skipped: string[] = [];

  for (const absolutePath of touchedFiles(session)) {
    const relativePath = path.relative(repoRoot, absolutePath).split(
      path.sep,
    ).join("/");
    if (!changedFilePaths.has(relativePath)) continue; // not part of this PR

    const edits = editsForFile(session, absolutePath);
    if (edits.length === 0) continue;

    if (!fs.existsSync(absolutePath)) {
      skipped.push(`${relativePath} (file no longer exists)`);
      continue;
    }
    const currentContent = fs.readFileSync(absolutePath, "utf8");

    const lastEdit = edits[edits.length - 1];
    const matchesCurrentContent = currentContent.includes(
      lastEdit.resultingText,
    );

    const distinctPrompts = new Set(edits.map((edit) => edit.prompt.index));
    const disagreementDetected = distinctPrompts.size > 1;

    const section: BuiltSection = {
      filePath: relativePath,
      startLine: null,
      provenance: matchesCurrentContent ? "agent" : "mixed",
      agentName: "Claude Code",
      modelName: "claude-sonnet-5",
      capturedAtLabel: lastEdit.timestamp.toISOString(),
      promptVersion: distinctPrompts.size,
      prompt: edits[0].prompt.text,
      reasoningSummary: summarize(edits[0].reasoning) ??
        "No reasoning text was captured before this edit.",
      outcomeSummary: summarize(lastEdit.reasoning) ??
        "No reasoning text was captured after this edit.",
      confidenceLabel: "Not independently verified",
      disagreementDetected,
      activities: buildActivities(edits),
      evidence: [],
    };
    if (disagreementDetected) {
      section.disagreementSummary =
        `This file was revisited across ${distinctPrompts.size} separate prompts.`;
    }
    sections.push(section);
  }

  return { sections, skippedFiles: skipped };
}

function buildActivities(edits: TranscriptEdit[]): BuiltActivity[] {
  const activities: BuiltActivity[] = [];
  let lastPromptIndex: number | null = null;
  for (const edit of edits) {
    if (edit.prompt.index !== lastPromptIndex) {
      activities.push({
        kind: "prompt",
        title: "Prompt",
        detail: truncate(edit.prompt.text, 400),
        timeLabel: edit.prompt.timestamp.toISOString(),
      });
      lastPromptIndex = edit.prompt.index;
    }
    activities.push({
      kind: "edit",
      title: "Edited file",
      detail: truncate(edit.resultingText, 400),
      timeLabel: edit.timestamp.toISOString(),
    });
  }
  return activities;
}

function summarize(reasoning: string | null): string | null {
  if (!reasoning || !reasoning.trim()) return null;
  return truncate(reasoning.trim(), 600);
}

function truncate(text: string, maxLength: number): string {
  if (text.length <= maxLength) return text;
  return `${text.slice(0, maxLength)}…`;
}
