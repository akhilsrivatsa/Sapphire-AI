// Small git/GitHub helpers -- no external git library, just shelling out
// to the `git` and `gh` CLIs a developer already has installed, same
// approach `capture/bin/diffstate_capture.dart` already takes.

import { execFileSync } from "child_process";

/**
 * Every file path (relative to `repoRoot`) that differs between `base`
 * and the current working tree -- covers both committed and
 * not-yet-committed changes, since a session's edits are often still
 * uncommitted when this runs.
 */
export function changedFiles(repoRoot: string, base: string): Set<string> {
  const output = execFileSync("git", ["diff", "--name-only", base], {
    cwd: repoRoot,
    encoding: "utf8",
  });
  return new Set(
    output.split("\n").map((line) => line.trim()).filter((line) =>
      line.length > 0
    ),
  );
}

/**
 * Resolves the real base commit to diff against. If the caller
 * configured one explicitly (`sapphireai.baseRef`), that's used as-is --
 * getting this wrong (using a branch's current tip instead of the actual
 * fork point) is exactly the mistake that polluted a real capture with
 * unrelated files earlier in this project's history (see
 * docs/changes/0036-capture-tokens.md). Otherwise this computes the real
 * merge-base against whichever of origin/main or origin/master exists,
 * which is always correct regardless of how far the remote branch has
 * moved since.
 */
export function resolveBaseRef(
  repoRoot: string,
  configuredBase?: string,
): string {
  if (configuredBase && configuredBase.trim()) return configuredBase.trim();

  for (const candidate of ["origin/main", "origin/master"]) {
    try {
      return execFileSync("git", ["merge-base", "HEAD", candidate], {
        cwd: repoRoot,
        encoding: "utf8",
      }).trim();
    } catch {
      continue;
    }
  }
  throw new Error(
    "Could not determine a base commit against origin/main or origin/master. " +
      "Set the \"sapphireai.baseRef\" setting to the exact commit this branch forked from.",
  );
}

/** Parses `owner`/`repo` out of the `origin` remote's URL, if it's GitHub. */
export function githubOwnerAndRepo(
  repoRoot: string,
): { owner: string; repo: string } | null {
  let remoteUrl: string;
  try {
    remoteUrl = execFileSync("git", ["remote", "get-url", "origin"], {
      cwd: repoRoot,
      encoding: "utf8",
    }).trim();
  } catch {
    return null;
  }
  const match = remoteUrl.match(/github\.com[:/]([^/]+)\/([^/.]+?)(\.git)?$/);
  if (!match) return null;
  return { owner: match[1], repo: match[2] };
}

/**
 * The current commit's SHA, but only if it's fully pushed -- i.e. HEAD
 * is identical to its upstream remote-tracking branch. Null if there's
 * no upstream configured, or HEAD is ahead/behind it (a push is still
 * needed). Used by auto-capture to know "is there a real pushed commit
 * to capture right now", not just "did something change locally".
 */
export function currentHeadIfFullyPushed(repoRoot: string): string | null {
  try {
    const head = execFileSync("git", ["rev-parse", "HEAD"], {
      cwd: repoRoot,
      encoding: "utf8",
    }).trim();
    const upstream = execFileSync("git", ["rev-parse", "@{u}"], {
      cwd: repoRoot,
      encoding: "utf8",
    }).trim();
    return head === upstream ? head : null;
  } catch {
    return null;
  }
}

/**
 * The PR number for the current branch, via the GitHub CLI (`gh`) if
 * it's installed and this branch has an open PR -- null if either isn't
 * true, in which case the caller should ask the person directly rather
 * than guess.
 */
export function currentPrNumber(repoRoot: string): number | null {
  try {
    const output = execFileSync(
      "gh",
      ["pr", "view", "--json", "number", "-q", ".number"],
      { cwd: repoRoot, encoding: "utf8" },
    ).trim();
    const parsed = parseInt(output, 10);
    return Number.isNaN(parsed) ? null : parsed;
  } catch {
    return null;
  }
}
