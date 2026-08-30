// Shared by every Edge Function that acts through SapphireAI's GitHub App
// (currently `github-app-pr-files` and `github-app-pull-requests`) -- the
// App JWT / installation-token handshake is identical regardless of what
// a function does with the resulting token, only the final GitHub API
// call differs per function.
//
// This is the one place the App's private key is allowed to exist. No
// function using this should ever return a real GitHub token to the
// browser -- only the final result of whatever GitHub call it made.

import { create, getNumericDate } from 'https://deno.land/x/djwt@v3.0.2/mod.ts';

const GITHUB_APP_ID = Deno.env.get('GITHUB_APP_ID')!;
const GITHUB_APP_PRIVATE_KEY = Deno.env.get('GITHUB_APP_PRIVATE_KEY')!;
export const GITHUB_APP_INSTALL_URL = 'https://github.com/apps/diffstate-reviews/installations/new';

export const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

export function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

/// GitHub's downloaded App key is PKCS#1 ("BEGIN RSA PRIVATE KEY"); Web
/// Crypto only accepts PKCS#8 ("BEGIN PRIVATE KEY"). The stored secret is
/// expected to already be the converted PKCS#8 version (converted once,
/// locally, with openssl -- not something this code does at runtime).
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

/// A short-lived JWT proving "I am this GitHub App" -- used only to look
/// up an installation and mint a real (installation-scoped) access token.
/// GitHub caps this token's lifetime at 10 minutes.
export async function createAppJwt(): Promise<string> {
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
export async function findInstallationId(appJwt: string, owner: string, repo: string): Promise<number | null> {
  const res = await fetch(`https://api.github.com/repos/${owner}/${repo}/installation`, {
    headers: { Authorization: `Bearer ${appJwt}`, Accept: 'application/vnd.github+json' },
  });
  if (res.status === 404) return null;
  if (!res.ok) throw new Error(`Failed to look up installation: ${res.status} ${await res.text()}`);
  const data = await res.json();
  return data.id;
}

/// The actual token used to act on the repo -- scoped only to whatever
/// repos this specific installation was granted, expires in about an
/// hour. Minted fresh on every call rather than cached/stored anywhere.
export async function createInstallationToken(appJwt: string, installationId: number): Promise<string> {
  const res = await fetch(`https://api.github.com/app/installations/${installationId}/access_tokens`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${appJwt}`, Accept: 'application/vnd.github+json' },
  });
  if (!res.ok) throw new Error(`Failed to create installation token: ${res.status} ${await res.text()}`);
  const data = await res.json();
  return data.token;
}

/// Looks up the installation for one repo and mints a real access token in
/// one step -- what most functions actually want. Returns null if the App
/// isn't installed on this repo, same meaning as [findInstallationId].
export async function getInstallationToken(owner: string, repo: string): Promise<string | null> {
  const appJwt = await createAppJwt();
  const installationId = await findInstallationId(appJwt, owner, repo);
  if (installationId == null) return null;
  return createInstallationToken(appJwt, installationId);
}
