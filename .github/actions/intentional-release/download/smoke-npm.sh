#!/usr/bin/env bash
set -euo pipefail

native() {
  if [[ "${RUNNER_OS:-}" == Windows ]]; then
    cygpath -m "$1"
  else
    printf '%s\n' "$1"
  fi
}
posix() {
  if [[ "${RUNNER_OS:-}" == Windows ]]; then
    cygpath -u "$1"
  else
    printf '%s\n' "$1"
  fi
}

runner_files="$(posix "$RUNNER_TEMP")"
tools="$runner_files/npm-smoke-tools"
tools_native="$(native "$tools")"
if [[ "${1:-}" == tools ]]; then
  mkdir -p "$tools"
  cd "$tools"
  export npm_config_userconfig="$tools_native/npmrc"
  export npm_config_globalconfig="$tools_native/npm-globalrc"
  export npm_config_cache="$tools_native/cache"
  npm install --registry https://registry.npmjs.org --ignore-scripts --no-audit --no-fund \
    "npm@$NPM_VERSION" "pnpm@$PNPM_VERSION" "verdaccio@$VERDACCIO_VERSION"
  node -p 'process.execPath' >node-path
  exit
fi

npm() {
  node "$tools_native/node_modules/npm/bin/npm-cli.js" "$@"
}
pnpm() {
  "$tools/node_modules/.bin/pnpm" "$@"
}
# jq ends its lines with CRLF on Windows. Its --binary option stops that, but
# jq 1.6, which Ubuntu 22.04 runners have, refuses the option on Linux.
jq() {
  command jq "$@" | tr -d '\r'
}

# An installer uses its usual download path when INTENTIONAL_RELEASE_FILES
# is unset. A release that does not carry the GitHub Release passes it empty.
if [[ -n "${INTENTIONAL_RELEASE_FILES:-}" ]]; then
  INTENTIONAL_RELEASE_FILES="$(native "$INTENTIONAL_RELEASE_FILES")"
  export INTENTIONAL_RELEASE_FILES
else
  unset INTENTIONAL_RELEASE_FILES
fi

target="${TARGET:-npm}"
mkdir -p "$runner_files/npm-tested"
# npm-coverage gathers the reports of several targets into one folder.
tested_file="$runner_files/npm-tested/$target-${NPM_SMOKE_INDEX:-0}.txt"
: >"$tested_file"
helper="$(native "$PWD/.github/actions/intentional-release/download/smoke-npm.mjs")"
packages="$(node "$helper" list "$(native "$runner_files/staged")" "$target" "$VERSION")"
work="$(mktemp -d "$runner_files/npm.XXXXXXXX")"
cd "$work"
work_native="$(native "$work")"
export npm_config_userconfig="$work_native/npmrc"
export npm_config_globalconfig="$work_native/npm-globalrc"
export npm_config_cache="$work_native/cache"

stand_in="$work/registry"
mkdir "$stand_in"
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
verdaccio_node="$(posix "$(tr -d '\r' <"$tools/node-path")")"
# Let the OS choose the port so two smoke jobs on one host each use their
# own registry and cannot read or publish to the other's.
"$verdaccio_node" - "$tools_native" "$(native "$stand_in")" >"$stand_in/log" 2>&1 <<'JS' &
const { writeFileSync } = require("node:fs");
const { join } = require("node:path");
const [tools, directory] = process.argv.slice(2);
const { runServer } = require(join(tools, "node_modules/verdaccio"));
runServer(join(directory, "config.yml")).then((app) => {
  const server = app.listen(0, "127.0.0.1", () => {
    writeFileSync(join(directory, "port"), String(server.address().port));
  });
});
JS
server=$!
trap 'kill "$server" 2>/dev/null || true' EXIT
for ((attempt=0; attempt<30; attempt++)); do
  if [[ -s "$stand_in/port" ]] || ! kill -0 "$server" 2>/dev/null; then
    break
  fi
  sleep 1
done
if [[ ! -s "$stand_in/port" ]]; then
  cat "$stand_in/log" >&2
  exit 1
fi
registry="http://127.0.0.1:$(cat "$stand_in/port")"

# The stand-in accepts only this job's throwaway token and all uploads go to
# loopback, including packages whose manifest has its own publish registry. A
# manifest can also ask for provenance, which needs an OIDC token this job does
# not have.
token="$(curl --silent --show-error --fail --request PUT --header 'Content-Type: application/json' \
  --data '{"name":"smoke","password":"local-smoke-test","email":"smoke@example.invalid"}' \
  "$registry/-/user/org.couchdb.user:smoke" | jq -er '.token')"
