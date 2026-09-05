// Generates a new personal capture token for the signed-in caller --
// the credential the capture CLI (and, eventually, an IDE extension)
// uses to prove "this request is really from a real SapphireAI user"
// instead of holding the service-role master key. See
// supabase/migrations/20260904120000_capture_tokens.sql for why this
// exists and what it does/doesn't scope.
//
// The raw token is returned exactly once, in this response -- only its
// hash is ever stored (in capture_tokens, by capture-context, not here).
// If it's lost, the user generates a new one; there is no "show it
// again" path, by design, same as a GitHub personal access token.
//
// Relies on Supabase's own "Verify JWT" setting (on by default) to
// reject a request with no valid session before this code even runs --
// but that alone only proves *some* Supabase-issued JWT was presented,
// not which real person it belongs to, so this still calls
// /auth/v1/user itself to get a real user id.

import {
  generateCaptureToken,
  hashCaptureToken,
} from "../_shared/capture_auth.ts";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;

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

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { headers: corsHeaders });
  }

  const authorization = req.headers.get("authorization");
  const apikey = req.headers.get("apikey");
  if (!authorization?.startsWith("Bearer ") || !apikey) {
    return jsonResponse({ error: "unauthenticated" }, 401);
  }

  const userResponse = await fetch(`${SUPABASE_URL}/auth/v1/user`, {
    headers: { Authorization: authorization, apikey },
  });
  if (!userResponse.ok) {
    return jsonResponse({ error: "unauthenticated" }, 401);
  }
  const user = await userResponse.json() as { id?: string };
  if (!user.id) {
    return jsonResponse({ error: "unauthenticated" }, 401);
  }

  let label: string | null = null;
  try {
    const body = await req.json();
    label = typeof body?.label === "string" && body.label.trim()
      ? body.label.trim().slice(0, 100)
      : null;
  } catch {
    // No body, or not JSON -- label is optional, so this is fine.
  }

  const rawToken = generateCaptureToken();
  const tokenHash = await hashCaptureToken(rawToken);

  // Inserted as the caller themselves (their own Authorization/apikey
  // forwarded, not a service-role key) -- capture_tokens' RLS insert
  // policy (`auth.uid() = user_id`) enforces this naturally, so there's
  // no need for an elevated credential just to create one's own token.
  const insertResponse = await fetch(
    `${SUPABASE_URL}/rest/v1/capture_tokens`,
    {
      method: "POST",
      headers: {
        Authorization: authorization,
        apikey,
        "Content-Type": "application/json",
        Prefer: "return=representation",
      },
      body: JSON.stringify({
        user_id: user.id,
        token_hash: tokenHash,
        label,
      }),
    },
  );
  if (!insertResponse.ok) {
    return jsonResponse(
      { error: "insert_failed", message: await insertResponse.text() },
      502,
    );
  }
  const rows = await insertResponse.json() as Array<
    { id: string; created_at: string }
  >;
  const row = rows[0];

  return jsonResponse({
    token: rawToken,
    id: row.id,
    createdAt: row.created_at,
  });
});
