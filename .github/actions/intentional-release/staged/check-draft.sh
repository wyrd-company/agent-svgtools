#!/usr/bin/env bash
# Checks the release's draft GitHub Release against the files the release's
# build staged, before the draft is made public, which publishes every file it
# holds: it downloads every asset of the draft and refuses an asset the build
# did not stage, a staged file the draft no longer holds, and an asset whose
# SHA-256 digest is not the one the build output for it. A GitHub Release that
# is already public has nothing left to check. With --allow-extra-assets, it
# checks only files the build staged and allows separately added attachments.
#
# Usage: check-draft.sh <tag> [--allow-extra-assets]
# STAGED holds the build's staged files, as build.yml outputs them. GH_TOKEN
# holds a token with push access, which GitHub needs to list drafts.
set -euo pipefail

tag="${1:?the tag of the draft is required}"
extra_assets="${2:-}"
repo="repos/${GITHUB_REPOSITORY:?the repository is required}"
if ! digests="$(jq --compact-output --exit-status '
  del(.targets["cloudflare-worker"], .targets["github-pages"], .targets["ghcr"], .targets["devcontainer-feature"]) | [.targets[].files[]] | map({key: .name, value: .sha256}) | from_entries
' <<<"${STAGED:-}" 2>/dev/null)"; then
  echo "::error::The build's list of staged files is missing or is not what build.yml outputs."
  exit 1
fi

releases="$(gh api --paginate "$repo/releases?per_page=100" |
  jq --compact-output --slurp --arg tag "$tag" '[.[][] | select(.tag_name == $tag)]')"
if jq --exit-status 'length == 1 and (.[0].draft | not)' <<<"$releases" >/dev/null; then
  echo "GitHub Release $tag is already public, so there is no draft to check."
  exit 0
fi
if ! release_id="$(jq --exit-status '
  if length == 1 and .[0].draft then .[0].id else empty end
' <<<"$releases")"; then
  echo "::error::Expected exactly one draft GitHub Release for $tag, and found $(jq length <<<"$releases") GitHub Releases with that tag."
  exit 1
fi
list_assets() {
  gh api --paginate "$repo/releases/$release_id/assets?per_page=100" | jq --compact-output --slurp 'add // []'
}
assets="$(list_assets)"

# Deployment inputs and internal chain descriptors must never be published.
# On a retry some or all may already be gone. Re-read the draft so any
# surviving internal file fails the exact check.
ids="$(jq -r --argjson staged "$STAGED" '
  [
    ($staged.targets["cloudflare-worker"].files[]?.name | select(test("^cloudflare-worker-[a-z][a-z0-9-]{0,62}[.]tar[.]gz$"))),
    ($staged.targets["github-pages"].files[]?.name | select(. == "github-pages.tar.gz")),
    ($staged.targets["ghcr"].files[]?.name | select(. == "intentional-release-ghcr-image.json")),
    ($staged.targets["devcontainer-feature"].files[]?.name | select(. == "intentional-release-devcontainer-feature.json"))
  ] as $names
  | .[] | select(.name as $name | $names | index($name)) | .id
' <<<"$assets")"
if [[ -n "$ids" ]]; then
  while read -r id; do
    [[ -n "$id" ]] || continue
    gh api --method DELETE "$repo/releases/assets/$id"
  done <<<"$ids"
  assets="$(list_assets)"
fi

work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
refused=0
while IFS=$'\t' read -r id name; do
  expected="$(jq --raw-output --arg name "$name" '.[$name] // empty' <<<"$digests")"
  if [[ -z "$expected" && "$extra_assets" == --allow-extra-assets ]]; then
    continue
  fi
  if ! gh api -H 'Accept: application/octet-stream' "$repo/releases/assets/$id" >"$work/asset"; then
    echo "::error::Could not download $name from the draft."
    exit 1
  fi
  actual="$(sha256sum <"$work/asset")"
  actual="${actual%% *}"
  if [[ -z "$expected" ]]; then
    echo "::error::The draft holds $name, with the digest $actual, which the build did not stage. Publishing the draft would publish it untested, so abandon the release."
    refused=1
  elif [[ "$actual" != "$expected" ]]; then
    echo "::error::$name on the draft has the digest $actual, not $expected, which the build staged and the smoke tests tested. Abandon the release."
    refused=1
  fi
done < <(jq --raw-output '.[] | [.id, .name] | @tsv' <<<"$assets")
while IFS=$'\t' read -r name expected; do
  echo "::error::The draft no longer holds $name, which the build staged with the digest $expected. Abandon the release."
  refused=1
done < <(jq --raw-output --argjson assets "$assets" '
  ($assets | map(.name)) as $present
  | to_entries[] | select(.key as $name | $present | index($name) | not) | [.key, .value] | @tsv
' <<<"$digests")

if ((refused)); then
  exit 1
fi
if [[ "$extra_assets" == --allow-extra-assets ]]; then
  echo "The draft holds all $(jq length <<<"$digests") staged publish files, with their digests."
else
  echo "The draft holds exactly the $(jq length <<<"$digests") files the build staged, with their digests."
fi
