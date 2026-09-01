// Read and write control plane for one GitHub pull request. Read-side data
// uses the repository-scoped GitHub App installation token whenever possible.
// Human actions use the signed-in user's GitHub OAuth token so approvals and
// merges are attributed to the actual reviewer, never to the SapphireAI App.

import {
  corsHeaders as baseCorsHeaders,
  getInstallationToken,
  GITHUB_APP_INSTALL_URL,
  jsonResponse as baseJsonResponse,
} from "../_shared/github_app.ts";
import {
  buildPullRequestStack,
  canRequestPullRequestReview,
  canSubmitPullRequestReview,
  GitHubCheckRun,
  GitHubCommitStatus,
  GitHubReview,
  githubWriteAccess,
  latestReviews,
  normalizeGates,
  normalizeRepositoryPermission,
  normalizeReviewerCandidates,
  StackPullRequestInput,
} from "../_shared/github_pr_control.ts";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const apiVersion = "2022-11-28";

const corsHeaders = {
  ...baseCorsHeaders,
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type, x-github-token",
};

function jsonResponse(body: unknown, status = 200): Response {
  const response = baseJsonResponse(body, status);
  for (const [name, value] of Object.entries(corsHeaders)) {
    response.headers.set(name, value);
  }
  return response;
}

type SupabaseUser = {
  identities?: {
    id?: string;
    provider?: string;
    identity_data?: { sub?: string };
  }[];
};

type GitHubViewer = { id: number; login: string };

type GitHubCollaborator = {
  login: string;
  avatar_url?: string | null;
  type?: string | null;
};

type GitHubPullRequest = StackPullRequestInput & {
  state: string;
  body?: string | null;
  mergeable: boolean | null;
  mergeable_state: string;
  rebaseable: boolean | null;
  merged: boolean;
  user: { login: string; avatar_url?: string | null };
  head: StackPullRequestInput["head"] & { sha: string };
  base: StackPullRequestInput["base"] & { sha: string };
  requested_reviewers?: { login: string; avatar_url?: string | null }[];
  auto_merge?: { merge_method?: string | null } | null;
  updated_at: string;
};

type GitHubRepository = {
  private: boolean;
  html_url: string;
  allow_merge_commit: boolean;
  allow_squash_merge: boolean;
  allow_rebase_merge: boolean;
  permissions?: {
    pull?: boolean;
    triage?: boolean;
    push?: boolean;
    maintain?: boolean;
    admin?: boolean;
  };
};

type BranchProtection = {
  required_status_checks?: {
    contexts?: string[];
    checks?: { context?: string }[];
  } | null;
  required_pull_request_reviews?: {
    required_approving_review_count?: number;
    dismiss_stale_reviews?: boolean;
    require_code_owner_reviews?: boolean;
  } | null;
};

type RequestBody = {
  action?: string;
  owner?: string;
  repo?: string;
  number?: number;
  event?: string;
  body?: string;
  mergeMethod?: string;
  expectedHeadSha?: string;
  reviewerLogins?: string[];
};

function validRepositoryPart(value: unknown): value is string {
  return typeof value === "string" && value.length > 0 && value.length <= 100 &&
    /^[A-Za-z0-9_.-]+$/.test(value);
}

function validSha(value: unknown): value is string {
  return typeof value === "string" && /^[a-f0-9]{40}$/i.test(value);
}

function githubRequest(
  url: string,
  token: string,
  init: RequestInit = {},
): Promise<Response> {
  return fetch(url, {
    ...init,
    headers: {
      Authorization: `Bearer ${token}`,
      Accept: "application/vnd.github+json",
      "X-GitHub-Api-Version": apiVersion,
      ...init.headers,
    },
  });
}

async function githubJson<T>(
  url: string,
  token: string,
  init: RequestInit = {},
): Promise<T> {
  const response = await githubRequest(url, token, init);
  if (!response.ok) {
    throw new GitHubApiError(response.status, await githubMessage(response));
  }
  return await response.json() as T;
}

