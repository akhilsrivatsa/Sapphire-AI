// Posts captured sections to the `capture-context` Edge Function --
// see supabase/functions/capture-context/index.ts in the main repo for
// what it does with them and why it's authenticated by a personal token
// rather than a shared master key.

import { BuiltSection } from "./manifestBuilder";

export interface CaptureResult {
  written: number;
  capturedByUserId: string;
}

export async function sendCapture(
  supabaseUrl: string,
  captureToken: string,
  owner: string,
  repo: string,
  prNumber: number,
  sections: BuiltSection[],
): Promise<CaptureResult> {
  const response = await fetch(`${supabaseUrl}/functions/v1/capture-context`, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${captureToken}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({ owner, repo, number: prNumber, sections }),
  });
  if (!response.ok) {
    const text = await response.text();
    throw new Error(`capture-context failed: ${response.status} ${text}`);
  }
  return (await response.json()) as CaptureResult;
}
