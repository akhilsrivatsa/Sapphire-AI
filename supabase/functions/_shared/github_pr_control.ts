export type GateState =
  | "success"
  | "pending"
  | "failure"
  | "neutral"
  | "skipped";

export type GitHubWriteAccess = "granted" | "missing" | "unknown";

export function normalizeRepositoryPermission(permission: string): string {
  switch (permission.toLowerCase()) {
    case "write":
      return "push";
    case "read":
      return "pull";
    default:
      return permission.toLowerCase();
  }
}

export function canSubmitPullRequestReview(
  viewerLogin: string,
  authorLogin: string,
  permission: string,
  writeScopeGranted: boolean,
  pullState: string,
  merged: boolean,
): boolean {
  return writeScopeGranted && permission !== "none" && pullState === "open" &&
    !merged && viewerLogin.toLowerCase() !== authorLogin.toLowerCase();
}

export function canRequestPullRequestReview(
  permission: string,
  writeScopeGranted: boolean,
  pullState: string,
  merged: boolean,
): boolean {
  return writeScopeGranted &&
    ["push", "maintain", "admin"].includes(permission) &&
    pullState === "open" && !merged;
}

export type GitHubReviewerCandidateInput = {
  login: string;
  avatar_url?: string | null;
  type?: string | null;
};

export type GitHubReviewerCandidate = {
  login: string;
  avatarUrl: string | null;
};

export function normalizeReviewerCandidates(
  collaborators: GitHubReviewerCandidateInput[],
  viewerLogin: string,
  authorLogin: string,
): GitHubReviewerCandidate[] {
  const excludedLogins = new Set([
    viewerLogin.toLowerCase(),
    authorLogin.toLowerCase(),
  ]);
  const candidates = new Map<string, GitHubReviewerCandidate>();
  for (const collaborator of collaborators) {
    const login = collaborator.login?.trim();
    const key = login?.toLowerCase();
    if (
      !login || !key || collaborator.type === "Bot" || excludedLogins.has(key)
    ) {
      continue;
    }
    candidates.set(key, {
      login,
      avatarUrl: collaborator.avatar_url ?? null,
    });
  }
  return [...candidates.values()].sort((left, right) =>
    left.login.localeCompare(right.login)
  );
}

export function githubWriteAccess(
  scopeHeader: string | null,
  privateRepository: boolean,
): GitHubWriteAccess {
  if (scopeHeader == null || scopeHeader.trim() === "") return "unknown";
  const scopes = new Set(
    scopeHeader.split(",").map((scope) => scope.trim()).filter(Boolean),
  );
  if (scopes.has("repo")) return "granted";
  if (!privateRepository && scopes.has("public_repo")) return "granted";
  return "missing";
}

export type NormalizedGate = {
  name: string;
  state: GateState;
  description: string | null;
  detailsUrl: string | null;
  required: boolean | null;
  source: "check" | "status";
};

export type GitHubCheckRun = {
  name: string;
  status: string;
  conclusion?: string | null;
  details_url?: string | null;
  output?: { title?: string | null; summary?: string | null } | null;
};

export type GitHubCommitStatus = {
  context: string;
  state: string;
  description?: string | null;
  target_url?: string | null;
};

export type GitHubReview = {
  id: number;
  state: string;
  submitted_at?: string | null;
  user?: { login?: string | null; avatar_url?: string | null } | null;
};

export type NormalizedReview = {
  id: number;
  login: string;
  avatarUrl: string | null;
  state: "approved" | "changes_requested" | "commented" | "dismissed";
  submittedAt: string | null;
};

export type StackPullRequestInput = {
  number: number;
  title: string;
  draft: boolean;
  html_url: string;
  head: { ref: string; repo?: { full_name?: string | null } | null };
  base: { ref: string; repo?: { full_name?: string | null } | null };
};

export type StackPullRequest = {
  number: number;
  title: string;
  draft: boolean;
  url: string;
  headRef: string;
  baseRef: string;
  relation: "downstack" | "current" | "upstack";
  depth: number;
};

const successfulConclusions = new Set(["success"]);
const neutralConclusions = new Set(["neutral"]);
const skippedConclusions = new Set(["skipped"]);

function checkState(check: GitHubCheckRun): GateState {
  if (check.status !== "completed") return "pending";
  const conclusion = check.conclusion?.toLowerCase() ?? "";
  if (successfulConclusions.has(conclusion)) return "success";
  if (neutralConclusions.has(conclusion)) return "neutral";
  if (skippedConclusions.has(conclusion)) return "skipped";
  return "failure";
}

function statusState(status: GitHubCommitStatus): GateState {
  switch (status.state.toLowerCase()) {
    case "success":
      return "success";
    case "pending":
      return "pending";
    default:
      return "failure";
  }
}