async function paginatedGitHub<T>(url: string, token: string): Promise<T[]> {
  const items: T[] = [];
  let page = 1;
  while (true) {
    const separator = url.includes("?") ? "&" : "?";
    const batch = await githubJson<T[]>(
      `${url}${separator}per_page=100&page=${page}`,
      token,
    );
    items.push(...batch);
    if (batch.length < 100) return items;
    page += 1;
  }
}

class GitHubApiError extends Error {
  constructor(public status: number, message: string) {
    super(message);
    this.name = "GitHubApiError";
  }
}

async function githubMessage(response: Response): Promise<string> {
  try {
    const data = await response.json() as { message?: string };
    return data.message?.trim() || `GitHub API returned ${response.status}.`;
  } catch {
    return `GitHub API returned ${response.status}.`;
  }
}

async function authenticatedGitHubIdentityId(
  request: Request,
): Promise<string | null> {
  const authorization = request.headers.get("authorization");
  const apiKey = request.headers.get("apikey");
  if (!authorization?.startsWith("Bearer ") || !apiKey) return null;

  const response = await fetch(`${SUPABASE_URL}/auth/v1/user`, {
    headers: { Authorization: authorization, apikey: apiKey },
  });
  if (!response.ok) return null;
  const user = await response.json() as SupabaseUser;
  const identity = user.identities?.find((item) => item.provider === "github");
  return identity?.identity_data?.sub ?? identity?.id ?? null;
}

async function authenticateViewer(request: Request): Promise<
  {
    token: string;
    viewer: GitHubViewer;
    scopeHeader: string | null;
  } | Response
> {
  const identityId = await authenticatedGitHubIdentityId(request);
  if (identityId == null) {
    return jsonResponse({ error: "unauthenticated" }, 401);
  }
  const token = request.headers.get("x-github-token")?.trim();
  if (!token || token.length > 512) {
    return jsonResponse({ error: "github_reconnect_required" }, 401);
  }
  const response = await githubRequest("https://api.github.com/user", token);
  if (response.status === 401) {
    return jsonResponse({ error: "github_reconnect_required" }, 401);
  }
  if (!response.ok) {
    return jsonResponse({ error: "github_identity_unavailable" }, 502);
  }
  const viewer = await response.json() as GitHubViewer;
  if (`${viewer.id}` !== identityId) {
    return jsonResponse({ error: "github_identity_mismatch" }, 403);
  }
  return {
    token,
    viewer,
    scopeHeader: response.headers.get("x-oauth-scopes"),
  };
}

async function repositoryPermission(
  readToken: string,
  owner: string,
  repo: string,
  login: string,
  fallback: GitHubRepository["permissions"],
): Promise<string> {
  const response = await githubRequest(
    `https://api.github.com/repos/${owner}/${repo}/collaborators/${
      encodeURIComponent(login)
    }/permission`,
    readToken,
  );
  if (response.ok) {
    const data = await response.json() as { permission?: string };
    if (data.permission) return normalizeRepositoryPermission(data.permission);
  }
  if (fallback?.admin) return "admin";
  if (fallback?.maintain) return "maintain";
  if (fallback?.push) return "push";
  if (fallback?.triage) return "triage";
  if (fallback?.pull) return "pull";
  return "none";
}

async function optionalBranchProtection(
  primaryToken: string,
  fallbackToken: string,
  owner: string,
  repo: string,
  branch: string,
): Promise<BranchProtection | null> {
  const url = `https://api.github.com/repos/${owner}/${repo}/branches/${
    encodeURIComponent(branch)
  }/protection`;
  let response = await githubRequest(url, primaryToken);
  if (
    (response.status === 403 || response.status === 404) &&
    primaryToken !== fallbackToken
  ) {
    response = await githubRequest(url, fallbackToken);
  }
  if (response.status === 403 || response.status === 404) return null;
  if (!response.ok) return null;
  return await response.json() as BranchProtection;
}

async function githubJsonWithUserFallback<T>(
  url: string,
  primaryToken: string,
  userToken: string,
): Promise<T> {
  try {
    return await githubJson<T>(url, primaryToken);
  } catch (error) {
    if (primaryToken === userToken || !(error instanceof GitHubApiError)) {
      throw error;
    }
    return await githubJson<T>(url, userToken);
  }
}

