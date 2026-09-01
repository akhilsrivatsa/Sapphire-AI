// Returns the repositories and open pull requests available to the signed-in
// GitHub user. Private repository data comes only from SapphireAI GitHub App
// installations. The narrow GitHub OAuth token also discovers public
// repositories the viewer owns or collaborates on; it is never persisted or
// returned.

import { create, getNumericDate } from 'https://deno.land/x/djwt@v3.0.2/mod.ts';
import {
  githubRepositoryKey,
  repositoryPermissionAllowsRead,
  selectUninstalledPublicRepositories,
} from '../_shared/github_workspace.ts';
import {
  type GitHubReview,
  latestReviews,
} from '../_shared/github_pr_control.ts';

const GITHUB_APP_ID = Deno.env.get('GITHUB_APP_ID')!;
const GITHUB_APP_PRIVATE_KEY = Deno.env.get('GITHUB_APP_PRIVATE_KEY')!;
const GITHUB_APP_INSTALL_URL =
  'https://github.com/apps/diffstate-reviews/installations/new';
const SUPABASE_URL = Deno.env.get('SUPABASE_URL')!;

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers':
    'authorization, x-client-info, apikey, content-type, x-github-token',
};

type GitHubAccount = {
  id: number;
  login: string;
  type: 'User' | 'Organization';
  avatar_url: string;
};

type SupabaseUser = {
  identities?: {
    id?: string;
    provider?: string;
    identity_data?: { sub?: string };
  }[];
};

type GitHubInstallation = {
  id: number;
  account: GitHubAccount;
};

type GitHubRepository = {
  name: string;
  private: boolean;
  html_url: string;
  default_branch: string;
  owner: {
    login: string;
    type?: 'User' | 'Organization';
    avatar_url?: string;
  };
};

type GitHubPullRequest = {
  number: number;
  title: string;
  updated_at: string;
  html_url: string;
  user: { login: string };
  requested_reviewers?: { login: string }[];
};

type GitHubRepositoryPermission = {
  permission?: string;
};

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

