#!/usr/bin/env bash
# Ends or abandons a release on the standalone chain, in order:
#
# 1. It deletes the in-flight mark with a lease on the release's commit. A
#    mark already gone has nothing to delete, and a mark at another commit
#    belongs to another release, so it is left, with a warning.
# 2. It deletes the release's claim with a lease, when there is one.
# 3. It dispatches version.yml on the default branch, so the intents that
#    merged while the release was in flight are cut into the next release.
#
# A deletion GitHub refuses, or a dispatch that fails, fails the job, and
# re-running the run's failed jobs repeats it: each step finds an earlier
# attempt's work done and goes on.
#
# End runs at the dispatch tag. Abandon runs on the default branch and
# resolves the version tag given by the maintainer to its commit. Both hold
# a token with contents write and actions write in GH_TOKEN.
#
# Usage: end.sh <release> <default branch> [abandon]
set -euo pipefail

# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/refs.sh"

release="${1:?the version tag of the release is required}"
default_branch="${2:?the default branch is required}"
mode="${3:-end}"
if [[ "$mode" == abandon ]]; then
  if [[ "${GITHUB_REF:-}" != "refs/heads/$default_branch" ]]; then
    release_notice error "Run abandon.yml on the default branch $default_branch."
    exit 1
  fi
  tag="refs/tags/$release"
  if ! git check-ref-format "$tag" ||
    ! git_remote fetch --quiet --no-tags origin "$tag" ||
    ! commit="$(git rev-parse --quiet --verify 'FETCH_HEAD^{commit}')"; then
    release_notice error "Could not read the commit of the version tag $release from the repository."
    exit 1
  fi
else
  commit="${GITHUB_SHA:?the release commit is required}"
fi
repository="${GITHUB_REPOSITORY:?the repository is required}"
mark="$(in_flight_mark_ref)"
claim="$(claim_ref "$commit")"
promote="$(promote_ref "$commit")"

at="$(remote_oid git_remote "$mark")"
outcome="The release $release ended."
if [[ "$mode" == abandon ]]; then
  case "$at" in
    "$commit") outcome="The release $release was abandoned." ;;
    "") outcome="Nothing was abandoned. There was no in-flight mark for $release." ;;
    *) outcome="Nothing was abandoned. The in-flight mark points at $at and $release points at $commit." ;;
  esac
fi
if [[ -z "$at" ]]; then
  echo "${mark#refs/heads/} is already deleted."
elif [[ "$at" != "$commit" ]]; then
  release_notice warning "${mark#refs/heads/} points at $at, not at this release's commit $commit, so it marks another release, and this run leaves it."
elif output="$(git_remote push --force-with-lease="$mark:$commit" origin ":$mark" 2>&1)"; then
  printf '%s\n' "$output"
  echo "Deleted ${mark#refs/heads/}: the release $release is no longer in flight."
else
  printf '%s\n' "$output" >&2
  release_notice error "Could not delete ${mark#refs/heads/}, which marks the release $release in flight. If a GitHub rule refused it, allow GitHub Actions to delete intentional-release/in-flight in the branch rules and rulesets. Then re-run the failed jobs of this run."
  exit 1
fi

delete_ref() {
  local ref="$1" label="$2" seen output
  seen="$(remote_oid git_remote "$ref")"
  if [[ -n "$seen" ]]; then
    if output="$(git_remote push --force-with-lease="$ref:$seen" origin ":$ref" 2>&1)"; then
      printf '%s\n' "$output"
      echo "Deleted the release's $label, $ref."
    else
      printf '%s\n' "$output" >&2
      release_notice error "Could not delete the release's $label, $ref. It is a custom ref, which GitHub's branch list does not show. Re-run the failed jobs of this run, or delete it with git push origin :$ref."
      exit 1
    fi
  fi
}

delete_ref "$claim" "claim"
delete_ref "$promote" "promotion claim"

if ! dispatched="$(gh api --method POST "repos/$repository/actions/workflows/version.yml/dispatches" \
  -f ref="$default_branch" -F return_run_details=true)"; then
  release_notice error "Could not start version.yml on $default_branch to cut the next release. Re-run the failed jobs of this run."
  exit 1
fi
printf 'commit=%s\n' "$commit" >>"${GITHUB_OUTPUT:-/dev/null}"
run_url="$(jq --raw-output '.html_url // empty' <<<"${dispatched:-null}" 2>/dev/null || true)"
summary "$outcome Started version.yml on $default_branch to cut the intents that merged meanwhile${run_url:+: $run_url}."

# When infra_gate and infra_workflow are configured, wake any infrastructure
# changes that deferred while the earlier release was in flight.
if [[ -n "${INFRA_WORKFLOW:-}" && -n "${INFRA_PATH:-}" && -n "${INFRA_ENVIRONMENTS:-}" ]]; then
  if git_remote fetch --quiet --no-tags --depth=1 origin "refs/heads/$default_branch"; then
    default_tree="$(git rev-parse --quiet --verify "FETCH_HEAD:${INFRA_PATH}" 2>/dev/null || true)"
    if [[ -n "$default_tree" && "$(git cat-file -t "$default_tree" 2>/dev/null || true)" == "tree" ]]; then
      needs_wakeup=false
      read -r -a infra_envs <<<"$INFRA_ENVIRONMENTS"
      for env_name in "${infra_envs[@]}"; do
        infra_ref="$(infra_applied_ref "$env_name")"
        applied_oid="$(remote_oid git_remote "$infra_ref")"
        if [[ -z "$applied_oid" ]]; then
          needs_wakeup=true
          break
        fi
        if git_remote fetch --quiet --no-tags origin "$infra_ref" 2>/dev/null; then
          applied_tree="$(git show --no-patch --format=%B FETCH_HEAD | awk 'index($0, "tree: ") == 1 { print substr($0, 7); exit }')"
          if [[ "$applied_tree" != "$default_tree" ]]; then
            needs_wakeup=true
            break
          fi
        else
          needs_wakeup=true
          break
        fi
      done
      if [[ "$needs_wakeup" == true ]]; then
        if infra_dispatch="$(gh api --method POST "repos/$repository/actions/workflows/$INFRA_WORKFLOW/dispatches" \
          -f ref="$default_branch" -f 'inputs[environment]=all' -f 'inputs[action]=apply' 2>&1)"; then
          summary "Dispatched $INFRA_WORKFLOW on $default_branch because $INFRA_PATH differs from at least one environment's applied infrastructure ref."
        else
          release_notice warning "Could not dispatch $INFRA_WORKFLOW on $default_branch to wake pending infrastructure changes ($infra_dispatch)."
        fi
      fi
    fi
  else
    release_notice warning "Could not fetch $default_branch to check whether $INFRA_PATH has pending infrastructure changes."
  fi
fi
