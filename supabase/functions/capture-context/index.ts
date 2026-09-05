// Writes captured AI agent context (ai_contexts + its two child tables)
// on behalf of one real SapphireAI user, authenticated by a personal
// capture token instead of handing every capturing user the shared
// service-role master key directly. See
// supabase/migrations/20260904120000_capture_tokens.sql and
// create-capture-token/index.ts for where that token comes from.
//
// Deployed with Supabase's platform "Verify JWT" check turned OFF
// (--no-verify-jwt) -- a capture token is not a Supabase JWT, so the
// platform check would reject every real request before this code ever
// ran. Authentication is entirely this function's own job: hash the
// provided token, look it up in capture_tokens, reject if missing or
// revoked.
//
// Uses its own service-role key internally for the token lookup (no RLS
// policy lets an unauthenticated caller read anyone's row) and for the
// actual ai_contexts writes (that table's RLS already allows any
// *signed-in* user to write to it -- this function's token check is
// what stands in for "signed in", since there's no real user JWT here).
// The service-role key itself never leaves this function -- the same
// writes `capture/lib/supabase_writer.dart` performs directly today,
// just moved server-side behind a real per-user credential.

import { hashCaptureToken } from "../_shared/capture_auth.ts";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

const serviceHeaders = {
  apikey: SERVICE_ROLE_KEY,
  Authorization: `Bearer ${SERVICE_ROLE_KEY}`,
  "Content-Type": "application/json",
};

interface Activity {
  kind: string;
  title: string;
  detail: string;
  timeLabel: string;
  command?: string | null;
}

interface Evidence {
  label: string;
  detail: string;
  filePath: string;
  locationLabel: string;
}

interface Section {
  filePath: string;
  startLine: number | null;
  agentName: string;
  modelName: string;
  capturedAtLabel: string;
  prompt: string;
  promptVersion: number;
  reasoningSummary: string;
  outcomeSummary: string;
  confidenceLabel: string;
  provenance: string;
  disagreementDetected?: boolean;
  disagreementSummary?: string | null;
  activities: Activity[];
  evidence: Evidence[];
}

interface CaptureRequest {
  owner: string;
  repo: string;
  number: number;
  sections: Section[];
}

async function resolveUserId(rawToken: string): Promise<string | null> {
  const tokenHash = await hashCaptureToken(rawToken);
  const res = await fetch(
    `${SUPABASE_URL}/rest/v1/capture_tokens?token_hash=eq.${tokenHash}&revoked_at=is.null&select=id,user_id`,
    { headers: serviceHeaders },
  );
  if (!res.ok) return null;
  const rows = await res.json() as Array<{ id: string; user_id: string }>;
  const row = rows[0];
  if (!row) return null;

  // Best-effort -- a failure here shouldn't block the actual capture.
  fetch(`${SUPABASE_URL}/rest/v1/capture_tokens?id=eq.${row.id}`, {
    method: "PATCH",
    headers: serviceHeaders,
    body: JSON.stringify({ last_used_at: new Date().toISOString() }),
  }).catch(() => {});

  return row.user_id;
}

async function upsertPullRequest(
  owner: string,
  repo: string,
  number: number,
): Promise<string> {
  const res = await fetch(
    `${SUPABASE_URL}/rest/v1/pull_requests?on_conflict=owner,repo,number`,
    {
      method: "POST",
      headers: {
        ...serviceHeaders,
        Prefer: "resolution=merge-duplicates,return=representation",
      },
      body: JSON.stringify({
        owner,
        repo,
        number,
        url: `https://github.com/${owner}/${repo}/pull/${number}`,
      }),
    },
  );
  if (!res.ok) {
    throw new Error(`upsert pull_requests failed: ${await res.text()}`);
  }
  const rows = await res.json() as Array<{ id: string }>;
  return rows[0].id;
}

