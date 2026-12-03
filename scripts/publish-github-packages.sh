#!/usr/bin/env bash
# Publish a package directory to GitHub Packages as @vigilis-ai/<name>, the
# second registry every @vigilisai package ships to (npmjs is the first).
#
# GitHub Packages only accepts a scope that matches the owning account, and the
# `vigilisai` login on GitHub is not ours, so the GitHub copy is renamed
# @vigilis-ai/*. Consumers keep importing `@vigilisai/...` through an npm alias
# ("@vigilisai/x": "npm:@vigilis-ai/x@^1.2.3"); see vigilis-web's
# scripts/npm-registry.mjs for the switch between the two. Canonical copy:
# vigilis-api scripts/publish/github-packages.sh; keep them in step.
#
# The tarball is packed once and only its package.json is rewritten: the code is
# byte-for-byte what npm gets. Idempotent: a version already on GitHub is skipped.
#
# Usage: github-packages.sh <package dir> <source repo name> [--dry-run]
# Needs NODE_AUTH_TOKEN (or GITHUB_TOKEN) with packages:write.
set -euo pipefail
dir=$1 repo=$2 dry=${3:-}
token=${NODE_AUTH_TOKEN:-${GITHUB_TOKEN:-}}
[ -n "$token" ] || { echo "::error::no token with packages:write (NODE_AUTH_TOKEN/GITHUB_TOKEN)"; exit 1; }

name=$(node -p "require('./$dir/package.json').name")
version=$(node -p "require('./$dir/package.json').version")
short=${name#@vigilisai/}
target="@vigilis-ai/$short"

code=$(curl -s -o /tmp/ghpkg-packument.json -w '%{http_code}' -H "Authorization: Bearer $token" \
  "https://npm.pkg.github.com/@vigilis-ai%2F$short")
if [ "$code" = "200" ] && node -e "process.exit(require('/tmp/ghpkg-packument.json').versions?.['$version']?0:1)"; then
  echo "::notice::$target@$version is already on GitHub Packages. Skipping it."
  exit 0
fi

work=$(mktemp -d)
(cd "$dir" && npm pack --ignore-scripts --pack-destination "$work" >/dev/null)
tar -xzf "$work"/*.tgz -C "$work"
node -e '
  const fs = require("fs"); const f = process.argv[1]; const p = JSON.parse(fs.readFileSync(f, "utf8"));
  p.name = process.argv[2];
  p.publishConfig = { registry: "https://npm.pkg.github.com", access: "restricted" };
  p.repository = { type: "git", url: `git+https://github.com/vigilis-ai/${process.argv[3]}.git` };
  for (const s of ["prepublish","prepublishOnly","prepare","prepack","postpack","publish","postpublish"]) if (p.scripts) delete p.scripts[s];
  fs.writeFileSync(f, JSON.stringify(p, null, 2) + "\n");
' "$work/package/package.json" "$target" "$repo"

printf '//npm.pkg.github.com/:_authToken=${GHPKG_TOKEN}\n' > "$work/.npmrc"
args=(publish "$work/package" --ignore-scripts --registry=https://npm.pkg.github.com --userconfig="$work/.npmrc")
[ "$dry" = "--dry-run" ] && args+=(--dry-run)
GHPKG_TOKEN=$token NPM_CONFIG_PROVENANCE=false npm "${args[@]}"
echo "$target@$version → GitHub Packages${dry:+ (dry run)}"
