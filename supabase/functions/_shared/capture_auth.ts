// Shared by create-capture-token and capture-context. A capture token is
// a personal credential (like a GitHub personal access token) proving a
// request is really from one specific signed-in SapphireAI user -- only
// its SHA-256 hash is ever stored, so a leaked database can't be used to
// impersonate anyone; the raw token is shown to the user exactly once,
// at creation.

const encoder = new TextEncoder();

export async function hashCaptureToken(rawToken: string): Promise<string> {
  const digest = await crypto.subtle.digest(
    "SHA-256",
    encoder.encode(rawToken),
  );
  return Array.from(new Uint8Array(digest))
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}

/// A new random raw token, e.g. `sk_capture_9f2a...` -- 32 bytes of real
/// entropy, base64url-encoded so it's safe to put straight in a header.
export function generateCaptureToken(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  const base64url = btoa(String.fromCharCode(...bytes))
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=+$/, "");
  return `sk_capture_${base64url}`;
}
