#!/usr/bin/env bash
# The crates.io publisher of the release's run on the standalone chain, as
# publish-crates-io.yml runs it, for each crate in the dependency order the
# plan names them. It reads each crate's entry in the sparse index Cargo
# reads, without cache.
#
# crates.sh check
#   Before the job signs in. A version the index lists unyanked with the
#   staged crate's SHA-256 as its checksum is already published; one it lists
#   with another checksum, or yanked, fails the job. When any crate is not
#   listed, Cargo packages every crate the plan names, as build.yml does, and
#   each unlisted crate must package as the staged bytes, because cargo
#   publish packages it again. Outputs version, and unlisted, the crates to
#   publish.
#
# crates.sh publish
#   After the job signs in. Publishes each crate in UNLISTED, in order, with
#   cargo publish. crates.io refuses an upload of a version it already holds,
#   which an earlier attempt or a first try whose reply was lost uploaded, with
#   "crate version `<version>` is already uploaded", and Cargo refuses a
#   version the index already lists, saying it already exists on the index;
#   the job takes either as published. Before it goes on to the next crate, it
#   waits until the index lists the crate with the staged checksum, because
#   Cargo packages the next crate against the registry, and Cargo's own wait
#   ends after 60 seconds whether or not the index lists it.
#
# crates.sh served
#   Waits until the index lists each crate's version unyanked, checks its
#   checksum against the staged digest, then downloads the crate from where
#   the index's config.json says Cargo downloads it and checks its SHA-256.
#
# Waits read every POLL_SECONDS within one bound of WAIT_SECONDS for the
# step, as registry-wait.sh describes. Runs from a checkout of the tagged
# commit, which holds the plan, with STAGED, the staged files as build.yml
# outputs them; check with VERSIONS, each release unit's version, and
# CARGO_VERSION, the pinned Cargo; publish and served with VERSION, the
# crates' version, which check outputs.
set -euo pipefail
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/registry-wait.sh"

command="${1:?check, publish or served is required}"
: "${STAGED:?the staged files, as build.yml outputs them, are required}"
target="$(jq -ec '.targets["crates-io"]' .github/intentional/plan.json)"
index="$(jq -er '.consumer_path.registry | rtrimstr("/")' <<<"$target")"
mapfile -t crates < <(jq -er '.consumer_path.packages[]' <<<"$target")
if [[ "$command" == check ]]; then
  : "${VERSIONS:?the version of each release unit is required}"
  VERSION="$(jq -er --arg unit "$(jq -er '.release_unit' <<<"$target")" '.[$unit]' <<<"$VERSIONS")"
fi
: "${VERSION:?the version of the crates is required}"

# The staged SHA-256 of crate $1.
staged_of() {
  local file="$1-$VERSION.crate"
  if ! jq -er --arg file "$file" '.targets["crates-io"].files[] | select(.name == $file) | .sha256' <<<"$STAGED"; then
    echo "::error::The build staged no $file." >&2
    return 1
  fi
}
# The index entry's path for crate $1, as Cargo's sparse index lays it out.
entry_of() {
  local lower="${1,,}"
  case "${#lower}" in
    1 | 2) echo "$index/${#lower}/$lower" ;;
    3) echo "$index/3/${lower:0:1}/$lower" ;;
    *) echo "$index/${lower:0:2}/${lower:2:2}/$lower" ;;
  esac
}
# What the index entry in file $1 says of the version: missing, or listed or
# yanked followed by its checksum.
state_in() {
  jq -sr --arg version "$VERSION" '
    map(select(.vers == $version)) | first
    | if . == null then "missing" elif .yanked then "yanked " + .cksum else "listed " + .cksum end
  ' "$1"
}
# Fails for a version the index holds with other bytes than the staged ones.
refuse_other() {
  local crate="$1" state="$2" staged="$3"
  echo "::error::crates.io lists $crate $VERSION as ${state%% *} with the checksum ${state#* }, not the staged $staged. Yank it with cargo yank if this release published it, abandon the release with abandon.yml, and release its changes under a newer version."
  exit 1
}

