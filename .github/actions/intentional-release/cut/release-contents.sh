#!/usr/bin/env bash
# Check the release pull request's merge preview. Full checkout of its refs
# includes the candidate marker and the current tip of the default branch.
set -euo pipefail

# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/../branch-refs.sh"

default_branch="${1:?default branch is required}"
pending="$(intentional status --json | jq -r '.intents | join(", ")')"
candidate_ref="$(candidate_branch_ref)"
marker_name="${candidate_ref#refs/heads/}"
if ! marker="$(git rev-parse --quiet --verify "refs/remotes/origin/$marker_name^{commit}")"; then
  marker_problem="Branch $marker_name is missing."
elif git diff --quiet "$marker" HEAD -- .github/workflows/; then
  marker_problem=""
else
  status=$?
  if [[ "$status" != 1 ]]; then exit "$status"; fi
  marker_problem="The merge preview's .github/workflows/ tree differs from $marker_name at $marker."
fi

if [[ -z "$pending" && -z "$marker_problem" ]]; then
  echo "Merging releases every pending intent and keeps the candidate's workflow files."
  exit 0
fi

base_worktree="$(mktemp -d "${RUNNER_TEMP:-/tmp}/release-contents.XXXXXXXX")"
git worktree add --quiet --detach "$base_worktree" "refs/remotes/origin/$default_branch"
trap 'git worktree remove --force "$base_worktree"' EXIT
base_pending="$(intentional --directory "$base_worktree" status --json | jq -r '.intents | join(", ")')"
release_notice error "Pending intents in the merge preview: ${pending:-none}. Pending intents on $default_branch: ${base_pending:-none}. $marker_problem"
if [[ -n "$base_pending" ]]; then
  echo "Re-run version.yml for CI on the current default-branch tip. It rebuilds intentional-release/next and moves the marker. If it only repairs the marker, re-run Release contents too."
elif [[ -n "$marker_problem" ]]; then
  echo "Point $marker_name at the release pull request's head and re-run Release contents."
fi
if [[ -n "$pending" && -z "$base_pending" ]]; then
  echo "Update the release pull request to include the pending intents listed for the merge preview."
fi
exit 1