async function writeSection(
  pullRequestId: string,
  section: Section,
): Promise<void> {
  const startLineFilter = section.startLine == null
    ? "is.null"
    : `eq.${section.startLine}`;
  await fetch(
    `${SUPABASE_URL}/rest/v1/ai_contexts?pull_request_id=eq.${pullRequestId}` +
      `&file_path=eq.${
        encodeURIComponent(section.filePath)
      }&start_line=${startLineFilter}`,
    { method: "DELETE", headers: serviceHeaders },
  );

  const insertRes = await fetch(`${SUPABASE_URL}/rest/v1/ai_contexts`, {
    method: "POST",
    headers: { ...serviceHeaders, Prefer: "return=representation" },
    body: JSON.stringify({
      pull_request_id: pullRequestId,
      file_path: section.filePath,
      start_line: section.startLine,
      agent_name: section.agentName,
      model_name: section.modelName,
      captured_at: section.capturedAtLabel,
      prompt_version: section.promptVersion,
      prompt: section.prompt,
      reasoning_summary: section.reasoningSummary,
      outcome_summary: section.outcomeSummary,
      confidence_label: section.confidenceLabel,
      provenance: section.provenance,
      disagreement_detected: section.disagreementDetected ?? false,
      disagreement_summary: section.disagreementSummary ?? null,
    }),
  });
  if (!insertRes.ok) {
    throw new Error(
      `insert ai_contexts failed for ${section.filePath}: ${await insertRes
        .text()}`,
    );
  }
  const contextRows = await insertRes.json() as Array<{ id: string }>;
  const contextId = contextRows[0].id;

  for (let i = 0; i < section.activities.length; i++) {
    const activity = section.activities[i];
    const res = await fetch(`${SUPABASE_URL}/rest/v1/ai_context_activities`, {
      method: "POST",
      headers: serviceHeaders,
      body: JSON.stringify({
        ai_context_id: contextId,
        position: i,
        kind: activity.kind,
        title: activity.title,
        detail: activity.detail,
        time_label: activity.timeLabel,
        command: activity.command ?? null,
      }),
    });
    if (!res.ok) {
      throw new Error(
        `insert ai_context_activities failed for ${section.filePath}: ${await res
          .text()}`,
      );
    }
  }

  for (let i = 0; i < section.evidence.length; i++) {
    const item = section.evidence[i];
    const res = await fetch(`${SUPABASE_URL}/rest/v1/ai_context_evidence`, {
      method: "POST",
      headers: serviceHeaders,
      body: JSON.stringify({
        ai_context_id: contextId,
        position: i,
        label: item.label,
        detail: item.detail,
        file_path: item.filePath,
        location_label: item.locationLabel,
      }),
    });
    if (!res.ok) {
      throw new Error(
        `insert ai_context_evidence failed for ${section.filePath}: ${await res
          .text()}`,
      );
    }
  }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { headers: corsHeaders });
  }

  const authorization = req.headers.get("authorization");
  const token = authorization?.startsWith("Bearer ")
    ? authorization.slice("Bearer ".length).trim()
    : null;
  if (!token) {
    return jsonResponse({ error: "unauthenticated" }, 401);
  }

  const userId = await resolveUserId(token);
  if (!userId) {
    return jsonResponse({ error: "invalid_token" }, 401);
  }

  let request: CaptureRequest;
  try {
    const body = await req.json();
    if (
      typeof body.owner !== "string" ||
      typeof body.repo !== "string" ||
      typeof body.number !== "number" ||
      !Array.isArray(body.sections)
    ) {
      throw new Error("invalid request");
    }
    request = body as CaptureRequest;
  } catch {
    return jsonResponse(
      {
        error:
          "Expected { owner, repo, number, sections: [...] } in the request body.",
      },
      400,
    );
  }

  try {
    const pullRequestId = await upsertPullRequest(
      request.owner,
      request.repo,
      request.number,
    );
    for (const section of request.sections) {
      await writeSection(pullRequestId, section);
    }
    return jsonResponse({
      written: request.sections.length,
      capturedByUserId: userId,
    });
  } catch (e) {
    return jsonResponse({ error: "write_failed", message: String(e) }, 500);
  }
});
