#!/usr/bin/env bash
# Publishes the GitHub Release of a release that does not carry the
# github-release target. By default, it removes files the build staged for
# smoke tests, deployments and publishers, including from an already-public
# release. An opt-in keeps the other staged files after checking a draft and
# still removes Worker deployment bundles. Attachments with other names stay.
#
# Usage: publish-notes.sh <tag>
# PLAN holds the release's plan, and STAGED the build's staged files, as
# build.yml outputs them. KEEP_STAGED_FILES=true retains staged publish files.
# GH_TOKEN holds a token with contents write.
set -euo pipefail

tag="${1:?the tag of the draft is required}"
repo="${GITHUB_REPOSITORY:?the repository is required}"

version="$(jq -er --arg tag "$tag" '.units[] | select(.tag == $tag) | .version' <<<"$PLAN")"
release="$(gh release view --repo "$repo" --json isDraft,assets -- "$tag")"
keep="${KEEP_STAGED_FILES:-false}"
remove="$(jq -r --argjson staged "$STAGED" --arg keep "$keep" '
  ($staged.targets | to_entries
    | map(select($keep != "true" or .key == "cloudflare-worker" or .key == "github-pages" or .key == "ghcr" or .key == "devcontainer-feature") | .value.files[].name)) as $names
  | .assets[].name | select(. as $name | $names | index($name))
' <<<"$release")"
while IFS= read -r name; do
  [[ -n "$name" ]] || continue
  gh release delete-asset --repo "$repo" --yes -- "$tag" "$name"
done <<<"$remove"
if [[ "$(jq -r .isDraft <<<"$release")" == false ]]; then
  echo "GitHub Release $tag is already public."
  exit 0
fi
if [[ "$keep" == true ]]; then
  bash "$(dirname -- "${BASH_SOURCE[0]}")/check-draft.sh" "$tag" --allow-extra-assets
fi

prerelease=false
if [[ "${version%%+*}" == *-* ]]; then prerelease=true; fi
flags=(--verify-tag --draft=false --prerelease="$prerelease")

# GitHub's Latest label stays with the release unit that has it: this release
# takes the label only from a release whose tag differs from its own in
# nothing but the version, or when no release has it.
if latest="$(gh release view --repo "$repo" --json tagName --jq .tagName 2>&1)"; then
  if [[ "$latest" != "${tag%%"$version"*}"[0-9]*.[0-9]*.[0-9]* ]]; then
    flags+=(--latest=false)
  fi
elif [[ "$latest" != "release not found" ]]; then
  echo "::error::Could not read which GitHub Release is the latest: $latest"
  exit 1
fi
gh release edit --repo "$repo" "${flags[@]}" -- "$tag"
