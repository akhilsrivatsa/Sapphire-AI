#!/usr/bin/env bash

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
deploy_dir="$(mktemp -d "${TMPDIR:-/tmp}/sapphireai-vercel.XXXXXX")"

cleanup() {
  rm -rf "$deploy_dir"
}
trap cleanup EXIT

"$repo_root/scripts/prepare-vercel-output.sh"

mkdir -p "$deploy_dir/.vercel"
cp -R "$repo_root/.vercel/output" "$deploy_dir/.vercel/output"
cp "$repo_root/.vercel/project.json" "$deploy_dir/.vercel/project.json"

# The linked repository is private and owned by a collaborator. Vercel Hobby
# rejects its Git author metadata as collaboration even for an authenticated
# CLI release, so upload only the already-built artifact and project linkage.
npx --yes vercel@59.10.0 deploy --prebuilt --prod --cwd "$deploy_dir"