check() {
  local entry status state staged unlisted=()
  entry="$(mktemp)"
  for crate in "${crates[@]}"; do
    staged="$(staged_of "$crate")"
    read_once status "$(entry_of "$crate")" "$entry" --retry 3 --max-time 60
    case "$status" in
      200) state="$(state_in "$entry")" ;;
      404) state=missing ;;
      *)
        echo "::error::The index $(answered "$status") for $crate, so the job cannot tell whether $crate $VERSION is published. Re-run the failed jobs of the release's run."
        exit 1
        ;;
    esac
    case "$state" in
      "listed $staged") echo "$crate $VERSION is already in the index with the staged checksum, so it is not published again." ;;
      missing) unlisted+=("$crate") ;;
      *) refuse_other "$crate" "$state" "$staged" ;;
    esac
  done
  if ((${#unlisted[@]} > 0)); then
    # cargo publish packages each crate again, so the job compares a fresh
    # package with the staged crate before it signs in.
    local packages=() packaged
    for crate in "${crates[@]}"; do
      packages+=(--package "$crate")
    done
    cargo "+$CARGO_VERSION" package --locked --no-verify "${packages[@]}"
    for crate in "${unlisted[@]}"; do
      staged="$(staged_of "$crate")"
      if [[ ! -f "target/package/$crate-$VERSION.crate" ]]; then
        echo "::error::cargo package wrote no target/package/$crate-$VERSION.crate, so nothing was published."
        exit 1
      fi
      packaged="$(sha256sum <"target/package/$crate-$VERSION.crate")"
      packaged="${packaged%% *}"
      if [[ "$packaged" != "$staged" ]]; then
        echo "::error::Cargo packages $crate $VERSION with the SHA-256 $packaged, not the staged $staged, so nothing was published. Abandon the release with abandon.yml, and release its changes under a newer version."
        exit 1
      fi
    done
    echo "Cargo packages ${unlisted[*]} as the staged crates."
  fi
  {
    echo "version=$VERSION"
    echo "unlisted=${unlisted[*]}"
  } >>"${GITHUB_OUTPUT:-/dev/null}"
}

# Waits until the index lists crate $1 unyanked with the staged checksum $2.
wait_listed() {
  local crate="$1" staged="$2" entry path status state
  entry="$(mktemp)"
  path="$(entry_of "$crate")"
  while :; do
    fetch status "$path" "$entry"
    state=missing
    if [[ "$status" == 200 ]]; then
      state="$(state_in "$entry")"
    fi
    case "$state" in
      "listed $staged")
        echo "The index lists $crate $VERSION with the staged checksum, $(waited) seconds after the first read."
        return
        ;;
      missing) ;;
      *) refuse_other "$crate" "$state" "$staged" ;;
    esac
    echo "The index does not list $crate $VERSION yet: $path $(answered "$status")."
    if ! pause; then
      echo "::error::The index did not list $crate $VERSION within $WAIT_SECONDS seconds of the first read: $path $(answered "$status"). Re-run the failed jobs of the release's run to wait again."
      exit 1
    fi
  done
}

publish() {
  local output
  read -r -a unlisted <<<"${UNLISTED:-}"
  for crate in "${crates[@]}"; do
    if [[ " ${unlisted[*]} " != *" $crate "* ]]; then
      continue
    fi
    output="$(mktemp)"
    if cargo "+$CARGO_VERSION" publish --locked --no-verify --package "$crate" >"$output" 2>&1; then
      cat "$output"
    else
      cat "$output"
      if ! grep -Fq "crate version \`$VERSION\` is already uploaded" "$output" &&
        ! grep -Fq "crate $crate@$VERSION already exists on" "$output"; then
        echo "::error::cargo publish of $crate $VERSION failed."
        exit 1
      fi
      echo "crates.io already holds $crate $VERSION, so it is not published again."
    fi
    wait_listed "$crate" "$(staged_of "$crate")"
  done
}

served() {
  local crate staged config dl url download status digest
  config="$(mktemp)"
  download="$(mktemp)"
  for crate in "${crates[@]}"; do
    staged="$(staged_of "$crate")"
    wait_listed "$crate" "$staged"
    while [[ -z "${dl:-}" ]]; do
      fetch status "$index/config.json" "$config"
      if [[ "$status" == 200 ]]; then
        dl="$(jq -er '.dl' "$config")"
        continue
      fi
      echo "The index's $index/config.json $(answered "$status")."
      if ! pause; then
        echo "::error::crates.io did not serve $crate $VERSION within $WAIT_SECONDS seconds of the first read: the index's $index/config.json, which names where Cargo downloads it, $(answered "$status"). Re-run the failed jobs of the release's run to wait again."
        exit 1
      fi
    done
    # Cargo appends /<crate>/<version>/download to a dl without markers.
    if [[ "$dl" == *"{"* ]]; then
      local prefix
      prefix="$(entry_of "$crate")"
      prefix="${prefix#"$index"/}"
      prefix="${prefix%/*}"
      url="${dl//\{crate\}/$crate}"
      url="${url//\{version\}/$VERSION}"
      url="${url//\{prefix\}/$prefix}"
      url="${url//\{lowerprefix\}/${prefix,,}}"
      url="${url//\{sha256-checksum\}/$staged}"
    else
      url="$dl/$crate/$VERSION/download"
    fi
    while :; do
      fetch status "$url" "$download"
      if [[ "$status" == 200 ]]; then
        break
      fi
      echo "$url does not serve $crate $VERSION yet: it $(answered "$status")."
      if ! pause; then
        echo "::error::crates.io did not serve $crate $VERSION within $WAIT_SECONDS seconds of the first read: $url $(answered "$status"). Re-run the failed jobs of the release's run to wait again."
        exit 1
      fi
    done
    digest="$(sha256sum <"$download")"
    digest="${digest%% *}"
    if [[ "$digest" != "$staged" ]]; then
      echo "::error::$url serves $crate $VERSION with the SHA-256 $digest, not the staged $staged. Yank it with cargo yank, abandon the release with abandon.yml, and release its changes under a newer version."
      exit 1
    fi
    echo "crates.io serves $crate $VERSION with the staged bytes from $url."
  done
}

case "$command" in
  check) check ;;
  publish | served) "$command" ;;
  *)
    echo "::error::Unknown command $command."
    exit 1
    ;;
esac
