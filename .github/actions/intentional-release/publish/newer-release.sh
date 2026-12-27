#!/usr/bin/env bash
# Guards publishers against rolling back newer published releases on single-job
# re-runs, verifying actual published target state rather than assuming every
# cut source tag finished publishing.
#
# Usage:
#   newer-release.sh formula-newer <existing-formula> <staged-formula> [staged-version]
#     Prints the existing formula's SemVer version if the existing formula's
#     version (from an explicit `version "..."` stanza or derived consistently
#     from its formula `url "..."` stanzas) is higher than the staged formula's
#     version (falling back to optional [staged-version]); otherwise prints
#     nothing.
#
#   newer-release.sh action-major <unit> <version> <target-commit>
#     Reads .intentional/release-model.json for <unit>'s primary tag template,
#     queries remote tags from origin (or SOURCE_REMOTE), and prints the newest
#     stable release tag of <unit> in the same major line whose peeled commit
#     equals <target-commit> and whose SemVer is higher than <version>. Prints
#     nothing when <target-commit> does not correspond to a newer same-major
#     release (for example when a newer tag was abandoned before moving the
#     floating major tag). Fails closed on lookup or model errors.
#
#   newer-release.sh candidates <unit> <version>
#     Reads .intentional/release-model.json for <unit>'s primary tag template,
#     queries remote tags from origin (or SOURCE_REMOTE), and prints every
#     stable SemVer version of <unit> higher than <version>, sorted highest
#     first, one bare version per line, so registry publishers can probe which
#     newer versions were actually published. Fails closed on lookup or model
#     errors.
set -euo pipefail

mode="${1:?mode (formula-newer, action-major, or candidates) is required}"
shift

read_remote_tags() {
  local unit="$1" out_tags="$2" out_template_var="$3"
  local model=".intentional/release-model.json"
  if [[ ! -f "$model" ]]; then
    echo "::error::$model is missing; cannot check whether a newer release exists for $unit." >&2
    exit 1
  fi
  local tmpl
  tmpl="$(jq -er --arg unit "$unit" '
    .release_units[$unit].tags
    | if type == "array" then [ .[] | select(.role == "primary") ] | first | .template
      elif type == "object" then ([ .[] | select(.role == "primary") ] | first | .template) // .primary.template
      else empty end
  ' "$model")"
  local remote="${SOURCE_REMOTE:-origin}"
  git_remote() {
    if [[ -n "${GH_TOKEN:-}" && -n "${GITHUB_SERVER_URL:-}" ]]; then
      local auth
      auth="$(printf 'x-access-token:%s' "$GH_TOKEN" | base64 -w0)"
      echo "::add-mask::$auth"
      GIT_CONFIG_COUNT=1 \
      GIT_CONFIG_KEY_0="http.$GITHUB_SERVER_URL/.extraheader" \
      GIT_CONFIG_VALUE_0="AUTHORIZATION: basic $auth" \
        git "$@"
    else
      git "$@"
    fi
  }
  if ! git_remote ls-remote --tags "$remote" >"$out_tags"; then
    echo "::error::Could not read remote tags from $remote to check whether a newer release exists for $unit." >&2
    exit 1
  fi
  printf -v "$out_template_var" '%s' "$tmpl"
}

case "$mode" in
  action-major)
    unit="${1:?release unit is required}"
    version="${2:?release version is required}"
    target_commit="${3:?current floating major tag commit is required}"
    tags_file="$(mktemp)"
    trap 'rm -f "$tags_file"' EXIT
    template=""
    read_remote_tags "$unit" "$tags_file" template
    node --input-type=module - "$tags_file" "$unit" "$template" "$version" "$target_commit" <<'NODE'
import { readFileSync } from "node:fs";

const [tagsFile, unit, template, currentVersion, targetCommit] = process.argv.slice(2);
const SEMVER = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-((?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*)(?:\.(?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*))*))?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$/;

function parseSemVer(raw) {
  const match = SEMVER.exec(raw);
  if (!match) return null;
  return {
    raw,
    major: BigInt(match[1]),
    minor: BigInt(match[2]),
    patch: BigInt(match[3]),
    pre: match[4] === undefined ? null : match[4].split("."),
  };
}

