// Reads and writes a pull request's conversation: the top-level PR comments
// plus inline comments left on specific diff lines, grouped into threads
// with their replies. Read-side data uses the repository-scoped GitHub App
// installation token whenever possible, same as github-pr-control. Every
// write (a new comment, a reply, resolving/unresolving a thread) uses the
// signed-in user's own GitHub OAuth token, so GitHub attributes it to the
// human, never to the SapphireAI App.
//
// One real wrinkle: GitHub's REST API has no idea whether a thread is
// resolved -- that's only exposed through GitHub's GraphQL API. So thread
// content (who said what, when, on which line) comes from REST, same as
// everywhere else in this codebase, and thread resolution state comes from
// one small GraphQL query, correlated back to the REST threads by matching
// each thread's first comment id.

import {
  corsHeaders as baseCorsHeaders,
  getInstallationToken,
  GITHUB_APP_INSTALL_URL,
  jsonResponse as baseJsonResponse,
} from "../_shared/github_app.ts";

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

type GitHubRepository = { private: boolean };

type GitHubAuthor = { login: string; avatar_url?: string | null };

// A GitHub "issue comment" -- a top-level PR conversation comment, not tied
// to any file or line.
type GitHubIssueComment = {
  id: number;
  user: GitHubAuthor | null;
  body: string;
  created_at: string;
  updated_at: string;
  html_url: string;
};

// A GitHub "review comment" -- an inline comment tied to a file and line.
// `in_reply_to_id` is set on every comment after the first one in a thread.
type GitHubReviewComment = {
  id: number;
  in_reply_to_id?: number;
  user: GitHubAuthor | null;
  body: string;
  path: string;
  line: number | null;
  original_line: number | null;
  side?: string | null;
  created_at: string;
  updated_at: string;
  html_url: string;
};

type CommentPerson = { login: string; avatarUrl: string | null };

type NormalizedComment = {
  id: string;
  author: CommentPerson;
  body: string;
  createdAt: string;
  updatedAt: string;
  url: string;
};

type NormalizedThread = NormalizedComment & {
  kind: "issue" | "review";
  filePath: string | null;
  line: number | null;
  side: "LEFT" | "RIGHT" | null;
  resolved: boolean | null;
  resolvedBy: string | null;
  graphqlThreadId: string | null;
  replies: NormalizedComment[];
};

type RequestBody = {
  action?: string;
  owner?: string;
  repo?: string;
  number?: number;
  body?: string;
  filePath?: string | null;
  line?: number | null;
  side?: "LEFT" | "RIGHT" | null;
  commitSha?: string;
  commentId?: number;
  threadId?: string;
};

function validRepositoryPart(value: unknown): value is string {
  return typeof value === "string" && value.length > 0 && value.length <= 100 &&
    /^[A-Za-z0-9_.-]+$/.test(value);
}