async function paginatedGitHubWithUserFallback<T>(
  url: string,
  primaryToken: string,
  userToken: string,
): Promise<T[]> {
  try {
    return await paginatedGitHub<T>(url, primaryToken);
  } catch (error) {
    if (primaryToken === userToken || !(error instanceof GitHubApiError)) {
      throw error;
    }
    return await paginatedGitHub<T>(url, userToken);
  }
}

async function buildSnapshot(
  owner: string,
  repo: string,
  number: number,
  userToken: string,
  viewer: GitHubViewer,
  scopeHeader: string | null,
) {
  const installationToken = await getInstallationToken(owner, repo);
  const readToken = installationToken ?? userToken;
  const repositoryUrl = `https://api.github.com/repos/${owner}/${repo}`;
  const [pull, repository] = await Promise.all([
    githubJson<GitHubPullRequest>(
      `${repositoryUrl}/pulls/${number}`,
      readToken,
    ),
    githubJson<GitHubRepository>(repositoryUrl, readToken),
  ]);
  if (repository.private && installationToken == null) {
    throw new GitHubApiError(404, "not_installed");
  }

  const [checkData, statusData, reviews, openPulls, protection, permission] =
    await Promise.all([
      githubJsonWithUserFallback<{ check_runs: GitHubCheckRun[] }>(
        `${repositoryUrl}/commits/${pull.head.sha}/check-runs?filter=latest&per_page=100`,
        readToken,
        userToken,
      ).catch(() => ({ check_runs: [] })),
      githubJsonWithUserFallback<{ statuses: GitHubCommitStatus[] }>(
        `${repositoryUrl}/commits/${pull.head.sha}/status?per_page=100`,
        readToken,
        userToken,
      ).catch(() => ({ statuses: [] })),
      paginatedGitHub<GitHubReview>(
        `${repositoryUrl}/pulls/${number}/reviews`,
        readToken,
      ),
      paginatedGitHub<GitHubPullRequest>(
        `${repositoryUrl}/pulls?state=open&sort=created&direction=asc`,
        readToken,
      ),
      optionalBranchProtection(
        installationToken ?? userToken,
        userToken,
        owner,
        repo,
        pull.base.ref,
      ),
      repositoryPermission(
        installationToken ?? userToken,
        owner,
        repo,
        viewer.login,
        repository.permissions,
      ),
    ]);

  const requiredNames = protection == null ? null : new Set([
    ...(protection.required_status_checks?.contexts ?? []),
    ...(protection.required_status_checks?.checks ?? [])
      .map((check) => check.context)
      .filter((context): context is string => Boolean(context)),
  ]);
  const gates = normalizeGates(
    checkData.check_runs,
    statusData.statuses,
    requiredNames,
  );
  const reviewSummaries = latestReviews(reviews);
  const requiredApprovals = protection?.required_pull_request_reviews
    ?.required_approving_review_count ?? null;
  const approvalCount =
    reviewSummaries.filter((review) => review.state === "approved").length;
  const changesRequestedCount =
    reviewSummaries.filter((review) => review.state === "changes_requested")
      .length;
  const stack = buildPullRequestStack(
    openPulls,
    number,
    `${owner}/${repo}`,
  );
  const downstackCount =
    stack.filter((item) => item.relation === "downstack").length;

  const writeAccess = githubWriteAccess(scopeHeader, repository.private);
  // GitHub App user tokens use configured permissions rather than OAuth
  // scopes, so their X-OAuth-Scopes header is empty. Unknown capability is
  // allowed to reach GitHub; the operation itself remains authoritative.
  const writeScopeGranted = writeAccess !== "missing";
  const canMergePermission = ["push", "maintain", "admin"].includes(permission);
  const canRequestReview = canRequestPullRequestReview(
    permission,
    writeScopeGranted,
    pull.state,
    pull.merged,
  );
  const assignableReviewers = canRequestReview
    ? await paginatedGitHubWithUserFallback<GitHubCollaborator>(
      `${repositoryUrl}/collaborators?affiliation=all`,
      readToken,
      userToken,
    ).then((collaborators) =>
      normalizeReviewerCandidates(
        collaborators,
        viewer.login,
        pull.user.login,
      )
    ).catch(() => [])
    : [];
  const blockedReasons: string[] = [];
  if (pull.merged) {
    blockedReasons.push("Pull request is already merged.");
  } else if (pull.state !== "open") {
    blockedReasons.push("Pull request is closed.");
  }
  if (pull.draft) blockedReasons.push("Pull request is still a draft.");
  if (pull.mergeable === null) {
    blockedReasons.push("GitHub is still calculating mergeability.");
  }
  if (pull.mergeable === false || pull.mergeable_state === "dirty") {
    blockedReasons.push("The branch has merge conflicts.");
  }
  if (pull.mergeable_state === "behind") {
    blockedReasons.push("The branch must be updated with the base branch.");
  }
  if (downstackCount > 0) {
    blockedReasons.push(
      `${downstackCount} open downstack pull request${
        downstackCount === 1 ? "" : "s"
      } must merge first.`,
    );
  }
  const blockingGates = gates.filter((gate) =>
    gate.required === true &&
    (gate.state === "failure" || gate.state === "pending")
  );
  if (blockingGates.length > 0) {
    blockedReasons.push(
      `${blockingGates.length} required check${
        blockingGates.length === 1 ? "" : "s"
      } must finish successfully.`,
    );
  }
  if (requiredApprovals != null && approvalCount < requiredApprovals) {
    blockedReasons.push(
      `${requiredApprovals - approvalCount} required approval${
        requiredApprovals - approvalCount === 1 ? "" : "s"
      } remaining.`,
    );
  }
  if (changesRequestedCount > 0) {
    blockedReasons.push("A reviewer has requested changes.");
  }
  if (pull.mergeable_state === "blocked" && blockedReasons.length === 0) {
    blockedReasons.push(
      "GitHub reports that a repository rule is blocking merge.",
    );
  }
  if (!writeScopeGranted) {
    blockedReasons.push("Reconnect GitHub to grant pull request write access.");
  } else if (!canMergePermission) {
    blockedReasons.push(
      "Your GitHub repository role cannot merge this pull request.",
    );
  }

  const mergeMethods: string[] = [];
  if (repository.allow_squash_merge) mergeMethods.push("squash");
  if (repository.allow_merge_commit) mergeMethods.push("merge");
  if (repository.allow_rebase_merge) mergeMethods.push("rebase");

  return {
    pullRequest: {
      number: pull.number,
      title: pull.title,
      url: pull.html_url,
      state: pull.state,
      draft: pull.draft,
      merged: pull.merged,
      authorLogin: pull.user.login,
      headSha: pull.head.sha,
      headRef: pull.head.ref,
      baseRef: pull.base.ref,
      mergeable: pull.mergeable,
      mergeableState: pull.mergeable_state,
      rebaseable: pull.rebaseable,
      autoMergeEnabled: pull.auto_merge != null,
      updatedAt: pull.updated_at,
    },
    repository: {
      private: repository.private,
      url: repository.html_url,
      mergeMethods,
    },
    viewer: {
      login: viewer.login,
      permission,
      writeAccess,
      writeScopeGranted,
      canUpdateBranch: writeScopeGranted && canMergePermission &&
        pull.state === "open" && !pull.merged,
      canReview: canSubmitPullRequestReview(
        viewer.login,
        pull.user.login,
        permission,
        writeScopeGranted,
        pull.state,
        pull.merged,
      ),
      canRequestReview,
      canMerge: blockedReasons.length === 0 && pull.mergeable === true &&
        mergeMethods.length > 0,
    },
    gates,
    gateRequirementsKnown: protection != null,
    reviews: reviewSummaries,
    requestedReviewers: (pull.requested_reviewers ?? []).map((reviewer) => ({
      login: reviewer.login,
      avatarUrl: reviewer.avatar_url ?? null,
    })),
    assignableReviewers,
    reviewRequirements: {
      requiredApprovals,
      approvalCount,
      changesRequestedCount,
      dismissStaleReviews: protection?.required_pull_request_reviews
        ?.dismiss_stale_reviews ?? null,
      requireCodeOwnerReviews: protection?.required_pull_request_reviews
        ?.require_code_owner_reviews ?? null,
    },
    stack,
    blockedReasons,
    installUrl: GITHUB_APP_INSTALL_URL,
    fetchedAt: new Date().toISOString(),
  };
}