function compareSemVer(a, b) {
  if (a.major !== b.major) return a.major > b.major ? 1 : -1;
  if (a.minor !== b.minor) return a.minor > b.minor ? 1 : -1;
  if (a.patch !== b.patch) return a.patch > b.patch ? 1 : -1;
  if (a.pre === null || b.pre === null) {
    if (a.pre === b.pre) return 0;
    return a.pre === null ? 1 : -1;
  }
  const len = Math.max(a.pre.length, b.pre.length);
  for (let i = 0; i < len; i += 1) {
    if (i === a.pre.length) return -1;
    if (i === b.pre.length) return 1;
    if (a.pre[i] === b.pre[i]) continue;
    const an = /^\d+$/.test(a.pre[i]);
    const bn = /^\d+$/.test(b.pre[i]);
    if (an && bn) return BigInt(a.pre[i]) > BigInt(b.pre[i]) ? 1 : -1;
    if (an !== bn) return an ? -1 : 1;
    return a.pre[i] > b.pre[i] ? 1 : -1;
  }
  return 0;
}

const current = parseSemVer(currentVersion);
if (!current) {
  console.error(`::error::Release version '${currentVersion}' is not valid SemVer.`);
  process.exit(1);
}

const expanded = template.replaceAll("{id}", unit);
const marker = "{version}";
const markerIndex = expanded.indexOf(marker);
if (markerIndex === -1 || expanded.indexOf(marker, markerIndex + marker.length) !== -1) {
  console.error(`::error::Primary tag template '${template}' for ${unit} does not hold one {version} marker.`);
  process.exit(1);
}
const prefix = expanded.slice(0, markerIndex);
const suffix = expanded.slice(markerIndex + marker.length);

// Map each tag name to its peeled commit SHA (preferring refs/tags/<tag>^{}).
const direct = new Map();
const peeled = new Map();
for (const line of readFileSync(tagsFile, "utf8").split(/\r?\n/)) {
  if (!line) continue;
  const [oid, ref = ""] = line.split("\t");
  if (!oid || !ref.startsWith("refs/tags/")) continue;
  if (ref.endsWith("^{}")) {
    peeled.set(ref.slice("refs/tags/".length, -3), oid);
  } else {
    direct.set(ref.slice("refs/tags/".length), oid);
  }
}

let newest = null;
for (const [tag, oid] of direct.entries()) {
  const commit = peeled.get(tag) ?? oid;
  if (commit !== targetCommit) continue;
  if (!tag.startsWith(prefix) || !tag.endsWith(suffix)) continue;
  const versionText = tag.slice(prefix.length, tag.length - suffix.length);
  const parsed = parseSemVer(versionText);
  if (!parsed || parsed.pre !== null) continue;
  if (parsed.major !== current.major) continue;
  if (compareSemVer(parsed, current) <= 0) continue;
  if (!newest || compareSemVer(parsed, newest.semver) > 0) {
    newest = { tag, semver: parsed };
  }
}
if (newest) console.log(newest.tag);
NODE
    ;;

  candidates)
    unit="${1:?release unit is required}"
    version="${2:?release version is required}"
    tags_file="$(mktemp)"
    trap 'rm -f "$tags_file"' EXIT
    template=""
    read_remote_tags "$unit" "$tags_file" template
    node --input-type=module - "$tags_file" "$unit" "$template" "$version" <<'NODE'
import { readFileSync } from "node:fs";

const [tagsFile, unit, template, currentVersion] = process.argv.slice(2);
const SEMVER = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-((?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*)(?:\.(?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*))*))?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$/;

function parseSemVer(raw) {
  const match = SEMVER.exec(raw);
  if (!match) return null;
  return {
    raw,
    major: BigInt(match[1]),
    minor: BigInt(match[2]),
    patch: BigInt(match[3]),
    pre: match[4] === undefined ? null : match[4].split("."),
  };
}

function compareSemVer(a, b) {
  if (a.major !== b.major) return a.major > b.major ? 1 : -1;
  if (a.minor !== b.minor) return a.minor > b.minor ? 1 : -1;
  if (a.patch !== b.patch) return a.patch > b.patch ? 1 : -1;
  if (a.pre === null || b.pre === null) {
    if (a.pre === b.pre) return 0;
    return a.pre === null ? 1 : -1;
  }
  const len = Math.max(a.pre.length, b.pre.length);
  for (let i = 0; i < len; i += 1) {
    if (i === a.pre.length) return -1;
    if (i === b.pre.length) return 1;
    if (a.pre[i] === b.pre[i]) continue;
    const an = /^\d+$/.test(a.pre[i]);
    const bn = /^\d+$/.test(b.pre[i]);
    if (an && bn) return BigInt(a.pre[i]) > BigInt(b.pre[i]) ? 1 : -1;
    if (an !== bn) return an ? -1 : 1;
    return a.pre[i] > b.pre[i] ? 1 : -1;
  }
  return 0;
}

