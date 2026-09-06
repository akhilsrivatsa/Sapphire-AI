// SapphireAI Capture -- the VS Code half of the AI-context capture
// pipeline. Reads a Claude Code session transcript, works out which of
// its edits belong to the current PR, and uploads them via a personal
// capture token (see supabase/functions/capture-context in the main
// repo).
//
// Two ways to trigger a capture:
//   1. Manually, via "SapphireAI: Capture This Session" -- always
//      available, works with or without the GitHub CLI (falls back to
//      asking for the PR number).
//   2. Automatically, once "sapphireai.autoCaptureOnPush" is turned on
//      (via "SapphireAI: Toggle Auto-Capture on Push") -- from then on,
//      every fully-pushed commit on a branch with an open PR is
//      captured with no further action. This is the one deliberate
//      "opt in once" action; nothing captures or uploads anything
//      before that toggle is turned on, matching the "nothing
//      unsolicited" rule every other feature in this project follows.
//      Auto-capture still needs the GitHub CLI (`gh`) to detect the PR
//      number, since there's no one to ask in the background.

import * as fs from "fs";
import * as os from "os";
import * as path from "path";
import * as vscode from "vscode";
import { sendCapture } from "./captureClient";
import {
  changedFiles,
  currentHeadIfFullyPushed,
  currentPrNumber,
  githubOwnerAndRepo,
  resolveBaseRef,
} from "./git";
import { BuiltSection, buildManifest } from "./manifestBuilder";
import { parseSessionTranscript } from "./sessionTranscript";

const SUPABASE_URL = "https://vtndflbwyjhpxdmuxzlb.supabase.co";
const TOKEN_SECRET_KEY = "sapphireai.captureToken";

/// How often the auto-capture watcher checks for a new pushed commit --
/// a poll, not a real git hook, since VS Code's Git extension API has no
/// reliable "a push just happened" event. Deliberately not too frequent:
/// this only matters once a genuine push has happened, which isn't a
/// sub-minute event for anyone.
const AUTO_CAPTURE_POLL_MS = 3 * 60 * 1000;

let autoCaptureTimer: ReturnType<typeof setInterval> | undefined;
let warnedNoTokenThisSession = false;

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
    vscode.commands.registerCommand(
      "sapphireai.toggleAutoCapture",
      toggleAutoCapture,
    ),
  );

  autoCaptureTimer = setInterval(() => {
    void runAutoCaptureTick(context);
  }, AUTO_CAPTURE_POLL_MS);
  context.subscriptions.push({
    dispose: () => {
      if (autoCaptureTimer) clearInterval(autoCaptureTimer);
    },
  });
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

async function toggleAutoCapture(): Promise<void> {
  const config = vscode.workspace.getConfiguration("sapphireai");
  const current = config.get<boolean>("autoCaptureOnPush", false);
  await config.update(
    "autoCaptureOnPush",
    !current,
    vscode.ConfigurationTarget.Global,
  );
  vscode.window.showInformationMessage(
    `SapphireAI auto-capture on push is now ${
      !current ? "ON" : "OFF"
    }. When on, every fully-pushed commit on a branch with an open PR is captured automatically -- no further action needed.`,
  );
}

/**
 * The actual capture work, shared by the manual command and the
 * automatic watcher: read the session transcript, build the manifest
 * for whatever changed against `base`, upload it. Returns null (never
 * throws for this) when there's genuinely nothing to capture -- no
 * transcript found, no changed files, or none of them were touched by
 * this session. Real failures (a bad token, a network error) still
 * throw, since those are worth surfacing either way.
 */
