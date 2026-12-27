#!/usr/bin/env bash
# The npm publisher of the release's run on the standalone chain, as
# publish-npm.yml runs it, for each package in the order the plan names them.
#
# npm.sh publish <folder>
#   Publishes the staged platform packages and waits until npm serves their
#   bytes before publishing the other packages. It
#   reads the abbreviated package document npm install reads. A version the
#   document lists with the staged tarball's SHA-512 integrity is already
#   published; one it lists with another integrity fails the job. Any other
#   is published with npm publish. npm, its client or its registry, refuses
#   an upload of a version it already holds, which an earlier attempt or a
#   first try whose reply was lost uploaded and npm does not list yet, with
#   "You cannot publish over the previously published versions"; the job
#   takes that as published, and served checks the bytes npm serves.
#
# npm.sh served
#   Waits until npm lists each package's version and serves its tarball,
#   reading every POLL_SECONDS within one bound of WAIT_SECONDS, as
#   registry-wait.sh describes, then checks the tarball against the staged
#   digest and npm's own integrity.
#
# Runs from a checkout of the tagged commit, which holds the plan, with
# VERSION, the npm release unit's version, and for served STAGED, the staged
# files as build.yml outputs them.
set -euo pipefail
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/registry-wait.sh"

command="${1:?publish or served is required}"
: "${VERSION:?the version of the npm packages is required}"
target="${TARGET:-npm}"
plan="$(jq -ec --arg target "$target" '.targets[$target] | select(.kind == "npm") | .consumer_path' .github/intentional/plan.json)"
registry="$(jq -er '.registry | rtrimstr("/")' <<<"$plan")"
mapfile -t packages < <(jq -er '.packages[]' <<<"$plan")

# The file npm pack writes for package $1.
tarball_of() {
  local name="${1#@}"
  echo "${name/\//-}-$VERSION.tgz"
}
document_of() {
  echo "$registry/$(jq -rn --arg package "$1" '$package | @uri')"
}
integrity_of() {
  echo "sha512-$(openssl dgst -sha512 -binary "$1" | base64 -w0)"
}
# Whether the package document $1 gives the integrity $2 for the version.
lists_integrity() {
  jq -e --arg version "$VERSION" --arg integrity "$2" '
    .versions[$version].dist.integrity // "" | split(" ") | index($integrity) != null
  ' "$1" >/dev/null
}
accept=(--header 'Accept: application/vnd.npm.install-v1+json')

publish_group() {
  local folder="$1" tag="$2" package document status
  shift 2
  document="$(mktemp)"
  for package in "$@"; do
    local archive integrity listed output
    archive="$folder/$(tarball_of "$package")"
    integrity="$(integrity_of "$archive")"
    read_once status "$(document_of "$package")" "$document" "${accept[@]}" --retry 3 --max-time 60
    case "$status" in
      200)
        listed="$(jq -r --arg version "$VERSION" 'if .versions[$version] == null then "" else .versions[$version].dist.integrity // "none" end' "$document")"
        ;;
      404) listed="" ;;
      *)
        echo "::error::npm's package document for $package $(answered "$status"), so the job cannot tell whether $package@$VERSION is published. Re-run the failed jobs of the release's run."
        exit 1
        ;;
    esac
    if [[ -n "$listed" ]]; then
      if lists_integrity "$document" "$integrity"; then
        echo "$package@$VERSION is already on npm with the staged tarball's integrity, so it is not published again."
        continue
      fi
      echo "::error::npm already has $package@$VERSION with the integrity $listed, not the staged tarball's $integrity, so nothing was published. Abandon the release with abandon.yml, and release its changes under a newer version."
      exit 1
    fi
    output="$(mktemp)"
    local -a publish_args=(publish --ignore-scripts --access public --registry "$registry/")
    if [[ -n "$tag" ]]; then
      publish_args+=(--tag "$tag")
    fi
    if npm "${publish_args[@]}" -- "$archive" >"$output" 2>&1; then
      cat "$output"
      if [[ -n "$tag" ]]; then
        echo "Published $package@$VERSION with the tag $tag."
      else
        echo "Published $package@$VERSION."
      fi
    else
      cat "$output"
      if ! grep -Fq "You cannot publish over the previously published versions: $VERSION." "$output"; then
        echo "::error::npm publish of $package@$VERSION failed."
        exit 1
      fi
      echo "npm already holds $package@$VERSION, which the job's read did not list, so it is not published again. The served job checks the bytes npm serves."
    fi
  done
}

