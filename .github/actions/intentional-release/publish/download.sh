#!/usr/bin/env bash
# Download named assets from the one staged GitHub Release at this tag.
# A draft is visible only to a token with push access. The caller supplies
# that token in GH_TOKEN and hands only the downloaded bytes to other jobs.
set -euo pipefail

draft=false
archives=false
if [[ "${1:-}" == --draft ]]; then
  draft=true
  shift
fi
if [[ "${1:-}" == --archives ]]; then
  archives=true
  shift
fi
tag="${1:?release tag is required}"
directory="${2:?destination directory is required}"
shift 2
if [[ "$#" -eq 0 && "$archives" == false ]]; then
  echo "At least one staged asset name is required." >&2
  exit 1
fi

repo="repos/${GITHUB_REPOSITORY:?repository is required}"
release_id="$(gh api --paginate "$repo/releases?per_page=100" | jq -es --arg tag "$tag" --argjson draft "$draft" '
  [.[][] | select(.tag_name == $tag and (($draft | not) or .draft == true))]
  | if length == 1 then .[0].id else error("expected exactly one " + (if $draft then "draft " else "" end) + "release for " + $tag) end
')"
assets="$(gh api --paginate "$repo/releases/$release_id/assets?per_page=100" | jq -ec -s 'add')"

download() {
  local folder="$1" name="$2" checksum="${3:-}" asset id digest hash temporary
  if [[ "$name" == . || "$name" == .. || "$name" == *[/\\]* || "$name" =~ [[:space:][:cntrl:]] ]]; then
    echo "Invalid staged asset name." >&2
    return 1
  fi
  asset="$(jq -ce --arg name "$name" '
    [.[] | select(.name == $name and .state == "uploaded")]
    | if length == 1 then .[0] else error("expected exactly one uploaded asset named " + $name) end
  ' <<<"$assets")"
  id="$(jq -er '.id' <<<"$asset")"
  digest="$(jq -r '.digest // ""' <<<"$asset")"
  temporary="$(mktemp "$folder/.asset.XXXXXXXX")"
  if ! gh api -H 'Accept: application/octet-stream' "$repo/releases/assets/$id" >"$temporary"; then
    rm -f -- "$temporary"
    return 1
  fi
  hash="$(sha256sum <"$temporary")"
  if [[ -n "$digest" && "$digest" != "sha256:${hash%% *}" ]]; then
    echo "GitHub Release asset $name differs from the digest GitHub recorded." >&2
    rm -f -- "$temporary"
    return 1
  fi
  if [[ -n "$checksum" && "$checksum" != "${hash%% *}" ]]; then
    echo "GitHub Release asset $name differs from SHA256SUMS." >&2
    rm -f -- "$temporary"
    return 1
  fi
  mv -- "$temporary" "$folder/$name"
}

mkdir -p -- "$directory"
for name in "$@"; do
  download "$directory" "$name"
done

if [[ "$archives" == true ]]; then
  folder="$directory/github-release"
  mkdir -p -- "$folder"
  download "$folder" SHA256SUMS
  declare -A seen=([SHA256SUMS]=true)
  line_pattern='^([a-f0-9]{64}) [ *]([^[:space:][:cntrl:]]+)$'
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ ! "$line" =~ $line_pattern ]]; then
      echo "Invalid checksum line in SHA256SUMS." >&2
      exit 1
    fi
    checksum="${BASH_REMATCH[1]}"
    name="${BASH_REMATCH[2]}"
    if [[ -n "${seen["$name"]+present}" ]]; then
      echo "Duplicate asset $name in SHA256SUMS." >&2
      exit 1
    fi
    seen["$name"]=true
    download "$folder" "$name" "$checksum"
  done <"$folder/SHA256SUMS"
  if [[ "${#seen[@]}" == 1 ]]; then
    echo "SHA256SUMS names no staged archives." >&2
    exit 1
  fi
fi
