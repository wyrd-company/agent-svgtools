#!/usr/bin/env bash
set -euo pipefail

# An installer uses its usual download path when INTENTIONAL_RELEASE_FILES is
# unset. A release that does not carry the GitHub Release passes it empty.
if [[ -z "${INTENTIONAL_RELEASE_FILES:-}" ]]; then
  unset INTENTIONAL_RELEASE_FILES
fi

runner_files="$RUNNER_TEMP"
if [[ "${RUNNER_OS:-}" == Windows ]]; then
  runner_files="$(cygpath -u "$runner_files")"
fi
work="$(mktemp -d "$runner_files/npm.XXXXXXXX")"
packages="$(jq -er '.targets.npm.consumer_path.packages[]' .github/intentional/plan.json)"
# Evaluate npm configuration outside the adopting checkout.
cd "$work"
npm_paths="$work"
if [[ "${RUNNER_OS:-}" == Windows ]]; then
  # npm is a native Node process even when this script runs under Git Bash.
  npm_paths="$(cygpath -m "$work")"
fi
export npm_config_userconfig="$npm_paths/npmrc"
export npm_config_globalconfig="$npm_paths/npm-globalrc"
export npm_config_cache="$npm_paths/cache"
registry=https://registry.npmjs.org
if [[ -n "${VERDACCIO_VERSION:-}" ]]; then
  stand_in="$work/registry"
  registry=http://127.0.0.1:4873
  mkdir -p "$stand_in"
  npm install --prefix "$stand_in" --ignore-scripts --no-audit --no-fund "verdaccio@$VERDACCIO_VERSION"
  cat >"$stand_in/config.yml" <<'YAML'
storage: ./storage
max_body_size: 256mb
auth:
  htpasswd:
    file: ./htpasswd
uplinks:
  npmjs:
    url: https://registry.npmjs.org/
packages:
  '**':
    access: $all
    publish: $authenticated
    proxy: npmjs
YAML
  node "$stand_in/node_modules/verdaccio/bin/verdaccio" --listen 127.0.0.1:4873 --config "$stand_in/config.yml" >"$stand_in/log" 2>&1 &
  server=$!
  trap 'kill "$server" 2>/dev/null || true' EXIT
  for ((attempt=0; attempt<30; attempt++)); do
    if curl --silent --fail "$registry/-/ping" >/dev/null; then
      break
    fi
    sleep 1
  done
  if ! curl --silent --show-error --fail "$registry/-/ping" >/dev/null; then
    cat "$stand_in/log" >&2
    exit 1
  fi
  # All writes below go to this throwaway registry. Do not use the runner's npm credentials.
  token="$(curl --silent --show-error --fail --request PUT --header 'Content-Type: application/json' \
    --data '{"name":"smoke","password":"local-smoke-test","email":"smoke@example.invalid"}' \
    "$registry/-/user/org.couchdb.user:smoke" | jq -er '.token')"
  printf '//127.0.0.1:4873/:_authToken=%s\n' "$token" >"$work/npmrc"
  while IFS= read -r package; do
    if [[ "$package" == @*/* ]]; then
      printf '%s:registry=%s\n' "${package%%/*}" "$registry" >>"$work/npmrc"
    fi
    file="${package#@}"
    file="${file/\//-}-$VERSION.tgz"
    npm publish --registry "$registry" --tag smoke --ignore-scripts "$runner_files/staged/$file"
  done <<<"$packages"
fi

number=0
while IFS= read -r package; do
  number=$((number + 1))
  client="$work/client-$number"
  mkdir "$client"
  if [[ -n "${VERDACCIO_VERSION:-}" ]]; then
    source="$package@$VERSION"
  else
    file="${package#@}"
    file="${file/\//-}-$VERSION.tgz"
    source="$runner_files/staged/$file"
  fi
  npm install --prefix "$client" --registry "$registry" --no-audit --no-fund "$source"
  npm ls --prefix "$client" --all
  manifest="$client/node_modules/$package/package.json"
  jq -e --arg name "$package" --arg version "$VERSION" \
    '.name == $name and .version == $version' "$manifest" >/dev/null
  bins="$(jq -r 'if (.bin | type) == "string" then .name | split("/") | last else (.bin // {}) | keys[] end' "$manifest")"
  while IFS= read -r bin; do
    if [[ -n "$bin" ]]; then
      "$client/node_modules/.bin/$bin" --help
    fi
  done <<<"$bins"
done <<<"$packages"
