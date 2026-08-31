#!/usr/bin/env bash

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export VERCEL_ORG_ID="${VERCEL_ORG_ID:-team_5c5zTqCSh5u1PK5HgPG45HVu}"
export VERCEL_PROJECT_ID="${VERCEL_PROJECT_ID:-prj_fimrFxF1erQpnmufHDIrbV4tGe56}"

exec "$repo_root/scripts/deploy-vercel.sh" production
