#!/usr/bin/env bash
set -euo pipefail

if [[ "$RUNNER_OS" == Linux ]]; then
  eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"
fi
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1
export HOMEBREW_CACHE="$RUNNER_TEMP/brew-cache"

asset="$(jq -er '.targets.homebrew.consumer_path.path | split("/") | last' .github/intentional/plan.json)"
tap=intentional-release/smoke
brew tap-new --no-git "$tap"
tap_path="$(brew --repository "$tap")"
cp "$RUNNER_TEMP/staged/$asset" "$tap_path/Formula/$asset"
formula="$tap/${asset%.rb}"
if brew command trust >/dev/null 2>&1; then
  brew trust --formula "$formula"
fi
# Seeds the clean cache at the formula's original URL with the staged file $1.
# Homebrew sees the original formula and checks the file's SHA.
serve_staged() {
  local cache
  cache="$(brew --cache --build-from-source "$formula")"
  test -n "$cache"
  mkdir -p "$(dirname "$cache")"
  cp "$1" "$cache"
}
formula_url() {
  brew info --json=v2 "$formula" | jq -er '.formulae[0].urls.stable.url'
}
if [[ -n "${NPM_VERSION:-}" ]]; then
  # The formula installs a package npm does not have yet, by the URL npm will
  # serve it from.
  url="$(formula_url)"
  tarball="$(jq -er --arg url "$url" --arg version "$NPM_VERSION" '
    [.targets.homebrew.follows[] as $target
     | .targets[$target] | select(.kind == "npm") | .consumer_path as $npm
     | $npm.packages[]
      | select("\($npm.registry | rtrimstr("/"))/\(.)/-/\(split("/") | last)-\($version).tgz" == $url)
      | ltrimstr("@") | sub("/"; "-") | "\(.)-\($version).tgz"]
    | first // ""
  ' .github/intentional/plan.json)"
  if [[ -z "$tarball" || ! -f "$RUNNER_TEMP/staged/$tarball" ]]; then
    echo "::error::The formula's URL $url is not the npm tarball URL of a package this release publishes at $NPM_VERSION."
    exit 1
  fi
  serve_staged "$RUNNER_TEMP/staged/$tarball"
elif [[ -n "${INTENTIONAL_RELEASE_FILES:-}" ]]; then
  # Homebrew chooses the asset for this runner.
  url="$(formula_url)"
  prefix="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/releases/download/$STAGING_TAG/"
  file="${url#"$prefix"}"
  if [[ "$file" == "$url" || "$file" == */* || ! -f "$INTENTIONAL_RELEASE_FILES/$file" ]]; then
    echo "::error::The formula's URL $url does not name a staged release archive."
    exit 1
  fi
  serve_staged "$INTENTIONAL_RELEASE_FILES/$file"
fi
brew install --build-from-source "$formula"
brew test "$formula"
