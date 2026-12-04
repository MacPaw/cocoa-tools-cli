#!/usr/bin/env bash

set -Eeuo pipefail

: "${GH_TOKEN:?GH_TOKEN is required}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"

REF="refs/heads/main"

# GitHub Actions cache keys are immutable, so main deletes the release build caches before the
# build matrix saves fresh ones. Only keys of the form build-v1-...-release-... are touched:
# the debug caches of the Test workflow and the SPM, SDK and toolchain caches are left alone.
# A failure here is not fatal: the build then reuses the existing cache instead of breaking CI.
if ! IDS="$(
  gh api --paginate \
    "repos/${GITHUB_REPOSITORY}/actions/caches?ref=${REF}&key=build-&per_page=100" \
    --jq '.actions_caches[] | select(.key | test("^build-[^-]+-.*-release-")) | .id'
)"; then
  echo "::warning::Could not list the main build caches; the build reuses the existing ones"
  exit 0
fi

if [[ -z ${IDS} ]]; then
  echo "No release build cache on ${REF}; nothing to delete"
  exit 0
fi

while read -r ID; do
  if gh api --method DELETE "repos/${GITHUB_REPOSITORY}/actions/caches/${ID}" > /dev/null; then
    echo "Deleted build cache ${ID}"
  else
    echo "::warning::Could not delete build cache ${ID}; the build reuses it"
  fi
done <<< "${IDS}"
