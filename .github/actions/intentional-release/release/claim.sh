#!/usr/bin/env bash
# The claim job of the release's run on the standalone chain. It settles
# whether this run carries the release, because a dispatch whose reply was
# lost can be sent again, so two runs can start for one release. In order:
#
# 1. It reads the in-flight mark. When the mark does not point at the
#    release's commit, the release ended or was abandoned, and the run claims
#    nothing.
# 2. It creates the claim, refs/intentional-release/claim/<release commit>,
#    at a parentless commit with an empty tree whose message records this
#    run's ID, with a push whose lease requires that no ref of that name
#    exists. When the ref is already there, the run holds the claim only when
#    the ref records this run, which an earlier attempt of this job pushed;
#    another run's ID means that run holds the release.
# 3. It reads the mark again. When the mark no longer points at the release's
#    commit, the release ended or was abandoned while the run claimed it, and
#    the run deletes its own claim and claims nothing.
#
# Runs in a checkout of the release's version tag, with GH_TOKEN holding a
# token with contents write.
#
# Usage: claim.sh <release> <plan> [claim|promote]
# Writes claimed=true or claimed=false to $GITHUB_OUTPUT. A claim also
# outputs each release unit's tag for the hook calls.
set -euo pipefail

# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/refs.sh"

release="${1:?the version tag of the release is required}"
plan="${2:?the plan of the release is required}"
mode="${3:-claim}"
commit="${GITHUB_SHA:?the release commit is required}"
run_id="${GITHUB_RUN_ID:?the run ID is required}"
runs="${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:?the repository is required}/actions/runs"
mark="$(in_flight_mark_ref)"
case "$mode" in
  claim)
    claim="$(claim_ref "$commit")"
    workflow_name="release.yml"
    label="release"
    record_subject="Claim release $release at $commit for workflow run $run_id"
    ;;
  promote)
    claim="$(promote_ref "$commit")"
    workflow_name="promote.yml"
    label="promotion of release"
    record_subject="Claim promotion of release $release at $commit for workflow run $run_id"
    ;;
  *)
    echo "::error::Unknown claim mode $mode: use claim or promote."
    exit 2
    ;;
esac

claimed() {
  printf 'claimed=%s\n' "$1" >>"${GITHUB_OUTPUT:-/dev/null}"
}

claim_nothing() {
  summary "$1"
  claimed false
  exit 0
}

if [[ "${GITHUB_REF:-}" != "refs/tags/$release" ]]; then
  echo "::error::This run is at ${GITHUB_REF:-no ref}, not at the release's version tag $release. Run $workflow_name at that tag."
  exit 1
fi
if [[ "$mode" == promote && -n "${COMMIT:-}" && "$COMMIT" != "$commit" ]]; then
  echo "::error::The promotion commit input $COMMIT does not match the checked-out tag commit $commit for $release."
  exit 1
fi
if ! jq --exit-status --arg release "$release" '.units[0].tag == $release' <<<"$plan" >/dev/null 2>&1; then
  echo "::error::The plan does not name $release as the tag of its first release unit. Start the release from version.yml, which passes the release's plan."
  exit 1
fi

at="$(remote_oid git_remote "$mark")"
if [[ "$at" != "$commit" ]]; then
  where="does not exist"
  if [[ -n "$at" ]]; then
    where="points at $at"
  fi
  claim_nothing "The release $release at $commit is not in flight: ${mark#refs/heads/} $where. It ended or was abandoned, so this run claims nothing."
fi

empty_tree="$(git mktree </dev/null)"
record="$(git -c user.name='github-actions[bot]' \
  -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
  commit-tree "$empty_tree" -m "$record_subject")"
if output="$(git_remote push --force-with-lease="$claim:" origin "$record:$claim" 2>&1)"; then
  printf '%s\n' "$output"
else
  printf '%s\n' "$output" >&2
  held="$(remote_oid git_remote "$claim")"
  if [[ -z "$held" ]]; then
    echo "::error::Could not create the claim $claim. See the Git error above."
    exit 1
  fi
  git_remote fetch --quiet --no-tags origin "$claim"
  holder="$(recorded_run_id FETCH_HEAD)"
  if [[ -z "$holder" ]]; then
    echo "::error::$claim exists and records no workflow run. The refs under refs/intentional-release/ are the release chain's; delete it with git push origin :$claim once no run of the release is in progress, then re-run the failed jobs."
    exit 1
  fi
  if [[ "$holder" != "$run_id" ]]; then
    claim_nothing "Run $runs/$holder holds the $label $release, so this run claims nothing."
  fi
  echo "An earlier attempt of this run created $claim, so this run holds the $label."
  record="$held"
fi

at="$(remote_oid git_remote "$mark")"
if [[ "$at" != "$commit" ]]; then
  if ! output="$(git_remote push --force-with-lease="$claim:$record" origin ":$claim" 2>&1)"; then
    printf '%s\n' "$output" >&2
    release_notice warning "Could not delete this run's claim $claim, which holds nothing now that the release is not in flight. Delete it with git push origin :$claim."
  fi
  claim_nothing "The release $release at $commit ended or was abandoned while this run claimed it, so this run claims nothing."
fi

tags="$(jq --compact-output '.units | map({key: .id, value: .tag}) | from_entries' <<<"$plan")"
printf 'tags=%s\n' "$tags" >>"${GITHUB_OUTPUT:-/dev/null}"
claimed true
summary "This run claimed the $label $release at $commit."
