// SapphireAI Capture -- the VS Code half of the AI-context capture
// pipeline. Reads a Claude Code session transcript, works out which of
// its edits belong to the current PR, and uploads them via a personal
// capture token (see supabase/functions/capture-context in the main
// repo). Deliberately on-demand only: nothing runs until "SapphireAI:
// Capture This Session" is explicitly invoked, matching every other
// AI-backed feature in this project -- this extension does not watch or
// upload anything silently in the background.

import * as fs from "fs";
import * as os from "os";
import * as path from "path";
import * as vscode from "vscode";
import { sendCapture } from "./captureClient";
import {
  changedFiles,
  currentPrNumber,
  githubOwnerAndRepo,
  resolveBaseRef,
} from "./git";
import { buildManifest } from "./manifestBuilder";
import { parseSessionTranscript } from "./sessionTranscript";

const SUPABASE_URL = "https://vtndflbwyjhpxdmuxzlb.supabase.co";
const TOKEN_SECRET_KEY = "sapphireai.captureToken";

export function activate(context: vscode.ExtensionContext): void {
  context.subscriptions.push(
    vscode.commands.registerCommand(
      "sapphireai.setCaptureToken",
      () => setCaptureToken(context),
    ),
    vscode.commands.registerCommand(
      "sapphireai.captureThisSession",
      () => captureThisSession(context),
    ),
  );
}

export function deactivate(): void {}

async function setCaptureToken(
  context: vscode.ExtensionContext,
): Promise<void> {
  const token = await vscode.window.showInputBox({
    prompt:
      "Paste your SapphireAI personal capture token (generate one from your profile page)",
    password: true,
    ignoreFocusOut: true,
  });
  if (!token) return;
  await context.secrets.store(TOKEN_SECRET_KEY, token.trim());
  vscode.window.showInformationMessage("SapphireAI capture token saved.");
}

async function captureThisSession(
  context: vscode.ExtensionContext,
): Promise<void> {
  const token = await context.secrets.get(TOKEN_SECRET_KEY);
  if (!token) {
    vscode.window.showErrorMessage(
      'No SapphireAI capture token set yet. Run "SapphireAI: Set Capture Token" first.',
    );
    return;
  }

  const workspaceFolder = vscode.workspace.workspaceFolders?.[0];
  if (!workspaceFolder) {
    vscode.window.showErrorMessage("Open a folder/workspace first.");
    return;
  }
  const repoRoot = workspaceFolder.uri.fsPath;

  const identity = githubOwnerAndRepo(repoRoot);
  if (!identity) {
    vscode.window.showErrorMessage(
      "Could not determine the GitHub owner/repo for this workspace's git remote.",
    );
    return;
  }

  const configuredBase = vscode.workspace.getConfiguration("sapphireai").get<
    string
  >("baseRef");
  let base: string;
  try {
    base = resolveBaseRef(repoRoot, configuredBase);
  } catch (e) {
    vscode.window.showErrorMessage(String(e));
    return;
  }

  const prNumber = currentPrNumber(repoRoot) ?? await promptForPrNumber();
  if (prNumber == null) return;

  const sessionPath = findMostRecentSession(repoRoot);
  if (!sessionPath) {
    vscode.window.showErrorMessage(
      "No Claude Code session transcript found for this workspace.",
    );
    return;
  }

  const files = changedFiles(repoRoot, base);
  if (files.size === 0) {
    vscode.window.showInformationMessage(
      `No files changed against ${base} -- nothing to capture.`,
    );
    return;
  }

  const jsonlContent = fs.readFileSync(sessionPath, "utf8");
  const session = parseSessionTranscript(jsonlContent);
  const { sections, skippedFiles } = buildManifest(session, repoRoot, files);

  if (sections.length === 0) {
    vscode.window.showInformationMessage(
      "None of the changed files were touched by this session -- nothing to capture.",
    );
    return;
  }

  try {
    const result = await sendCapture(
      SUPABASE_URL,
      token,
      identity.owner,
      identity.repo,
      prNumber,
      sections,
    );
    const skippedNote = skippedFiles.length
      ? ` (${skippedFiles.length} file(s) skipped: ${skippedFiles.join(", ")})`
      : "";
    vscode.window.showInformationMessage(
      `Captured ${result.written} section(s) for ${identity.owner}/${identity.repo}#${prNumber}.${skippedNote}`,
    );
  } catch (e) {
    vscode.window.showErrorMessage(`Capture failed: ${e}`);
  }
}

async function promptForPrNumber(): Promise<number | null> {
  const input = await vscode.window.showInputBox({
    prompt:
      "Which PR number is this for? (Couldn't auto-detect one via `gh pr view` -- either `gh` isn't installed, or this branch has no open PR yet.)",
    validateInput: (value) => /^\d+$/.test(value) ? null : "Enter a number",
  });
  if (!input) return null;
  return parseInt(input, 10);
}

/**
 * Finds the most recently modified `.jsonl` session transcript for this
 * repo's Claude Code project directory (`~/.claude/projects/<sanitized
 * path>/`), matching how Claude Code names that directory -- same
 * convention `capture/bin/diffstate_capture.dart` already uses.
 */
function findMostRecentSession(repoRoot: string): string | null {
  const sanitized = repoRoot.replace(/\//g, "-");
  const projectDir = path.join(os.homedir(), ".claude", "projects", sanitized);
  if (!fs.existsSync(projectDir)) return null;

  const transcripts = fs
    .readdirSync(projectDir)
    .filter((name) => name.endsWith(".jsonl"))
    .map((name) => path.join(projectDir, name))
    .sort((a, b) => fs.statSync(b).mtimeMs - fs.statSync(a).mtimeMs);

  return transcripts.length > 0 ? transcripts[0] : null;
}