async function runCapture(
  repoRoot: string,
  token: string,
  owner: string,
  repo: string,
  prNumber: number,
  base: string,
): Promise<{ written: number; skippedFiles: string[] } | null> {
  const sessionPath = findMostRecentSession(repoRoot);
  if (!sessionPath) return null;

  const files = changedFiles(repoRoot, base);
  if (files.size === 0) return null;

  const jsonlContent = fs.readFileSync(sessionPath, "utf8");
  const session = parseSessionTranscript(jsonlContent);
  const { sections, skippedFiles }: {
    sections: BuiltSection[];
    skippedFiles: string[];
  } = buildManifest(session, repoRoot, files);
  if (sections.length === 0) return null;

  const result = await sendCapture(
    SUPABASE_URL,
    token,
    owner,
    repo,
    prNumber,
    sections,
  );
  return { written: result.written, skippedFiles };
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

  try {
    const outcome = await runCapture(
      repoRoot,
      token,
      identity.owner,
      identity.repo,
      prNumber,
      base,
    );
    if (outcome == null) {
      vscode.window.showInformationMessage(
        "Nothing to capture -- no session transcript found, no changed files against the base, " +
          "or none of the changed files were touched by this session.",
      );
      return;
    }
    const skippedNote = outcome.skippedFiles.length
      ? ` (${outcome.skippedFiles.length} file(s) skipped: ${
        outcome.skippedFiles.join(", ")
      })`
      : "";
    vscode.window.showInformationMessage(
      `Captured ${outcome.written} section(s) for ${identity.owner}/${identity.repo}#${prNumber}.${skippedNote}`,
    );
  } catch (e) {
    vscode.window.showErrorMessage(`Capture failed: ${e}`);
  }
}

/**
 * One poll tick of the auto-capture watcher -- a no-op almost every time
 * it runs, by design: it only actually captures when the setting is on,
 * a workspace is open, the current commit is fully pushed and hasn't
 * already been captured, and a PR exists for it. Every one of those is a
 * silent, expected "nothing to do yet" rather than an error.
 */
async function runAutoCaptureTick(
  context: vscode.ExtensionContext,
): Promise<void> {
  const enabled = vscode.workspace.getConfiguration("sapphireai").get<
    boolean
  >("autoCaptureOnPush", false);
  if (!enabled) return;

  const workspaceFolder = vscode.workspace.workspaceFolders?.[0];
  if (!workspaceFolder) return;
  const repoRoot = workspaceFolder.uri.fsPath;

  const identity = githubOwnerAndRepo(repoRoot);
  if (!identity) return;

  const pushedSha = currentHeadIfFullyPushed(repoRoot);
  if (!pushedSha) return; // nothing new pushed since the last check

  const stateKey = `sapphireai.lastCapturedSha.${identity.owner}/${identity.repo}`;
  if (context.workspaceState.get<string>(stateKey) === pushedSha) return; // already handled this exact commit

  const prNumber = currentPrNumber(repoRoot);
  if (prNumber == null) return; // no open PR yet -- check again next tick

  const token = await context.secrets.get(TOKEN_SECRET_KEY);
  if (!token) {
    if (!warnedNoTokenThisSession) {
      warnedNoTokenThisSession = true;
      vscode.window.showWarningMessage(
        'SapphireAI auto-capture is on, but no capture token is set. Run "SapphireAI: Set Capture Token" to actually start capturing.',
      );
    }
    return;
  }

  const configuredBase = vscode.workspace.getConfiguration("sapphireai").get<
    string
  >("baseRef");
  let base: string;
  try {
    base = resolveBaseRef(repoRoot, configuredBase);
  } catch {
    return; // same as "nothing to do yet" for the automatic path
  }

  try {
    const outcome = await runCapture(
      repoRoot,
      token,
      identity.owner,
      identity.repo,
      prNumber,
      base,
    );
    // Recorded regardless of outcome (including null) -- a PR with
    // nothing session-related to capture shouldn't be re-checked every
    // single tick until its next real push.
    await context.workspaceState.update(stateKey, pushedSha);
    if (outcome && outcome.written > 0) {
      vscode.window.showInformationMessage(
        `SapphireAI auto-captured ${outcome.written} section(s) for ${identity.owner}/${identity.repo}#${prNumber}.`,
      );
    }
  } catch (e) {
    // A real failure (bad token, network) -- don't mark this commit as
    // handled, so it's retried next tick instead of silently dropped.
    console.error("SapphireAI auto-capture failed:", e);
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