export function normalizeGates(
  checkRuns: GitHubCheckRun[],
  statuses: GitHubCommitStatus[],
  requiredNames: Set<string> | null,
): NormalizedGate[] {
  const gates = new Map<string, NormalizedGate>();
  const requiredByKey = requiredNames == null
    ? null
    : new Map([...requiredNames].map((name) => [name.toLowerCase(), name]));
  for (const check of checkRuns) {
    const name = check.name.trim();
    if (!name) continue;
    gates.set(name.toLowerCase(), {
      name,
      state: checkState(check),
      description: check.output?.title?.trim() || null,
      detailsUrl: check.details_url ?? null,
      required: requiredByKey == null
        ? null
        : requiredByKey.has(name.toLowerCase()),
      source: "check",
    });
  }
  for (const status of statuses) {
    const name = status.context.trim();
    if (!name || gates.has(name.toLowerCase())) continue;
    gates.set(name.toLowerCase(), {
      name,
      state: statusState(status),
      description: status.description?.trim() || null,
      detailsUrl: status.target_url ?? null,
      required: requiredByKey == null
        ? null
        : requiredByKey.has(name.toLowerCase()),
      source: "status",
    });
  }
  for (const [key, name] of requiredByKey ?? []) {
    if (gates.has(key)) continue;
    gates.set(key, {
      name,
      state: "pending",
      description: "Waiting for this required check to report.",
      detailsUrl: null,
      required: true,
      source: "status",
    });
  }
  return [...gates.values()].sort((left, right) => {
    const requiredOrder = Number(right.required === true) -
      Number(left.required === true);
    if (requiredOrder !== 0) return requiredOrder;
    const stateOrder = gatePriority(left.state) - gatePriority(right.state);
    return stateOrder !== 0 ? stateOrder : left.name.localeCompare(right.name);
  });
}

function gatePriority(state: GateState): number {
  switch (state) {
    case "failure":
      return 0;
    case "pending":
      return 1;
    case "success":
      return 2;
    case "neutral":
      return 3;
    case "skipped":
      return 4;
  }
}

export function latestReviews(reviews: GitHubReview[]): NormalizedReview[] {
  const latestByLogin = new Map<string, NormalizedReview>();
  const sorted = [...reviews].sort((left, right) =>
    (left.submitted_at ?? "").localeCompare(right.submitted_at ?? "") ||
    left.id - right.id
  );
  for (const review of sorted) {
    const login = review.user?.login?.trim();
    if (!login) continue;
    const state = normalizedReviewState(review.state);
    if (state == null || state === "pending") continue;
    const key = login.toLowerCase();
    const existing = latestByLogin.get(key);
    if (
      state === "commented" && existing != null &&
      existing.state !== "commented"
    ) {
      continue;
    }
    latestByLogin.set(key, {
      id: review.id,
      login,
      avatarUrl: review.user?.avatar_url ?? null,
      state,
      submittedAt: review.submitted_at ?? null,
    });
  }
  return [...latestByLogin.values()].sort((left, right) =>
    left.login.localeCompare(right.login)
  );
}

function normalizedReviewState(
  state: string,
): NormalizedReview["state"] | "pending" | null {
  switch (state.toUpperCase()) {
    case "APPROVED":
      return "approved";
    case "CHANGES_REQUESTED":
      return "changes_requested";
    case "COMMENTED":
      return "commented";
    case "DISMISSED":
      return "dismissed";
    case "PENDING":
      return "pending";
    default:
      return null;
  }
}

export function buildPullRequestStack(
  pullRequests: StackPullRequestInput[],
  currentNumber: number,
  repositoryFullName: string,
): StackPullRequest[] {
  const current = pullRequests.find((pull) => pull.number === currentNumber);
  if (current == null) return [];
  const repositoryKey = repositoryFullName.toLowerCase();
  const sameRepository = pullRequests.filter((pull) =>
    pull.base.repo?.full_name?.toLowerCase() === repositoryKey &&
    pull.head.repo?.full_name?.toLowerCase() === repositoryKey
  );

  const downstack: StackPullRequestInput[] = [];
  const visited = new Set<number>([current.number]);
  let cursor = current;
  while (cursor.base.repo?.full_name?.toLowerCase() === repositoryKey) {
    const parent = sameRepository.find((candidate) =>
      !visited.has(candidate.number) && candidate.head.ref === cursor.base.ref
    );
    if (parent == null) break;
    downstack.unshift(parent);
    visited.add(parent.number);
    cursor = parent;
  }

  const result: StackPullRequest[] = downstack.map((pull, index) =>
    stackItem(pull, "downstack", index)
  );
  result.push(stackItem(current, "current", downstack.length));

  function addChildren(parent: StackPullRequestInput, depth: number) {
    const children = sameRepository
      .filter((candidate) =>
        !visited.has(candidate.number) && candidate.base.ref === parent.head.ref
      )
      .sort((left, right) => left.number - right.number);
    for (const child of children) {
      visited.add(child.number);
      result.push(stackItem(child, "upstack", depth));
      addChildren(child, depth + 1);
    }
  }

  addChildren(current, downstack.length + 1);
  return result;
}

function stackItem(
  pull: StackPullRequestInput,
  relation: StackPullRequest["relation"],
  depth: number,
): StackPullRequest {
  return {
    number: pull.number,
    title: pull.title,
    draft: pull.draft,
    url: pull.html_url,
    headRef: pull.head.ref,
    baseRef: pull.base.ref,
    relation,
    depth,
  };
}
