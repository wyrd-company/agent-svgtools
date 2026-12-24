#!/usr/bin/env bash
# The start job of version.yml on the standalone chain. Dispatches release.yml
# at the release's dispatch tag with the inputs release and plan, writes a
# link to the run it started to the job summary, and then deletes the cut
# record of this run of version.yml. Runs in a checkout of the repository with
# Git signed in to push, and gh signed in with actions: write.
#
# Reads these environment variables:
#   RELEASE     the release's dispatch tag
#   PLAN        the release plan, as JSON on one line
#   CUT_RECORD  the record commit the cut pushed, empty when it pushed none
#
# It never asks whether an earlier dispatch started a run: a second run of a
# release finds it claimed and does nothing, so sending the dispatch again is
# always safe.

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "$here/../branch-refs.sh"
# shellcheck source=/dev/null
source "$here/../standalone-refs.sh"

release="${RELEASE:?the dispatch tag of the release is required}"
plan="${PLAN:?the release plan is required}"
record="${CUT_RECORD:-}"
record_ref="$(cut_record_ref "${GITHUB_RUN_ID:?the run ID is required}")"
server="${GITHUB_SERVER_URL:-https://github.com}/$GITHUB_REPOSITORY"
removal="git push origin :$record_ref"

# The dispatch is retried by re-running this job, so a run this job cannot
# confirm fails it, and the summary names the cut record left behind.
not_started() {
  local message="$1 Re-run failed jobs to send the dispatch again; a second run of the release finds it claimed and does nothing."
  if [[ -n "$record" ]]; then
    message+=" This run's cut record, $record_ref, stays until then. Once the release's run has started, remove it with: $removal"
  fi
  release_notice error "$message"
  exit 1
}

body="$(jq --null-input --compact-output --arg release "$release" --arg plan "$plan" '{
  ref: ("refs/tags/" + $release),
  inputs: {release: $release, plan: $plan},
  return_run_details: true
}')"
if ! reply="$(gh api --method POST --header "X-GitHub-Api-Version: 2026-03-10" \
  "repos/$GITHUB_REPOSITORY/actions/workflows/release.yml/dispatches" --input - <<<"$body")"; then
  not_started "Could not start release.yml for $release."
fi

# Only a run ID in the reply confirms that the release's run exists.
if ! run="$(jq --raw-output '
    if type == "object" and (.workflow_run_id | type) == "number" and .workflow_run_id > 0
    then .workflow_run_id else empty end' <<<"$reply" 2>/dev/null)" || [[ ! "$run" =~ ^[0-9]+$ ]]; then
  not_started "The dispatch of release.yml for $release returned no run ID, so this job cannot confirm that the release's run started."
fi
release_notice notice "Started the release $release: $server/actions/runs/$run"

# The release's run exists, so the record is not needed. A deletion that
# fails does not fail the job, because sending the dispatch again would only
# start a run that claims nothing.
delete_custom_ref "$record_ref" "$record" "The release's run has started, so this run no longer needs it"
