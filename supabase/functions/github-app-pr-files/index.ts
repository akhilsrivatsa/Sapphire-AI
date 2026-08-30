// Fetches a PR's changed files using SapphireAI's GitHub App installation,
// for repos the App has been installed on (this is what makes private
// repos work — public repos don't need this at all, they're still
// fetched directly and unauthenticated from the browser, see
// app/lib/adapters/github_adapter.dart).
//
// This is the one place the App's private key is allowed to exist. The
// browser never sees a real GitHub token from this path — only the final
// file data comes back.
//
// Relies on Supabase's own "Verify JWT" setting (on by default for new
// functions) to reject anyone who isn't signed in to SapphireAI before
// this code even runs — no need to re-check that here.

import { create, getNumericDate } from 'https://deno.land/x/djwt@v3.0.2/mod.ts';

const GITHUB_APP_ID = Deno.env.get('GITHUB_APP_ID')!;
const GITHUB_APP_PRIVATE_KEY = Deno.env.get('GITHUB_APP_PRIVATE_KEY')!;
const GITHUB_APP_INSTALL_URL = 'https://github.com/apps/diffstate-reviews/installations/new';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

/// GitHub's downloaded App key is PKCS#1 ("BEGIN RSA PRIVATE KEY"); Web
/// Crypto only accepts PKCS#8 ("BEGIN PRIVATE KEY"). The stored secret is
/// expected to already be the converted PKCS#8 version (converted once,
/// locally, with openssl — not something this code does at runtime).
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

/// A short-lived JWT proving "I am this GitHub App" — used only to look
/// up an installation and mint a real (installation-scoped) access token.
/// GitHub caps this token's lifetime at 10 minutes.
async function createAppJwt(): Promise<string> {
  const key = await importPrivateKey(GITHUB_APP_PRIVATE_KEY);
  return create(
    { alg: 'RS256', typ: 'JWT' },
    {
      iat: getNumericDate(-60), // slightly in the past, allows for clock drift
      exp: getNumericDate(9 * 60),
      iss: GITHUB_APP_ID,
    },
    key,
  );
}

/// Null means the App isn't installed on this repo at all (could be a
/// private repo nobody's granted access to, or just a typo'd repo name).
async function findInstallationId(appJwt: string, owner: string, repo: string): Promise<number | null> {
  const res = await fetch(`https://api.github.com/repos/${owner}/${repo}/installation`, {
    headers: { Authorization: `Bearer ${appJwt}`, Accept: 'application/vnd.github+json' },
  });
  if (res.status === 404) return null;
  if (!res.ok) throw new Error(`Failed to look up installation: ${res.status} ${await res.text()}`);
  const data = await res.json();
  return data.id;
}

/// The actual token used to read repo data — scoped only to whatever
/// repos this specific installation was granted, expires in about an
/// hour. Minted fresh on every call rather than cached/stored anywhere.
async function createInstallationToken(appJwt: string, installationId: number): Promise<string> {
  const res = await fetch(`https://api.github.com/app/installations/${installationId}/access_tokens`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${appJwt}`, Accept: 'application/vnd.github+json' },
  });
  if (!res.ok) throw new Error(`Failed to create installation token: ${res.status} ${await res.text()}`);
  const data = await res.json();
  return data.token;
}

async function fetchPullRequestFiles(
  installationToken: string,
  owner: string,
  repo: string,
  number: number,
): Promise<{ path: string; diffText: string | null }[]> {
  const files: { path: string; diffText: string | null }[] = [];
  let page = 1;

  while (true) {
    const res = await fetch(
      `https://api.github.com/repos/${owner}/${repo}/pulls/${number}/files?per_page=100&page=${page}`,
      { headers: { Authorization: `Bearer ${installationToken}`, Accept: 'application/vnd.github+json' } },
    );
    if (!res.ok) throw new Error(`GitHub API error ${res.status}: ${await res.text()}`);

    const batch = await res.json();
    for (const f of batch) {
      files.push({ path: f.filename, diffText: f.patch ?? null });
    }

    if (batch.length < 100) break; // last page
    page += 1;
  }

  return files;
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response(null, { headers: corsHeaders });
  }

  let owner: string, repo: string, number: number;
  try {
    const body = await req.json();
    owner = body.owner;
    repo = body.repo;
    number = body.number;
    if (!owner || !repo || !number) throw new Error('missing fields');
  } catch {
    return jsonResponse({ error: 'Expected { owner, repo, number } in the request body.' }, 400);
  }

  try {
    const appJwt = await createAppJwt();
    const installationId = await findInstallationId(appJwt, owner, repo);

    if (installationId == null) {
      return jsonResponse({ error: 'not_installed', installUrl: GITHUB_APP_INSTALL_URL }, 404);
    }

    const installationToken = await createInstallationToken(appJwt, installationId);
    const files = await fetchPullRequestFiles(installationToken, owner, repo, number);
    return jsonResponse({ files });
  } catch (e) {
    return jsonResponse({ error: String(e) }, 500);
  }
});
