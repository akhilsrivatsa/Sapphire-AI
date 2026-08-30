#!/usr/bin/env bash

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
app_dir="$repo_root/app"
output_dir="$repo_root/.vercel/output"

if ! command -v dart >/dev/null 2>&1; then
  echo "Dart is required to build the SapphireAI frontend." >&2
  exit 1
fi

cd "$app_dir"
dart pub get
dart pub global run webdev build --release

rm -rf "$output_dir"
mkdir -p "$output_dir/static"
cp build/index.html build/main.dart.js build/styles.css build/favicon.svg "$output_dir/static/"

cat > "$output_dir/config.json" <<'JSON'
{
  "version": 3,
  "routes": [
    { "handle": "filesystem" },
    { "src": "/.*", "dest": "/index.html" }
  ]
}
JSON

echo "Prepared Vercel output in $output_dir"