async function runAction(
  body: RequestBody,
  owner: string,
  repo: string,
  number: number,
  userToken: string,
  viewer: GitHubViewer,
  scopeHeader: string | null,
) {
  const snapshot = await buildSnapshot(
    owner,
    repo,
    number,
    userToken,
    viewer,
    scopeHeader,
  );
  const pull = snapshot.pullRequest;
  if (
    !validSha(body.expectedHeadSha) || body.expectedHeadSha !== pull.headSha
  ) {
    return jsonResponse(
      {
        error: "head_changed",
        message:
          "The pull request changed. Refresh its gates before continuing.",
      },
      409,
    );
  }
  if (snapshot.viewer.writeAccess === "missing") {
    return jsonResponse({ error: "github_write_scope_required" }, 403);
  }

  const pullUrl =
    `https://api.github.com/repos/${owner}/${repo}/pulls/${number}`;
  if (body.action === "request_reviewers") {
    if (!snapshot.viewer.canRequestReview) {
      return jsonResponse(
        {
          error: "review_request_not_allowed",
          message:
            "GitHub requires repository write access to request reviewers.",
        },
        403,
      );
    }
    if (!Array.isArray(body.reviewerLogins)) {
      return jsonResponse({ error: "invalid_reviewers" }, 400);
    }
    const candidateByLogin = new Map(
      snapshot.assignableReviewers.map((reviewer) => [
        reviewer.login.toLowerCase(),
        reviewer.login,
      ]),
    );
    const selected = [
      ...new Set(
        body.reviewerLogins.map((login) =>
          typeof login === "string" ? login.trim().toLowerCase() : ""
        ),
      ),
    ].filter(Boolean);
    if (selected.length === 0 || selected.length > 15) {
      return jsonResponse(
        {
          error: "invalid_reviewers",
          message: "Choose between 1 and 15 eligible reviewers.",
        },
        400,
      );
    }
    const unknown = selected.filter((login) => !candidateByLogin.has(login));
    if (unknown.length > 0) {
      return jsonResponse(
        {
          error: "reviewer_not_eligible",
          message:
            "One or more selected accounts no longer have repository access.",
        },
        422,
      );
    }
    const alreadyRequested = new Set(
      snapshot.requestedReviewers.map((reviewer) =>
        reviewer.login.toLowerCase()
      ),
    );
    const reviewers = selected
      .filter((login) => !alreadyRequested.has(login))
      .map((login) => candidateByLogin.get(login)!);
    if (reviewers.length === 0) {
      return jsonResponse(
        {
          error: "review_already_requested",
          message: "Those reviewers already have a pending request.",
        },
        409,
      );
    }
    const updatedPull = await githubJson<GitHubPullRequest>(
      `${pullUrl}/requested_reviewers`,
      userToken,
      {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ reviewers }),
      },
    );
    return jsonResponse({
      message: `Review requested from ${reviewers.length} ${
        reviewers.length === 1 ? "person" : "people"
      } on GitHub.`,
      snapshot: {
        ...snapshot,
        requestedReviewers: (updatedPull.requested_reviewers ?? []).map(
          (reviewer) => ({
            login: reviewer.login,
            avatarUrl: reviewer.avatar_url ?? null,
          }),
        ),
        fetchedAt: new Date().toISOString(),
      },
    });
  }

  if (body.action === "review") {
    if (!snapshot.viewer.canReview) {
      return jsonResponse(
        {
          error: "review_not_allowed",
          message:
            "GitHub does not allow this account to review the pull request.",
        },
        403,
      );
    }
    const event = body.event?.toUpperCase();
    if (event !== "APPROVE" && event !== "REQUEST_CHANGES") {
      return jsonResponse({ error: "invalid_review_event" }, 400);
    }
    const reviewBody = body.body?.trim() ?? "";
    if (
      reviewBody.length > 5000 || (event === "REQUEST_CHANGES" && !reviewBody)
    ) {
      return jsonResponse(
        {
          error: "invalid_review_body",
          message:
            "Change requests require a message of 5,000 characters or fewer.",
        },
        400,
      );
    }
    await githubJson(
      `${pullUrl}/reviews`,
      userToken,
      {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ event, body: reviewBody }),
      },
    );
    return jsonResponse({
      message: event === "APPROVE"
        ? "Approval submitted to GitHub."
        : "Change request submitted to GitHub.",
      snapshot: await buildSnapshot(
        owner,
        repo,
        number,
        userToken,
        viewer,
        scopeHeader,
      ),
    });
  }

  if (body.action === "update_branch") {
    if (!snapshot.viewer.canUpdateBranch) {
      return jsonResponse(
        {
          error: "update_not_allowed",
          message: "Your GitHub repository role cannot update this branch.",
        },
        403,
      );
    }
    await githubJson(
      `${pullUrl}/update-branch`,
      userToken,
      {
        method: "PUT",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ expected_head_sha: pull.headSha }),
      },
    );
    return jsonResponse({
      message: "Branch update requested on GitHub.",
      snapshot: await buildSnapshot(
        owner,
        repo,
        number,
        userToken,
        viewer,
        scopeHeader,
      ),
    });
  }

  if (body.action === "merge") {
    if (!snapshot.viewer.canMerge) {
      return jsonResponse(
        {
          error: "merge_blocked",
          message: snapshot.blockedReasons.join(" ") ||
            "GitHub does not allow this merge.",
        },
        409,
      );
    }
    const mergeMethod = body.mergeMethod;
    if (
      !mergeMethod || !snapshot.repository.mergeMethods.includes(mergeMethod)
    ) {
      return jsonResponse({ error: "invalid_merge_method" }, 400);
    }
    const result = await githubJson<
      { merged: boolean; message: string; sha?: string }
    >(
      `${pullUrl}/merge`,
      userToken,
      {
        method: "PUT",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ sha: pull.headSha, merge_method: mergeMethod }),
      },
    );
    return jsonResponse({
      merged: result.merged,
      message: result.message,
      sha: result.sha ?? null,
    });
  }

  return jsonResponse({ error: "unsupported_action" }, 400);
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response(null, { headers: corsHeaders });
  }
  if (request.method !== "POST") {
    return jsonResponse({ error: "method_not_allowed" }, 405);
  }
  const authenticated = await authenticateViewer(request);
  if (authenticated instanceof Response) return authenticated;

  let body: RequestBody;
  try {
    body = await request.json() as RequestBody;
  } catch {
    return jsonResponse({ error: "invalid_json" }, 400);
  }
  if (
    !validRepositoryPart(body.owner) || !validRepositoryPart(body.repo) ||
    !Number.isInteger(body.number) || body.number! <= 0
  ) {
    return jsonResponse({ error: "invalid_pull_request" }, 400);
  }
  const action = body.action ?? "status";
  const owner = body.owner;
  const repo = body.repo;
  const number = body.number!;

  try {
    if (action === "status") {
      return jsonResponse({
        snapshot: await buildSnapshot(
          owner,
          repo,
          number,
          authenticated.token,
          authenticated.viewer,
          authenticated.scopeHeader,
        ),
      });
    }
    return await runAction(
      { ...body, action },
      owner,
      repo,
      number,
      authenticated.token,
      authenticated.viewer,
      authenticated.scopeHeader,
    );
  } catch (error) {
    if (error instanceof GitHubApiError) {
      if (error.message === "not_installed") {
        return jsonResponse(
          { error: "not_installed", installUrl: GITHUB_APP_INSTALL_URL },
          404,
        );
      }
      const status = [400, 401, 403, 404, 405, 409, 422].includes(error.status)
        ? error.status
        : 502;
      return jsonResponse(
        { error: "github_api_error", message: error.message },
        status,
      );
    }
    console.error("github-pr-control failed", error);
    return jsonResponse(
      {
        error: "control_unavailable",
        message: "GitHub controls are temporarily unavailable.",
      },
      500,
    );
  }
});