async function importPrivateKey(pem: string): Promise<CryptoKey> {
  const contents = pem
    .replace(/-----BEGIN PRIVATE KEY-----/, '')
    .replace(/-----END PRIVATE KEY-----/, '')
    .replace(/\s/g, '');
  const binaryDer = Uint8Array.from(atob(contents), (c) => c.charCodeAt(0));
  return crypto.subtle.importKey(
    'pkcs8',
    binaryDer,
    { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
    false,
    ['sign'],
  );
}

async function createAppJwt(): Promise<string> {
  const key = await importPrivateKey(GITHUB_APP_PRIVATE_KEY);
  return create(
    { alg: 'RS256', typ: 'JWT' },
    {
      iat: getNumericDate(-60),
      exp: getNumericDate(9 * 60),
      iss: GITHUB_APP_ID,
    },
    key,
  );
}

async function githubRequest(
  url: string,
  token: string,
  init: RequestInit = {},
): Promise<Response> {
  return fetch(url, {
    ...init,
    headers: {
      Authorization: `Bearer ${token}`,
      Accept: 'application/vnd.github+json',
      'X-GitHub-Api-Version': '2022-11-28',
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
    throw new Error(
      `GitHub API ${response.status} for ${url}: ${await response.text()}`,
    );
  }
  return await response.json() as T;
}

async function paginatedGitHub<T>(
  url: string,
  token: string,
): Promise<T[]> {
  const items: T[] = [];
  let page = 1;
  while (true) {
    const separator = url.includes('?') ? '&' : '?';
    const batch = await githubJson<T[]>(
      `${url}${separator}per_page=100&page=${page}`,
      token,
    );
    items.push(...batch);
    if (batch.length < 100) break;
    page += 1;
  }
  return items;
}

async function createInstallationToken(
  appJwt: string,
  installationId: number,
): Promise<string> {
  const data = await githubJson<{ token: string }>(
    `https://api.github.com/app/installations/${installationId}/access_tokens`,
    appJwt,
    { method: 'POST' },
  );
  return data.token;
}

async function fetchInstallationRepositories(
  installationToken: string,
): Promise<GitHubRepository[]> {
  const repositories: GitHubRepository[] = [];
  let page = 1;
  while (true) {
    const data = await githubJson<{
      repositories: GitHubRepository[];
    }>(
      `https://api.github.com/installation/repositories?per_page=100&page=${page}`,
      installationToken,
    );
    repositories.push(...data.repositories);
    if (data.repositories.length < 100) break;
    page += 1;
  }
  return repositories;
}

async function viewerCanReadRepository(
  installationToken: string,
  repository: GitHubRepository,
  viewerLogin: string,
): Promise<boolean> {
  const owner = encodeURIComponent(repository.owner.login);
  const name = encodeURIComponent(repository.name);
  const login = encodeURIComponent(viewerLogin);
  const response = await githubRequest(
    `https://api.github.com/repos/${owner}/${name}/collaborators/${login}/permission`,
    installationToken,
  );
  if (response.status === 404) return false;
  if (!response.ok) {
    throw new Error(
      `GitHub collaborator permission lookup failed: ${response.status}`,
    );
  }
  const data = await response.json() as GitHubRepositoryPermission;
  return repositoryPermissionAllowsRead(data.permission);
}

async function fetchOpenPullRequests(
  installationToken: string,
  repository: GitHubRepository,
) {
  const owner = repository.owner.login;
  const pulls = await paginatedGitHub<GitHubPullRequest>(
    `https://api.github.com/repos/${owner}/${repository.name}/pulls?state=open&sort=updated&direction=desc`,
    installationToken,
  );
  return await mapWithConcurrency(pulls, 6, async (item) => {
    let reviews: ReturnType<typeof latestReviews> = [];
    let reviewSyncComplete = true;
    try {
      reviews = latestReviews(
        await paginatedGitHub<GitHubReview>(
          `https://api.github.com/repos/${owner}/${repository.name}/pulls/${item.number}/reviews`,
          installationToken,
        ),
      );
    } catch (error) {
      reviewSyncComplete = false;
      console.error(
        `Failed to load reviews for ${owner}/${repository.name}#${item.number}`,
        error,
      );
    }
    return {
      owner,
      repo: repository.name,
      repositoryPrivate: repository.private,
      number: item.number,
      title: item.title,
      updatedAt: item.updated_at,
      url: item.html_url,
      authorLogin: item.user.login,
      requestedReviewerLogins: (item.requested_reviewers ?? []).map(
        (reviewer) => reviewer.login,
      ),
      reviews: reviews.map((review) => ({
        login: review.login,
        state: review.state,
      })),
      reviewSyncComplete,
    };
  });
}

async function mapWithConcurrency<T, R>(
  items: T[],
  concurrency: number,
  mapper: (item: T) => Promise<R>,
): Promise<R[]> {
  const results = new Array<R>(items.length);
  let nextIndex = 0;
  async function worker() {
    while (nextIndex < items.length) {
      const index = nextIndex++;
      results[index] = await mapper(items[index]);
    }
  }
  await Promise.all(
    Array.from(
      { length: Math.min(concurrency, items.length) },
      () => worker(),
    ),
  );
  return results;
}

async function authenticatedGitHubIdentityId(
  request: Request,
): Promise<string | null> {
  const authorization = request.headers.get('authorization');
  const apiKey = request.headers.get('apikey');
  if (!authorization?.startsWith('Bearer ') || !apiKey) return null;

  const response = await fetch(`${SUPABASE_URL}/auth/v1/user`, {
    headers: { Authorization: authorization, apikey: apiKey },
  });
  if (!response.ok) return null;

  const user = await response.json() as SupabaseUser;
  const githubIdentity = user.identities?.find(
    (identity) => identity.provider === 'github',
  );
  return githubIdentity?.identity_data?.sub ?? githubIdentity?.id ?? null;
}

Deno.serve(async (request) => {
  if (request.method === 'OPTIONS') {
    return new Response(null, { headers: corsHeaders });
  }
  if (request.method !== 'POST') {
    return jsonResponse({ error: 'method_not_allowed' }, 405);
  }
  const authenticatedGitHubId = await authenticatedGitHubIdentityId(request);
  if (authenticatedGitHubId == null) {
    return jsonResponse({ error: 'unauthenticated' }, 401);
  }

  const githubToken = request.headers.get('x-github-token')?.trim();
  if (!githubToken || githubToken.length > 512) {
    return jsonResponse({ error: 'github_reconnect_required' }, 401);
  }

  try {
    const viewerResponse = await githubRequest(
      'https://api.github.com/user',
      githubToken,
    );
    if (viewerResponse.status === 401) {
      return jsonResponse({ error: 'github_reconnect_required' }, 401);
    }
    if (!viewerResponse.ok) {
      throw new Error(
        `GitHub viewer lookup failed: ${viewerResponse.status} ${await viewerResponse
          .text()}`,
      );
    }
    const viewer = await viewerResponse.json() as GitHubAccount;
    if (`${viewer.id}` !== authenticatedGitHubId) {
      return jsonResponse({ error: 'github_identity_mismatch' }, 403);
    }
    const scopeHeader = viewerResponse.headers.get('x-oauth-scopes');
    const grantedScopes = (scopeHeader ?? '')
      .split(',')
      .map((scope) => scope.trim())
      .filter(Boolean);

    const [organizations, publicAccessibleRepositories] = await Promise.all([
      paginatedGitHub<GitHubAccount>(
        'https://api.github.com/user/orgs',
        githubToken,
      ),
      paginatedGitHub<GitHubRepository>(
        'https://api.github.com/user/repos?affiliation=owner,collaborator,organization_member&visibility=public&sort=full_name',
        githubToken,
      ),
    ]);
    const allowedOwners = new Set([
      viewer.login.toLowerCase(),
      ...organizations.map((organization) => organization.login.toLowerCase()),
    ]);

    const appJwt = await createAppJwt();
    const installations = await paginatedGitHub<GitHubInstallation>(
      'https://api.github.com/app/installations',
      appJwt,
    );
    const installationResults = await mapWithConcurrency(
      installations,
      4,
      async (installation) => {
        const directlyAuthorized = allowedOwners.has(
          installation.account.login.toLowerCase(),
        );
        let token: string;
        let installedRepositories: GitHubRepository[];
        try {
          token = await createInstallationToken(appJwt, installation.id);
          installedRepositories = await fetchInstallationRepositories(token);
        } catch (error) {
          if (directlyAuthorized) throw error;
          console.error(
            `Failed to inspect outside-owner installation ${installation.id}`,
            error,
          );
          return null;
        }
        const repositories = directlyAuthorized
          ? installedRepositories
          : (await mapWithConcurrency(
            installedRepositories,
            8,
            async (repository) => {
              try {
                return await viewerCanReadRepository(
                    token,
                    repository,
                    viewer.login,
                  )
                  ? repository
                  : null;
              } catch (error) {
                console.error(
                  `Failed collaborator check for installation ${installation.id}`,
                  error,
                );
                return null;
              }
            },
          )).filter((repository): repository is GitHubRepository =>
            repository != null
          );
        if (repositories.length === 0) return null;
        const warnings: string[] = [];
        const pullRequestGroups = await mapWithConcurrency(
          repositories,
          6,
          async (repository) => {
            try {
              return await fetchOpenPullRequests(token, repository);
            } catch (error) {
              console.error(
                `Failed to load ${repository.owner.login}/${repository.name}`,
                error,
              );
              warnings.push(`${repository.owner.login}/${repository.name}`);
              return [];
            }
          },
        );
        return { installation, repositories, pullRequestGroups, warnings };
      },
    );
    const installationData = installationResults.filter((
      item,
    ): item is NonNullable<typeof item> => item != null);

    const installedRepositoryKeys = new Set(
      installationData.flatMap(({ repositories }) =>
        repositories.map(githubRepositoryKey)
      ),
    );
    const publicRepositories = selectUninstalledPublicRepositories(
      publicAccessibleRepositories,
      installedRepositoryKeys,
    );
    const publicWarnings: string[] = [];
    const publicPullRequestGroups = await mapWithConcurrency(
      publicRepositories,
      6,
      async (repository) => {
        try {
          return await fetchOpenPullRequests(githubToken, repository);
        } catch (error) {
          console.error(
            `Failed to load public repository ${repository.owner.login}/${repository.name}`,
            error,
          );
          publicWarnings.push(
            `${repository.owner.login}/${repository.name}`,
          );
          return [];
        }
      },
    );

    const repositories = [
      ...installationData.flatMap(({ repositories }) => repositories),
      ...publicRepositories,
    ].map((repository) => ({
      owner: repository.owner.login,
      name: repository.name,
      private: repository.private,
      url: repository.html_url,
      defaultBranch: repository.default_branch,
    })).sort((left, right) =>
      `${left.owner}/${left.name}`.localeCompare(`${right.owner}/${right.name}`)
    );
    const pullRequests = [
      ...installationData.flatMap(({ pullRequestGroups }) =>
        pullRequestGroups.flat()
      ),
      ...publicPullRequestGroups.flat(),
    ].sort((left, right) =>
      Date.parse(right.updatedAt) - Date.parse(left.updatedAt)
    );
    const repositoryCounts = new Map<string, number>();
    for (const repository of repositories) {
      const key = repository.owner.toLowerCase();
      repositoryCounts.set(key, (repositoryCounts.get(key) ?? 0) + 1);
    }

    const installationOwners = new Set(
      installationData.map(({ installation }) =>
        installation.account.login.toLowerCase()
      ),
    );
    const organizationLogins = new Set(
      organizations.map((organization) => organization.login.toLowerCase()),
    );
    const publicRepositoryOwners: GitHubAccount[] = publicRepositories.map(
      (repository) => ({
        id: 0,
        login: repository.owner.login,
        type: repository.owner.type ?? 'User',
        avatar_url: repository.owner.avatar_url ?? '',
      }),
    );
    const availableAccounts = [
      viewer,
      ...organizations,
      ...installationData.map(({ installation }) => installation.account),
      ...publicRepositoryOwners,
    ].filter(
      (account, index, accounts) =>
        accounts.findIndex(
          (candidate) =>
            candidate.login.toLowerCase() === account.login.toLowerCase(),
        ) === index,
    );

    return jsonResponse({
      viewerLogin: viewer.login,
      grantedScopes,
      oauthScopeMetadataAvailable: scopeHeader != null &&
        scopeHeader.trim().length > 0,
      installUrl: GITHUB_APP_INSTALL_URL,
      accounts: availableAccounts.map((account) => ({
        login: account.login,
        type: account.type,
        avatarUrl: account.avatar_url,
        accessKind: account.login.toLowerCase() === viewer.login.toLowerCase()
          ? 'personal'
          : organizationLogins.has(account.login.toLowerCase())
          ? 'organization'
          : 'shared',
        installed: installationOwners.has(account.login.toLowerCase()),
        repositoryCount: repositoryCounts.get(account.login.toLowerCase()) ?? 0,
      })),
      repositories,
      pullRequests,
      warnings: [
        ...installationData.flatMap(({ warnings }) => warnings),
        ...publicWarnings,
      ],
    });
  } catch (error) {
    console.error('github-app-workspace failed', error);
    return jsonResponse({ error: 'upstream_failure' }, 502);
  }
});
