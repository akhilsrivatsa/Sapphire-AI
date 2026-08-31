#!/usr/bin/env bash

set -euo pipefail

target="${1:-}"
if [[ "$target" != "preview" && "$target" != "production" ]]; then
  echo "Usage: $0 <preview|production>" >&2
  exit 2
fi

: "${VERCEL_ORG_ID:?VERCEL_ORG_ID is required}"
: "${VERCEL_PROJECT_ID:?VERCEL_PROJECT_ID is required}"

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
deploy_dir="$(mktemp -d "${TMPDIR:-/tmp}/sapphireai-vercel.XXXXXX")"

cleanup() {
  rm -rf "$deploy_dir"
}
trap cleanup EXIT

if [[ "${VERCEL_JSON_OUTPUT:-0}" == "1" ]]; then
  "$repo_root/scripts/prepare-vercel-output.sh" >&2
else
  "$repo_root/scripts/prepare-vercel-output.sh"
fi

mkdir -p "$deploy_dir/.vercel"
cp -R "$repo_root/.vercel/output" "$deploy_dir/.vercel/output"
cat > "$deploy_dir/.vercel/project.json" <<JSON
{"orgId":"$VERCEL_ORG_ID","projectId":"$VERCEL_PROJECT_ID"}
JSON

args=(deploy --prebuilt --yes --archive=tgz --cwd "$deploy_dir")
if [[ "$target" == "production" ]]; then
  args+=(--prod)
else
  # PR previews are review artifacts and must be reachable by external
  # reviewers even when the Vercel team defaults new projects to protection.
  args+=(--public)
fi
if [[ "${VERCEL_JSON_OUTPUT:-0}" == "1" ]]; then
  args+=(--json)
fi

# Only the prebuilt artifact and project linkage are uploaded. This keeps Git
# author metadata out of the deployment and works for collaborator commits on
# Vercel Hobby. CI authenticates through VERCEL_TOKEN; local runs use either
# that variable or the developer's existing Vercel CLI login.
npx --yes vercel@59.10.0 "${args[@]}"
