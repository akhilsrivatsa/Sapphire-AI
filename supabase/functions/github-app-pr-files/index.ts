// Fetches a PR's changed files using SapphireAI's GitHub App installation,
// for repos the App has been installed on (this is what makes private
// repos work — public repos don't need this at all, they're still
// fetched directly and unauthenticated from the browser, see
// app/lib/adapters/github_adapter.dart).
//
// The App JWT / installation-token handshake lives in ../_shared -- this
// file only does the part specific to fetching PR files and their
// content.
//
// Relies on Supabase's own "Verify JWT" setting (on by default for new
// functions) to reject anyone who isn't signed in to SapphireAI before
// this code even runs — no need to re-check that here.

import { corsHeaders, getInstallationToken, GITHUB_APP_INSTALL_URL, jsonResponse } from '../_shared/github_app.ts';

interface FileEntry {
  path: string;
  diffText: string | null;
  rawContent: string | null;
}

/// The PR's head commit sha -- files are fetched as of this exact commit,
/// so raw content matches whatever the file list/diffs describe.
async function fetchHeadSha(installationToken: string, owner: string, repo: string, number: number): Promise<string> {
  const res = await fetch(`https://api.github.com/repos/${owner}/${repo}/pulls/${number}`, {
    headers: { Authorization: `Bearer ${installationToken}`, Accept: 'application/vnd.github+json' },
  });
  if (!res.ok) throw new Error(`Failed to fetch PR: ${res.status} ${await res.text()}`);
  const data = await res.json();
  return data.head.sha;
}

async function fetchPullRequestFiles(
  installationToken: string,
  owner: string,
  repo: string,
  number: number,
): Promise<{ path: string; diffText: string | null; status: string }[]> {
  const files: { path: string; diffText: string | null; status: string }[] = [];
  let page = 1;

  while (true) {
    const res = await fetch(
      `https://api.github.com/repos/${owner}/${repo}/pulls/${number}/files?per_page=100&page=${page}`,
      { headers: { Authorization: `Bearer ${installationToken}`, Accept: 'application/vnd.github+json' } },
    );
    if (!res.ok) throw new Error(`GitHub API error ${res.status}: ${await res.text()}`);

    const batch = await res.json();
    for (const f of batch) {
      files.push({ path: f.filename, diffText: f.patch ?? null, status: f.status });
    }

    if (batch.length < 100) break; // last page
    page += 1;
  }

  return files;
}

/// Fetches one file's full text content at [sha] through the installation
/// token -- the token itself can never safely reach the browser, so
/// (unlike the public unauthenticated path, which can just hand back a
/// URL) this function has to fetch and return the actual content. Null
/// on any failure (binary file, too large for this API, etc.) rather
/// than failing the whole request -- a missing raw content just means
/// classification/manifest features skip that one file, same as today.
async function fetchRawContent(
  installationToken: string,
  owner: string,
  repo: string,
  path: string,
  sha: string,
): Promise<string | null> {
  try {
    const res = await fetch(
      `https://api.github.com/repos/${owner}/${repo}/contents/${encodeURIComponent(path)}?ref=${sha}`,
      {
        headers: {
          Authorization: `Bearer ${installationToken}`,
          Accept: 'application/vnd.github.raw+json',
        },
      },
    );
    if (!res.ok) return null;
    return await res.text();
  } catch {
    return null;
  }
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
    const installationToken = await getInstallationToken(owner, repo);
    if (installationToken == null) {
      return jsonResponse({ error: 'not_installed', installUrl: GITHUB_APP_INSTALL_URL }, 404);
    }

    const [changedFiles, headSha] = await Promise.all([
      fetchPullRequestFiles(installationToken, owner, repo, number),
      fetchHeadSha(installationToken, owner, repo, number),
    ]);

    // Fetched concurrently -- a PR with many files would otherwise mean
    // many sequential round trips to GitHub, one per file.
    const files: FileEntry[] = await Promise.all(
      changedFiles.map(async (f) => ({
        path: f.path,
        diffText: f.diffText,
        rawContent: f.status === 'removed' ? null : await fetchRawContent(installationToken, owner, repo, f.path, headSha),
      })),
    );

    return jsonResponse({ files });
  } catch (e) {
    return jsonResponse({ error: String(e) }, 500);
  }
});