const current = parseSemVer(currentVersion);
if (!current) {
  console.error(`::error::Release version '${currentVersion}' is not valid SemVer.`);
  process.exit(1);
}

const expanded = template.replaceAll("{id}", unit);
const marker = "{version}";
const markerIndex = expanded.indexOf(marker);
if (markerIndex === -1 || expanded.indexOf(marker, markerIndex + marker.length) !== -1) {
  console.error(`::error::Primary tag template '${template}' for ${unit} does not hold one {version} marker.`);
  process.exit(1);
}
const prefix = expanded.slice(0, markerIndex);
const suffix = expanded.slice(markerIndex + marker.length);

const seen = new Map();
for (const line of readFileSync(tagsFile, "utf8").split(/\r?\n/)) {
  if (!line) continue;
  const ref = line.split("\t")[1] ?? "";
  if (!ref.startsWith("refs/tags/") || ref.endsWith("^{}")) continue;
  const tag = ref.slice("refs/tags/".length);
  if (!tag.startsWith(prefix) || !tag.endsWith(suffix)) continue;
  const versionText = tag.slice(prefix.length, tag.length - suffix.length);
  const parsed = parseSemVer(versionText);
  if (!parsed || parsed.pre !== null) continue;
  if (compareSemVer(parsed, current) <= 0) continue;
  const bare = `${parsed.major}.${parsed.minor}.${parsed.patch}`;
  if (!seen.has(bare)) seen.set(bare, parsed);
}

const sorted = [...seen.entries()].sort(([, a], [, b]) => compareSemVer(b, a));
for (const [bare] of sorted) console.log(bare);
NODE
    ;;

  formula-newer)
    existing_path="${1:?existing formula path is required}"
    staged_path="${2:?staged formula path is required}"
    staged_version="${3:-}"
    if [[ ! -f "$existing_path" || ! -f "$staged_path" ]]; then
      exit 0
    fi
    node --input-type=module - "$existing_path" "$staged_path" "$staged_version" <<'NODE'
import { readFileSync } from "node:fs";

const [existingPath, stagedPath, stagedVersionArg] = process.argv.slice(2);
const SEMVER_BODY =
  "(0|[1-9]\\d*)\\.(0|[1-9]\\d*)\\.(0|[1-9]\\d*)(?:-((?:0|[1-9]\\d*|\\d*[A-Za-z-][0-9A-Za-z-]*)(?:\\.(?:0|[1-9]\\d*|\\d*[A-Za-z-][0-9A-Za-z-]*))*))?(?:\\+[0-9A-Za-z-]+(?:\\.[0-9A-Za-z-]+)*)?";
const SEMVER = new RegExp(`^${SEMVER_BODY}$`);
const TAG_SEMVER = new RegExp(`(?:^|[/@_-]v?|v)(${SEMVER_BODY})$`);
const NPM_TARBALL_SEMVER = new RegExp(
  `/-/[^/]+-(${SEMVER_BODY})\\.(?:tgz|tar\\.gz)$`,
);
const ARCHIVE_SEMVER = new RegExp(
  `(?:^|[-_/@]|v)(${SEMVER_BODY})(?:\\.(?:tar\\.(?:gz|xz|bz2|zst)|tgz|zip))?$`,
);

function parseSemVer(raw) {
  const match = SEMVER.exec(raw);
  if (!match) return null;
  return {
    raw,
    major: BigInt(match[1]),
    minor: BigInt(match[2]),
    patch: BigInt(match[3]),
    pre: match[4] === undefined ? null : match[4].split("."),
  };
}

function compareSemVer(a, b) {
  if (a.major !== b.major) return a.major > b.major ? 1 : -1;
  if (a.minor !== b.minor) return a.minor > b.minor ? 1 : -1;
  if (a.patch !== b.patch) return a.patch > b.patch ? 1 : -1;
  if (a.pre === null || b.pre === null) {
    if (a.pre === b.pre) return 0;
    return a.pre === null ? 1 : -1;
  }
  const len = Math.max(a.pre.length, b.pre.length);
  for (let i = 0; i < len; i += 1) {
    if (i === a.pre.length) return -1;
    if (i === b.pre.length) return 1;
    if (a.pre[i] === b.pre[i]) continue;
    const an = /^\d+$/.test(a.pre[i]);
    const bn = /^\d+$/.test(b.pre[i]);
    if (an && bn) return BigInt(a.pre[i]) > BigInt(b.pre[i]) ? 1 : -1;
    if (an !== bn) return an ? -1 : 1;
    return a.pre[i] > b.pre[i] ? 1 : -1;
  }
  return 0;
}

