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
if [[ -n "${INTENTIONAL_RELEASE_FILES:-}" ]]; then
  # Seed the clean cache at the formula's original URL. Homebrew sees the
  # original formula, chooses the asset for this runner, and checks its SHA.
  url="$(brew info --json=v2 "$formula" | jq -er '.formulae[0].urls.stable.url')"
  prefix="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/releases/download/$STAGING_TAG/"
  file="${url#"$prefix"}"
  if [[ "$file" == "$url" || "$file" == */* || ! -f "$INTENTIONAL_RELEASE_FILES/$file" ]]; then
    echo "::error::The formula's URL $url does not name a staged release archive."
    exit 1
  fi
  cache="$(brew --cache --build-from-source "$formula")"
  test -n "$cache"
  mkdir -p "$(dirname "$cache")"
  cp "$INTENTIONAL_RELEASE_FILES/$file" "$cache"
fi
brew install --build-from-source "$formula"
brew test "$formula"
