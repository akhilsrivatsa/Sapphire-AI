// Lists live pull requests for repositories available to SapphireAI's GitHub
// App. Supabase verifies the caller's JWT before this function runs; GitHub
// installation tokens are short-lived and never returned to the browser.

import { create, getNumericDate } from 'https://deno.land/x/djwt@v3.0.2/mod.ts';

const GITHUB_APP_ID = Deno.env.get('GITHUB_APP_ID')!;
const GITHUB_APP_PRIVATE_KEY = Deno.env.get('GITHUB_APP_PRIVATE_KEY')!;
const GITHUB_APP_INSTALL_URL =
  'https://github.com/apps/diffstate-reviews/installations/new';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers':
    'authorization, x-client-info, apikey, content-type',
};

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

function validRepositoryPart(value: unknown): value is string {
  return typeof value === 'string' &&
    value.length > 0 &&
    value.length <= 100 &&
    /^[A-Za-z0-9_.-]+$/.test(value);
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

async function findInstallationId(
  appJwt: string,
  owner: string,
  repo: string,
): Promise<number | null> {
  const response = await fetch(
    `https://api.github.com/repos/${owner}/${repo}/installation`,
    {
      headers: {
        Authorization: `Bearer ${appJwt}`,
        Accept: 'application/vnd.github+json',
      },
    },
  );
  if (response.status === 404) return null;
  if (!response.ok) {
    throw new Error(
      `Failed to look up installation: ${response.status} ${await response.text()}`,
    );
  }
  const data = await response.json();
  return data.id;
}

async function createInstallationToken(
  appJwt: string,
  installationId: number,
): Promise<string> {
  const response = await fetch(
    `https://api.github.com/app/installations/${installationId}/access_tokens`,
    {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${appJwt}`,
        Accept: 'application/vnd.github+json',
      },
    },
  );
  if (!response.ok) {
    throw new Error(
      `Failed to create installation token: ${response.status} ${await response.text()}`,
    );
  }
  const data = await response.json();
  return data.token;
}

type GitHubPullRequest = {
  number: number;
  title: string;
  updated_at: string;
  user: { login: string };
  requested_reviewers?: { login: string }[];
};

async function fetchOpenPullRequests(
  installationToken: string,
  owner: string,
  repo: string,
) {
  const pullRequests = [];
  let page = 1;

  while (true) {
    const response = await fetch(
      `https://api.github.com/repos/${owner}/${repo}/pulls?state=open&sort=updated&direction=desc&per_page=100&page=${page}`,
      {
        headers: {
          Authorization: `Bearer ${installationToken}`,
          Accept: 'application/vnd.github+json',
        },
      },
    );
    if (!response.ok) {
      throw new Error(
        `GitHub API error ${response.status}: ${await response.text()}`,
      );
    }

    const batch = await response.json() as GitHubPullRequest[];
    pullRequests.push(
      ...batch.map((item) => ({
        number: item.number,
        title: item.title,
        updatedAt: item.updated_at,
        authorLogin: item.user.login,
        requestedReviewerLogins: (item.requested_reviewers ?? []).map(
          (reviewer) => reviewer.login,
        ),
      })),
    );

    if (batch.length < 100) break;
    page += 1;
  }

  return pullRequests;
}

Deno.serve(async (request) => {
  if (request.method === 'OPTIONS') {
    return new Response(null, { headers: corsHeaders });
  }
  if (request.method !== 'POST') {
    return jsonResponse({ error: 'method_not_allowed' }, 405);
  }

  let owner: string;
  let repo: string;
  try {
    const body = await request.json();
    if (!validRepositoryPart(body.owner) || !validRepositoryPart(body.repo)) {
      throw new Error('invalid repository');
    }
    owner = body.owner;
    repo = body.repo;
  } catch {
    return jsonResponse(
      { error: 'Expected valid { owner, repo } values in the request body.' },
      400,
    );
  }

  try {
    const appJwt = await createAppJwt();
    const installationId = await findInstallationId(appJwt, owner, repo);
    if (installationId == null) {
      return jsonResponse(
        { error: 'not_installed', installUrl: GITHUB_APP_INSTALL_URL },
        404,
      );
    }

    const installationToken = await createInstallationToken(
      appJwt,
      installationId,
    );
    return jsonResponse({
      pullRequests: await fetchOpenPullRequests(
        installationToken,
        owner,
        repo,
      ),
    });
  } catch (error) {
    console.error('github-app-pull-requests failed', error);
    return jsonResponse({ error: 'upstream_failure' }, 502);
  }
});