printf '//%s/:_authToken=%s\n' "${registry#http://}" "$token" >"$work/npmrc"
while IFS=$'\t' read -r package file; do
  if [[ "$package" == @*/* ]]; then
    printf '%s:registry=%s\n' "${package%%/*}" "$registry" >>"$work/npmrc"
  fi
  npm publish --registry "$registry" --tag smoke --ignore-scripts --provenance=false "$(native "$runner_files/staged/$file")"
done < <(jq -r --arg target "$target" 'sort_by(.target == $target) | .[] | [.name, .file] | @tsv' <<<"$packages")

client_folder() {
  mkdir "$1"
  cd "$1"
  printf '{"name":"smoke-client","private":true}\n' >package.json
  local path
  path="$(native "$PWD")"
  export npm_config_userconfig="$path/npmrc"
  export npm_config_globalconfig="$path/npm-globalrc"
  export npm_config_cache="$path/cache"
  export XDG_CONFIG_HOME="$path/config"
  export XDG_DATA_HOME="$path/data"
  export XDG_CACHE_HOME="$path/pnpm-cache"
  export PNPM_HOME="$path/pnpm-home"
}

test_package() {
  local package="$1" platforms="$2" client="$3" launcher bins found bin platform number=0
  launcher="$(native "$PWD/node_modules/$package")"
  bins="$(node "$helper" bins "$launcher" "$package" "$VERSION")"
  found="$(node "$helper" find "$launcher" "$package" "$VERSION" "$platforms")"
  while IFS= read -r bin; do
    [[ -n "$bin" ]] || continue
    if ! "./node_modules/.bin/$bin" --help; then
      echo "::error::$client: $package@$VERSION command $bin failed with --help."
      return 1
    fi
  done <<<"$bins"

  [[ "$found" != "[]" ]] || return 0
  while IFS= read -r platform; do
    number=$((number + 1))
    mv "$(posix "$platform")" "$PWD/hidden-platform-$number"
  done < <(jq -r '.[].folder' <<<"$found")
  while IFS= read -r bin; do
    [[ -n "$bin" ]] || continue
    if "./node_modules/.bin/$bin" --help; then
      echo "::error::$client: $package@$VERSION command $bin still succeeds without its platform package. It did not start its program."
      return 1
    fi
  done <<<"$bins"
  # The same platforms passed with npm before this pnpm install ran.
  if [[ "$client" == pnpm ]]; then
    jq -r '.[].name' <<<"$found" >>"$tested_file"
  fi
}

number=0
while IFS= read -r metadata; do
  package="$(jq -r '.name' <<<"$metadata")"
  platforms="$(jq -c '.platforms' <<<"$metadata")"
  number=$((number + 1))
  (
    client_folder "$work/npm-$number"
    npm install --registry "$registry" --no-audit --no-fund "$package@$VERSION"
    test_package "$package" "$platforms" npm
  )
  (
    client_folder "$work/pnpm-$number"
    if pnpm add --color=false --registry "$registry" --reporter=append-only "$package@$VERSION" >install.log 2>&1; then
      cat install.log
    else
      cat install.log
      if [[ "$platforms" != '[]' ]] || ! grep -q ERR_PNPM_IGNORED_BUILDS install.log; then
        echo "::error::pnpm could not install $package@$VERSION with its default settings."
        exit 1
      fi
      # pnpm lists blocked packages as comma-separated name@version entries.
      ignored="$(sed -n 's/.*Ignored build scripts: //p' install.log | tr -d '\r' | tr ',' '\n')"
      allow=()
      while read -r name; do
        [[ -n "$name" ]] && allow+=("--allow-build=${name%@*}")
      done <<<"$ignored"
      if [[ ${#allow[@]} -eq 0 ]]; then
        exit 1
      fi
      client_folder "$work/pnpm-$number-allowed"
      pnpm add --color=false --registry "$registry" --reporter=append-only "${allow[@]}" "$package@$VERSION"
      echo "::warning::$package@$VERSION requires pnpm users to approve these install scripts: ${allow[*]}."
    fi
    test_package "$package" "$platforms" pnpm
  )
done < <(jq -c --arg target "$target" '.[] | select(.target == $target and (.platform | not))' <<<"$packages")