publish() {
  local folder packed package tag="" document tarball
  local -a platforms others
  folder="$(cd "${1:?the folder of staged tarballs is required}" && pwd)"
  packed="$(node --input-type=module - "$folder" "$target" "$VERSION" <<'JS'
import { stagedPackages } from "./.github/actions/intentional-release/npm-packages.mjs";
const [folder, target, version] = process.argv.slice(2);
console.log(JSON.stringify(stagedPackages(folder, target, version)));
JS
)"
  mapfile -t platforms < <(jq -r '.[] | select(.platform) | .name' <<<"$packed")
  mapfile -t others < <(jq -r '.[] | select(.platform | not) | .name' <<<"$packed")
  # Leave stable tags implicit so npm refuses moving latest backward.
  if [[ "${VERSION%%+*}" == *-* ]]; then
    tag=next
  fi
  # npm reads no configuration of the checkout's or runner's, and npm 11
  # rejects loading the same path for both user and global config layers.
  local config_dir
  config_dir="$(mktemp -d)"
  if [[ -z "${NPM_CONFIG_USERCONFIG:-}" && -z "${npm_config_userconfig:-}" ]]; then
    export NPM_CONFIG_USERCONFIG="$config_dir/userconfig"
  fi
  if [[ -z "${NPM_CONFIG_GLOBALCONFIG:-}" && -z "${npm_config_globalconfig:-}" ]]; then
    export NPM_CONFIG_GLOBALCONFIG="$config_dir/globalconfig"
  fi
  unset NPM_CONFIG_REGISTRY npm_config_registry
  cd "$(mktemp -d)"
  if ((${#platforms[@]} > 0)); then
    publish_group "$folder" "$tag" "${platforms[@]}"
    document="$(mktemp)"
    tarball="$(mktemp)"
    for package in "${platforms[@]}"; do
      verify_served "$package" "$(sha256_of "$folder/$(tarball_of "$package")")" "$document" "$tarball"
    done
  fi
  publish_group "$folder" "$tag" "${others[@]}"
}

sha256_of() {
  local digest
  digest="$(sha256sum <"$1")"
  echo "${digest%% *}"
}

verify_served() {
  local package="$1" staged="$2" document="$3" tarball="$4"
  local url status from download path last digest integrity
  url="$(document_of "$package")"
  while :; do
    fetch status "$url" "$document" "${accept[@]}"
    from=""
    download=""
    if [[ "$status" == 200 ]]; then
      from="$(jq -r --arg version "$VERSION" '.versions[$version].dist.tarball // ""' "$document")"
    fi
    # npm can list a version before it serves the tarball.
    if [[ -n "$from" ]]; then
      fetch download "$from" "$tarball"
    fi
    if [[ "$download" == 200 ]]; then
      break
    fi
    if [[ -n "$from" ]]; then
      path="$from" last="$(answered "$download")"
      echo "npm lists $package@$VERSION, and $path $last."
    else
      path="$url" last="$(answered "$status")"
      echo "npm does not list $package@$VERSION yet: $path $last."
    fi
    if ! pause; then
      echo "::error::npm did not serve $package@$VERSION within $WAIT_SECONDS seconds of the first read: $path $last. Re-run the failed jobs of the release's run to wait again."
      exit 1
    fi
  done
  digest="$(sha256_of "$tarball")"
  integrity="$(integrity_of "$tarball")"
  if [[ "$digest" != "$staged" ]]; then
    echo "::error::npm serves $package@$VERSION from $from with the SHA-256 $digest, not the staged $staged. Deprecate the version with npm deprecate, abandon the release with abandon.yml, and release its changes under a newer version."
    exit 1
  fi
  if ! lists_integrity "$document" "$integrity"; then
    echo "::error::npm lists $package@$VERSION with the integrity $(jq -r --arg version "$VERSION" '.versions[$version].dist.integrity // "none"' "$document"), not its tarball's $integrity. Deprecate the version with npm deprecate, abandon the release with abandon.yml, and release its changes under a newer version."
    exit 1
  fi
  echo "npm serves $package@$VERSION with the staged tarball, $(waited) seconds after the first read."
}

served() {
  : "${STAGED:?the staged files, as build.yml outputs them, are required}"
  local package document tarball
  document="$(mktemp)"
  tarball="$(mktemp)"
  for package in "${packages[@]}"; do
    local file staged
    file="$(tarball_of "$package")"
    if ! staged="$(jq -er --arg target "$target" --arg file "$file" '.targets[$target].files[] | select(.name == $file) | .sha256' <<<"$STAGED")"; then
      echo "::error::The build staged no $file for $package."
      exit 1
    fi
    verify_served "$package" "$staged" "$document" "$tarball"
  done
}

case "$command" in
  publish) publish "${2:-}" ;;
  served) served ;;
  *)
    echo "::error::Unknown command $command."
    exit 1
    ;;
esac