function validSha(value: unknown): value is string {
  return typeof value === "string" && /^[a-f0-9]{40}$/i.test(value);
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

// GitHub's GraphQL endpoint is one URL for every query/mutation -- the
// operation itself lives in the request body, not the path.
async function githubGraphQL<T>(
  query: string,
  variables: Record<string, unknown>,
  token: string,
): Promise<T> {
  const response = await fetch("https://api.github.com/graphql", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${token}`,
      "Content-Type": "application/json",
      Accept: "application/vnd.github+json",
    },
    body: JSON.stringify({ query, variables }),
  });
  if (!response.ok) {
    throw new GitHubApiError(response.status, await githubMessage(response));
  }
  const data = await response.json() as {
    data?: T;
    errors?: { message: string }[];
  };
  if (data.errors?.length) {
    throw new GitHubApiError(502, data.errors.map((e) => e.message).join("; "));
  }
  return data.data as T;
}

type ReviewThreadNode = {
  id: string;
  isResolved: boolean;
  resolvedBy: { login: string } | null;
  comments: { nodes: { databaseId: number | null }[] };
};

// Fetches every review thread's resolution state via GraphQL, keyed by the
// REST id of the first comment in that thread -- the join key back to the
// REST-fetched comment content.
async function fetchThreadResolutions(
  owner: string,
  repo: string,
  number: number,
  token: string,
): Promise<
  Map<
    number,
    { graphqlThreadId: string; resolved: boolean; resolvedBy: string | null }
  >
> {
  const query = `
    query($owner: String!, $repo: String!, $number: Int!, $after: String) {
      repository(owner: $owner, name: $repo) {
        pullRequest(number: $number) {
          reviewThreads(first: 100, after: $after) {
            pageInfo { hasNextPage endCursor }
            nodes {
              id
              isResolved
              resolvedBy { login }
              comments(first: 1) { nodes { databaseId } }
            }
          }
        }
      }
    }
  `;
  const byFirstCommentId = new Map<
    number,
    { graphqlThreadId: string; resolved: boolean; resolvedBy: string | null }
  >();
  let after: string | null = null;
  while (true) {
    const data: {
      repository: {
        pullRequest: {
          reviewThreads: {
            pageInfo: { hasNextPage: boolean; endCursor: string | null };
            nodes: ReviewThreadNode[];
          };
        };
      };
    } = await githubGraphQL(query, { owner, repo, number, after }, token);
    const { nodes, pageInfo } = data.repository.pullRequest.reviewThreads;
    for (const node of nodes) {
      const firstCommentId = node.comments.nodes[0]?.databaseId;
      if (firstCommentId == null) continue;
      byFirstCommentId.set(firstCommentId, {
        graphqlThreadId: node.id,
        resolved: node.isResolved,
        resolvedBy: node.resolvedBy?.login ?? null,
      });
    }
    if (!pageInfo.hasNextPage) break;
    after = pageInfo.endCursor;
  }
  return byFirstCommentId;
}

function normalizedPerson(author: GitHubAuthor | null): CommentPerson {
  return {
    login: author?.login ?? "ghost",
    avatarUrl: author?.avatar_url ?? null,
  };
}

async function listThreads(
  owner: string,
  repo: string,
  number: number,
  readToken: string,
  userToken: string,
): Promise<NormalizedThread[]> {
  const repositoryUrl = `https://api.github.com/repos/${owner}/${repo}`;
  const [issueComments, reviewComments, resolutions] = await Promise.all([
    paginatedGitHub<GitHubIssueComment>(
      `${repositoryUrl}/issues/${number}/comments`,
      readToken,
    ),
    paginatedGitHub<GitHubReviewComment>(
      `${repositoryUrl}/pulls/${number}/comments`,
      readToken,
    ),
    // Resolution state needs the viewer's own token -- GitHub's GraphQL
    // schema for this ignores App installation tokens' repository scoping
    // in a way that isn't worth relying on, so always ask as the human.
    fetchThreadResolutions(owner, repo, number, userToken).catch(() =>
      new Map<
        number,
        {
          graphqlThreadId: string;
          resolved: boolean;
          resolvedBy: string | null;
        }
      >()
    ),
  ]);

  const issueThreads: NormalizedThread[] = issueComments.map((comment) => ({
    id: `issue:${comment.id}`,
    kind: "issue",
    author: normalizedPerson(comment.user),
    body: comment.body,
    createdAt: comment.created_at,
    updatedAt: comment.updated_at,
    filePath: null,
    line: null,
    side: null,
    resolved: null,
    resolvedBy: null,
    graphqlThreadId: null,
    url: comment.html_url,
    replies: [],
  }));

  // Every review comment after the first in a thread carries
  // `in_reply_to_id` pointing at that thread's opening comment -- group on
  // that rather than assuming any particular ordering in the response.
  const topLevel = reviewComments.filter((comment) => !comment.in_reply_to_id);
  const repliesByParentId = new Map<number, GitHubReviewComment[]>();
  for (const comment of reviewComments) {
    if (!comment.in_reply_to_id) continue;
    const existing = repliesByParentId.get(comment.in_reply_to_id) ?? [];
    existing.push(comment);
    repliesByParentId.set(comment.in_reply_to_id, existing);
  }

  const reviewThreads: NormalizedThread[] = topLevel
    .sort((a, b) => a.created_at.localeCompare(b.created_at))
    .map((comment) => {
      const resolution = resolutions.get(comment.id) ?? null;
      const replies = (repliesByParentId.get(comment.id) ?? [])
        .sort((a, b) => a.created_at.localeCompare(b.created_at))
        .map((reply) => ({
          id: `review:${reply.id}`,
          author: normalizedPerson(reply.user),
          body: reply.body,
          createdAt: reply.created_at,
          updatedAt: reply.updated_at,
          url: reply.html_url,
        }));
      return {
        id: `review:${comment.id}`,
        kind: "review" as const,
        author: normalizedPerson(comment.user),
        body: comment.body,
        createdAt: comment.created_at,
        updatedAt: comment.updated_at,
        filePath: comment.path,
        line: comment.line ?? comment.original_line,
        side: comment.side === "LEFT" ? "LEFT" as const : "RIGHT" as const,
        resolved: resolution?.resolved ?? false,
        resolvedBy: resolution?.resolvedBy ?? null,
        graphqlThreadId: resolution?.graphqlThreadId ?? null,
        url: comment.html_url,
        replies,
      };
    });

  return [...issueThreads, ...reviewThreads].sort((a, b) =>
    a.createdAt.localeCompare(b.createdAt)
  );
}

async function runAction(
  body: RequestBody,
  owner: string,
  repo: string,
  number: number,
  userToken: string,
): Promise<Response> {
  const installationToken = await getInstallationToken(owner, repo);
  const readToken = installationToken ?? userToken;
  const repositoryUrl = `https://api.github.com/repos/${owner}/${repo}`;
  const repository = await githubJson<GitHubRepository>(
    repositoryUrl,
    readToken,
  );
  if (repository.private && installationToken == null) {
    throw new GitHubApiError(404, "not_installed");
  }

  if (body.action === "list") {
    return jsonResponse({
      threads: await listThreads(owner, repo, number, readToken, userToken),
    });
  }

  if (body.action === "create") {
    const text = body.body?.trim() ?? "";
    if (!text || text.length > 65536) {
      return jsonResponse({ error: "invalid_comment_body" }, 400);
    }
    if (body.filePath) {
      // Inline comment on a specific diff line -- needs the commit the
      // diff line belongs to.
      if (!validSha(body.commitSha)) {
        return jsonResponse({ error: "invalid_commit_sha" }, 400);
      }
      if (!Number.isInteger(body.line) || body.line! <= 0) {
        return jsonResponse({ error: "invalid_line" }, 400);
      }
      const created = await githubJson<GitHubReviewComment>(
        `${repositoryUrl}/pulls/${number}/comments`,
        userToken,
        {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            body: text,
            commit_id: body.commitSha,
            path: body.filePath,
            line: body.line,
            side: body.side === "LEFT" ? "LEFT" : "RIGHT",
          }),
        },
      );
      return jsonResponse({
        message: "Comment posted to GitHub.",
        threadId: `review:${created.id}`,
      });
    }
    const created = await githubJson<GitHubIssueComment>(
      `${repositoryUrl}/issues/${number}/comments`,
      userToken,
      {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ body: text }),
      },
    );
    return jsonResponse({
      message: "Comment posted to GitHub.",
      threadId: `issue:${created.id}`,
    });
  }

  if (body.action === "reply") {
    const text = body.body?.trim() ?? "";
    if (!text || text.length > 65536) {
      return jsonResponse({ error: "invalid_comment_body" }, 400);
    }
    if (!Number.isInteger(body.commentId) || body.commentId! <= 0) {
      return jsonResponse({ error: "invalid_comment_id" }, 400);
    }
    const created = await githubJson<GitHubReviewComment>(
      `${repositoryUrl}/pulls/${number}/comments/${body.commentId}/replies`,
      userToken,
      {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ body: text }),
      },
    );
    return jsonResponse({
      message: "Reply posted to GitHub.",
      replyId: `review:${created.id}`,
    });
  }

  if (body.action === "resolve_thread" || body.action === "unresolve_thread") {
    if (!body.threadId || typeof body.threadId !== "string") {
      return jsonResponse({ error: "invalid_thread_id" }, 400);
    }
    const mutationName = body.action === "resolve_thread"
      ? "resolveReviewThread"
      : "unresolveReviewThread";
    const mutation = `
      mutation($threadId: ID!) {
        ${mutationName}(input: { threadId: $threadId }) {
          thread { id isResolved }
        }
      }
    `;
    // Resolving/unresolving is always the signed-in human's own action.
    await githubGraphQL(mutation, { threadId: body.threadId }, userToken);
    return jsonResponse({
      message: body.action === "resolve_thread"
        ? "Thread resolved on GitHub."
        : "Thread reopened on GitHub.",
    });
  }

  return jsonResponse({ error: "unsupported_action" }, 400);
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

async function authenticateViewer(
  request: Request,
): Promise<{ token: string } | Response> {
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
  return { token };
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

  try {
    return await runAction(
      body,
      body.owner,
      body.repo,
      body.number!,
      authenticated.token,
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
    console.error("github-pr-comments failed", error);
    return jsonResponse(
      {
        error: "comments_unavailable",
        message: "GitHub comments are temporarily unavailable.",
      },
      500,
    );
  }
});
