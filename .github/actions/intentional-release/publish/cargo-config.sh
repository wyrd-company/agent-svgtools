#!/usr/bin/env bash
# Refuses to publish to crates.io from a checkout that holds a Cargo config
# file Cargo reads for this directory.
#
# publish-crates-io.yml runs cargo with the crates.io token, in a job that
# holds the run's OIDC token, because trusted publishing needs both in the
# job that publishes. cargo publish --no-verify builds nothing, so no
# dependency or build script runs; what the repository can still steer is
# Cargo's configuration. A config file can name a credential provider, which
# Cargo runs as a program with the token, or a proxy, registry or source the
# token would be sent to. Cargo reads .cargo/config.toml and .cargo/config in
# the working directory and every directory above it, and in CARGO_HOME; not
# in a package's own directory. The checkout's are refused. Those outside it
# come from the runner, not the repository, and are named as a warning.
#
# Usage: cargo-config.sh, from the directory cargo publish runs in.
set -euo pipefail

checkout="$(cd "${GITHUB_WORKSPACE:-$PWD}" && pwd -P)"
here="$(pwd -P)"

# Every config file Cargo reads for this directory, each once.
files=()
directory="$here"
while :; do
  files+=("${directory%/}/.cargo/config.toml" "${directory%/}/.cargo/config")
  [[ "$directory" == / ]] && break
  directory="$(dirname "$directory")"
done
if [[ -n "${CARGO_HOME:-}" ]] && home="$(cd "$CARGO_HOME" 2>/dev/null && pwd -P)"; then
  for file in "$home/config.toml" "$home/config"; do
    if [[ " ${files[*]} " != *" $file "* ]]; then
      files+=("$file")
    fi
  done
fi

refused=0
for file in "${files[@]}"; do
  if [[ ! -e "$file" && ! -L "$file" ]]; then
    continue
  fi
  if [[ "$file" == "$checkout"/* ]]; then
    path="${file#"$checkout"/}"
    echo "::error::The checkout holds $path, which Cargo reads when this job runs cargo publish with the crates.io token. A Cargo config can choose a credential provider, a proxy or a registry that receives the token, so the release chain does not publish to crates.io from a commit that has one. Remove it from the repository's root, or move what it sets into Cargo.toml or the build's own environment, and release again."
    refused=1
  else
    echo "::warning::Cargo reads $file, which this runner provides, when this job runs cargo publish with the crates.io token. Check that it chooses no credential provider, proxy or registry."
  fi
done
if [[ $refused -ne 0 ]]; then
  exit 1
fi
echo "No Cargo config in the checkout steers cargo publish."