function versionFromUrl(rawUrl) {
  const clean = rawUrl.split(/[?#]/, 1)[0];
  let pathname = clean;
  try {
    pathname = decodeURIComponent(new URL(clean).pathname);
  } catch {
    // Non-standard URL string; fall back to raw path scanning.
  }

  // 1. GitHub Releases download tag: /releases/download/<tag>/<asset>
  // Tags may contain slashes (for example cli/v0.6.7 or v0.6.7/cli); the asset is always the final path segment.
  const ghRelease = pathname.match(/\/releases\/download\/(.+)\/[^/]+$/);
  if (ghRelease) {
    const tag = ghRelease[1];
    const tagMatch = TAG_SEMVER.exec(tag);
    if (tagMatch) return parseSemVer(tagMatch[1]);
    const partVersions = tag
      .split("/")
      .map((part) => TAG_SEMVER.exec(part)?.[1])
      .filter(Boolean)
      .map((raw) => parseSemVer(raw))
      .filter(Boolean);
    if (partVersions.length === 1) return partVersions[0];
  }

  // 2. npm registry tarball: /-/pkg-<version>.tgz
  const npmMatch = NPM_TARBALL_SEMVER.exec(pathname);
  if (npmMatch) return parseSemVer(npmMatch[1]);

  // 3. Generic archive filename or path segment carrying a SemVer token.
  const segments = pathname.split("/").filter(Boolean);
  for (let i = segments.length - 1; i >= 0; i -= 1) {
    const segMatch = ARCHIVE_SEMVER.exec(segments[i]);
    if (segMatch) return parseSemVer(segMatch[1]);
  }
  return null;
}

function formulaVersion(text) {
  let ignoreDepth = 0;
  const versionLines = [];
  const explicitVersions = [];
  const urls = [];

  for (const rawLine of text.split(/\r?\n/)) {
    const trimmed = rawLine.trim();
    if (!trimmed || trimmed.startsWith("#")) continue;

    if (ignoreDepth > 0) {
      if (
        /\bdo(?:\s*\|[^|]*\|)?\s*(?:#.*)?$/.test(trimmed) ||
        /^(?:if|unless|case|begin|def|class|module)\b/.test(trimmed)
      ) {
        ignoreDepth += 1;
      }
      if (/^end\b/.test(trimmed)) {
        ignoreDepth -= 1;
      }
      continue;
    }

    if (/^(?:resource|head|bottle|livecheck|test)\b.*\bdo(?:\s*\|[^|]*\|)?\s*(?:#.*)?$/.test(trimmed)) {
      ignoreDepth = 1;
      continue;
    }

    if (/^version\b/.test(trimmed)) {
      versionLines.push(trimmed);
      const match = /^version\s+["']([^"'\r\n]+)["']\s*(?:#.*)?$/.exec(trimmed);
      if (match) explicitVersions.push(match[1]);
      continue;
    }

    const urlMatch = /^url\s+["']([^"'\r\n]+)["'](?:\s*,.*)?(?:\s*#.*)?$/.exec(trimmed);
    if (urlMatch) urls.push(urlMatch[1]);
  }

  if (versionLines.length > 0) {
    if (versionLines.length !== 1 || explicitVersions.length !== 1) return null;
    return parseSemVer(explicitVersions[0]);
  }

  if (urls.length === 0) return null;
  let derived = null;
  for (const url of urls) {
    const parsed = versionFromUrl(url);
    if (!parsed) return null;
    if (!derived) {
      derived = parsed;
    } else if (compareSemVer(derived, parsed) !== 0) {
      return null;
    }
  }
  return derived;
}

const existing = formulaVersion(readFileSync(existingPath, "utf8"));
const staged =
  formulaVersion(readFileSync(stagedPath, "utf8")) ??
  (stagedVersionArg ? parseSemVer(stagedVersionArg) : null);
if (existing && staged && compareSemVer(existing, staged) > 0) {
  console.log(existing.raw);
}
NODE
    ;;

  *)
    echo "::error::Unknown newer-release.sh mode '$mode'." >&2
    exit 1
    ;;
esac
