#!/usr/bin/env bash
# Checks the Intentional CLI this repository records, before any of its code
# runs, and writes the SHA-256 of this runner's archive, from the release's
# verified attestation, as the step output archive-sha256.
#
# Usage: check-pin.sh RECORDED_ACTION
#
# RECORDED_ACTION is the repository's .github/actions/intentional/action.yml,
# whose one step is `uses: <repository>@<commit> # <tag>`. The environment
# names the CLI's repository, INTENTIONAL_REPOSITORY, the template's
# compatibility line, INTENTIONAL_LINE, such as 0.6 or 1, and its minimum,
# INTENTIONAL_MINIMUM, such as 0.6.3; gh reads GH_TOKEN.
#
# The pin is refused unless its tag is a stable version within the line and
# not older than the minimum; the tag names the recorded commit; the tag's
# release is published, not a draft, and immutable; and GitHub's release
# attestation for it, which gh verifies, names the repository, the tag and
# its tag object, and exactly one asset with this runner's archive name.
set -euo pipefail

refuse() {
  echo "::error::$1 Change the recorded pin in $recorded, or the template, and run again."
  exit 1
}

if [[ $# -ne 1 ]]; then
  echo "::error::Usage: check-pin.sh RECORDED_ACTION"
  exit 2
fi
recorded="$1"
repository="${INTENTIONAL_REPOSITORY:?}"
line="${INTENTIONAL_LINE:?}"
minimum="${INTENTIONAL_MINIMUM:?}"
if [[ ! -f "$recorded" ]]; then
  echo "::error::$recorded is missing. It records the Intentional CLI this repository's release chain runs; apply the release-chain template again to write it."
  exit 1
fi

# The one recorded pin: the Action's commit, and its tag as the comment.
escaped="${repository//./\\.}"
mapfile -t pins < <(grep -E "^[[:space:]]*-?[[:space:]]*uses:[[:space:]]*${escaped}@" "$recorded" || true)
if [[ ${#pins[@]} -ne 1 ]]; then
  refuse "$recorded must record $repository in one step, as uses: $repository@<commit> # <version>."
fi
pattern="^    - uses: ${escaped}@([0-9a-f]{40})[[:space:]]+#[[:space:]]+([^[:space:]]+)[[:space:]]*$"
if [[ ! "${pins[0]}" =~ $pattern ]]; then
  refuse "$recorded records $repository as '${pins[0]#"${pins[0]%%[![:space:]]*}"}', not uses: $repository@<40-character commit> # <version>."
fi
commit="${BASH_REMATCH[1]}"
tag="${BASH_REMATCH[2]}"

# Everything else in the file is the template's, so GitHub runs that one step
# with the checked digest and nothing besides. A template upgrade changes this
# text and the template's file together.
before="$(
  cat <<'TEMPLATE'
# Written by Intentional Release's release-chain template. The line between
# the toha:user markers is this repository's: it records the Intentional CLI
# the release chain runs, as the commit of the CLI's Action with the release
# tag as its comment. Renovate or a person moves it, and template
# upgrades keep it. The rest of the file is the template's.
name: Intentional CLI
description: >-
  Installs the Intentional CLI this repository records. The release chain's install action checks the pin first and passes the archive digest from the release's verified attestation.
inputs:
  archive-sha256:
    description: The SHA-256 of this runner's Intentional archive, from the release's verified attestation.
    required: true
runs:
  using: composite
  steps:
    # >>> toha:user intentional-cli >>>
TEMPLATE
)"
after="$(
  cat <<'TEMPLATE'
    # <<< toha:user intentional-cli <<<
      with:
        command: none
        archive-sha256: ${{ inputs.archive-sha256 }}
TEMPLATE
)"
if [[ "$(cat "$recorded")" != "$before"$'\n'"${pins[0]}"$'\n'"$after" ]]; then
  refuse "$recorded differs from the release-chain template's file in more than the recorded pin. Apply the template again with --update and keep only the uses: line between the toha:user markers as yours."
fi

# A stable version, within the line and not older than the minimum.
stable='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
if [[ ! "$tag" =~ $stable ]]; then
  refuse "The recorded Intentional CLI $tag is not a stable version, such as 0.6.3; the release chain runs only stable releases."
fi
version=("${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}")
if [[ ! "$minimum" =~ $stable ]]; then
  echo "::error::The template's minimum Intentional CLI, $minimum, is not a stable version."
  exit 1
fi
least=("${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}")
if [[ "${version[0]}" == 0 ]]; then
  in_line="0.${version[1]}"
else
  in_line="${version[0]}"
fi
if [[ "$in_line" != "$line" ]]; then
  refuse "The recorded Intentional CLI $tag is in the compatibility line $in_line, and this template works with the line $line, from $minimum."
fi
for index in 0 1 2; do
  if ((version[index] > least[index])); then
    break
  fi
  if ((version[index] < least[index])); then
    refuse "The recorded Intentional CLI $tag is older than $minimum, the oldest release this template works with."
  fi
done

# The tag names the recorded commit, through an annotated tag object.
ref="$(gh api "repos/$repository/git/ref/tags/$tag")" ||
  refuse "$repository has no tag $tag."
tag_object="$(jq -er '.object.sha' <<<"$ref")"
object="$tag_object"
type="$(jq -er '.object.type' <<<"$ref")"
for _ in 1 2 3 4; do
  [[ "$type" == tag ]] || break
  annotated="$(gh api "repos/$repository/git/tags/$object")"
  object="$(jq -er '.object.sha' <<<"$annotated")"
  type="$(jq -er '.object.type' <<<"$annotated")"
done
if [[ "$type" != commit || "$object" != "$commit" ]]; then
  refuse "Tag $tag of $repository names $object, not the recorded commit $commit."
fi

# The release is published, not a draft, and immutable.
release="$(gh api "repos/$repository/releases/tags/$tag")" ||
  refuse "$repository has no published release for $tag."
if ! jq -e '.draft == false and .immutable == true and (.published_at | type == "string" and length > 0)' <<<"$release" >/dev/null; then
  refuse "The release $tag of $repository is not a published, immutable release."
fi

# This runner's archive, by name, in GitHub's verified release attestation.
case "$(uname -s)-$(uname -m)" in
  Linux-x86_64) asset=intentional-linux-x86_64.tar.gz ;;
  Linux-aarch64 | Linux-arm64) asset=intentional-linux-arm64.tar.gz ;;
  *)
    echo "::error::Intentional is installed on Linux x86_64 or arm64 runners only."
    exit 1
    ;;
esac
verified="$(gh release verify "$tag" --repo "$repository" --format json)" ||
  refuse "GitHub's release attestation for $tag of $repository did not verify."
digest="$(jq -er --arg repository "$repository" --arg tag "$tag" --arg object "$tag_object" --arg asset "$asset" '
  .verificationResult.statement
  | if .predicate.repository != $repository or .predicate.tag != $tag then error("predicate")
    elif ([.subject[] | select(.name == null and .digest.sha1 == $object)] | length) != 1 then error("tag subject")
    else [.subject[] | select(.name == $asset)] end
  | if length != 1 then error("asset subject") else .[0].digest.sha256 end
  | if type == "string" and test("^[0-9a-f]{64}$") then . else error("digest") end
' <<<"$verified" 2>/dev/null)" ||
  refuse "GitHub's release attestation for $tag of $repository does not name $repository, the tag $tag and its tag object, and one $asset with its SHA-256."

echo "archive-sha256=$digest" >>"$GITHUB_OUTPUT"
echo "Intentional CLI $tag, $commit: $asset is $digest, as GitHub's release attestation records."
