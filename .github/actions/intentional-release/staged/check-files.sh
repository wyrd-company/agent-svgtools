#!/usr/bin/env bash
# Checks files downloaded from the release's draft GitHub Release against the
# files the release's build staged, before a smoke test or a publisher uses
# them: each file under the folder given must be a file the build staged, by
# its name, with the SHA-256 digest the build output for it. So the bytes that
# are tested and published are the bytes that were built.
#
# Usage: check-files.sh <folder>
# STAGED holds the build's staged files, as build.yml outputs them: each
# publish target's files with their names and SHA-256 digests. A draft holds
# each name once, across the targets.
set -euo pipefail

folder="${1:?the folder of downloaded files is required}"
if ! digests="$(jq --compact-output --exit-status '
  [.targets[].files[]] | map({key: .name, value: .sha256}) | from_entries
' <<<"${STAGED:-}" 2>/dev/null)"; then
  echo "::error::The build's list of staged files is missing or is not what build.yml outputs."
  exit 1
fi

checked=0
refused=0
while IFS= read -r -d '' file; do
  name="${file##*/}"
  expected="$(jq --raw-output --arg name "$name" '.[$name] // empty' <<<"$digests")"
  actual="$(sha256sum <"$file")"
  actual="${actual%% *}"
  if [[ -z "$expected" ]]; then
    echo "::error::$name, with the digest $actual, came from the draft, but the build staged no file of that name."
    refused=1
  elif [[ "$actual" != "$expected" ]]; then
    echo "::error::$name on the draft has the digest $actual, not $expected, which the build staged. The draft changed after the build, so abandon the release."
    refused=1
  else
    checked=$((checked + 1))
  fi
done < <(find "$folder" -type f -print0 | sort -z)

if ((refused)); then
  exit 1
fi
if ((checked == 0)); then
  echo "::error::No file was downloaded to check against the build's staged files."
  exit 1
fi
echo "Each of the $checked downloaded files has the digest the build staged."
