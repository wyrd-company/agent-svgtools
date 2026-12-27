#!/usr/bin/env bash
# One cut of version.yml on the standalone chain. Applies the pending intents
# and lands the version commit by the repository's route, and tags a landed
# release once no intent is pending, with `intentional tag --plan`. The tags
# land in one atomic push with the in-flight mark, intentional-release/in-flight,
# and the run's cut record, refs/intentional-release/cut/<run ID>, so one
# release is in flight at a time. Runs in a checkout of the commit CI tested,
# or, in a run a dispatch started, of the default branch's tip when the job
# started, with its full history and tags, Intentional on PATH and Git signed
# in to push to origin.
#
# Usage: cut.sh <direct|pull-request> <default branch> <work directory>
#
# When AFTER_APPLY is set, cut.sh runs it with bash after intentional apply,
# to bring files that follow the versions, such as a lockfile, up to date,
# and commits what it changes with the version commit. When the run was
# started by a dispatch, rather than CI's success, CI_WORKFLOW names the CI
# workflow whose newest run for a push of the checked-out commit must have
# succeeded, which cut.sh reads with gh.
#
# Writes these step outputs to $GITHUB_OUTPUT:
#   release      the release's dispatch tag, once its tags are on origin
#   plan         the release plan release.yml takes, as JSON on one line
#   cut-record   the record commit to delete once the release's run exists
#   pull-request true when intentional-release/next holds a release to merge
#   title        the release pull request's title
#   pull-request-body  a file holding the release pull request's description
#   base         the default branch commit intentional-release/next is built on
#   hooks-refused  true when hooks.sh refused a release hook of intentional-release/next
#
# Before it tags a commit, cut.sh checks the release hooks of that commit
# with hooks.sh, and on the release pull request route it checks
# intentional-release/next's version commit each time it rebuilds the branch.

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "$here/../branch-refs.sh"
# shellcheck source=/dev/null
source "$here/../standalone-refs.sh"

route="${1:?route is required: direct or pull-request}"
default_branch="${2:?the default branch is required}"
work="${3:?a work directory is required}"
release_branch="intentional-release/next"
release_ref="refs/heads/$release_branch"
candidate_ref="$(candidate_branch_ref)"
mark_ref="$(in_flight_mark_ref)"
mark_name="${mark_ref#refs/heads/}"
plan_data=".github/intentional/plan.json"
model=".intentional/release-model.json"
plan_file="$work/intentional-plan.json"
attempt="${GITHUB_RUN_ATTEMPT:-1}"
run_id="${GITHUB_RUN_ID:-}"
record_ref="$(cut_record_ref "$run_id")"
server="${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-}"
# GitHub accepts at most this many characters in a dispatch's inputs.
max_inputs=65535

case "$route" in
  direct | pull-request) ;;
  *)
    echo "Unknown route $route: use direct or pull-request." >&2
    exit 2
    ;;
esac
mkdir -p "$work"

output() {
  local delimiter="ghadelimiter_$RANDOM$RANDOM$RANDOM"
  printf '%s<<%s\n%s\n%s\n' "$1" "$delimiter" "$2" "$delimiter" >>"${GITHUB_OUTPUT:-/dev/null}"
}

for file in "$plan_data" "$model"; do
  if [[ ! -f "$file" ]]; then
    echo "$file is missing. Apply the release chain template and commit what it writes." >&2
    exit 1
  fi
done

# The release units a plan of Intentional's carries, in the order of their
# ids, each with its version and primary tag. The first unit's tag is the
# release's dispatch tag.
units_of() {
  jq --compact-output '
    . as $plan
    | [$plan.release_units | sort_by(.id)[]
      | . as $unit
      | {
          id: .id,
          version: .new_version,
          tag: ([$plan.tags[] | select(.release_unit == $unit.id and .role == "primary") | .name] | first)
        }]
    | if any(.[]; .tag == null) then error("a release unit has no primary tag") else . end' "$1"
}

# The release plan release.yml takes: the plan data in the file given, with
# the release's units, and only the publish targets and release hooks whose
# release unit the release carries, with their steps. A target or a hook
# follows only targets the plan keeps.
release_plan() {
  jq -L "$here/.." --compact-output --argjson units "$2" '
    include "release-targets";
    release_targets($units) as $kept
    | ($units | map(.id)) as $carried
    | if .deploy and (.deploy.release_unit as $unit | $carried | index($unit) == null) then
        del(.deploy) | .environments = [] | .workflows |= with_entries(select((.key | startswith("deployed:") | not) and .key != "smoked:github-pages"))
      else . end
    | ([.targets | keys[] | select(. as $name | $kept | has($name) | not)]) as $dropped
    | ((.hooks // {}) | with_entries(select(.value.release_unit as $unit | $carried | index($unit)))) as $hooks
    | ([(.hooks // {}) | keys[] | select(. as $name | $hooks | has($name) | not)]) as $dropped_hooks
    | (if .hooks == null then . else . + {hooks: ($hooks | map_values(.follows |= map(select(. as $followed | $kept | has($followed)))))} end)
    | . + {
        units: $units,
        targets: ($kept | map_values(.follows |= map(select(. as $followed | $kept | has($followed))))),
        workflows: (.workflows | with_entries(select(
          .key as $step
          | [($dropped[] | "smoked:\(.)", "published:\(.)"), ($dropped_hooks[] | "ran:\(.)")]
          | index($step)
          | not)))
      }' "$1"
}

# The length of the inputs of release.yml's dispatch, as the JSON GitHub
# receives, which start.sh sends.
inputs_length() {
  jq --null-input --arg release "$1" --arg plan "$2" '{release: $release, plan: $plan} | tojson | length'
}

report_release() {
  output plan "$2"
  if [[ -n "$3" ]]; then
    output cut-record "$3"
  fi
  output release "$1"
}

cleanup_candidate() {
  delete_release_branch git "$candidate_ref" "$1" \
    "A person can delete it once no release pull request is open and the latest release on the default branch is tagged."
}

# Tags the release a plan names at the commit checked out in the directory
# given, pushes its tags with the in-flight mark, the run's cut record and the
# branch updates given, all or none, and writes the step outputs that start
# it. The plan data comes from that commit too, as release.yml reads it at
# the tag.
tag_and_push() {
  local plan="$1" directory="$2" phase="$3"
  shift 3
  local units release_plan_json release length tagged empty_tree branches record=""
  local tags=() push_options=(--atomic) push_refs=("$@")
  # Everything the run needs is worked out before anything is pushed.
  units="$(units_of "$plan")"
  release="$(jq --raw-output '.[0].tag' <<<"$units")"
  release_plan_json="$(release_plan "$directory/$plan_data" "$units")"
  length="$(inputs_length "$release" "$release_plan_json")"
  if ((length > max_inputs)); then
    release_notice error "The inputs of release.yml's dispatch for $release would be $length characters, and GitHub accepts at most $max_inputs. This cut tags nothing and leaves the release's intents pending; shorten the plan data in $plan_data, such as its release hooks, and the next cut applies them again."
    return 1
  fi
  if [[ -n "${APPROVAL_ENVIRONMENT:-}" ]]; then
    bash "$here/../release/check-environment.sh" "$APPROVAL_ENVIRONMENT"
  fi
  intentional --directory "$directory" tag --plan "$plan"
  while IFS= read -r tag; do
    tags+=("refs/tags/$tag")
  done < <(jq --raw-output '.tags[].name' "$plan")
  tagged="$(git -C "$directory" rev-parse HEAD)"
  # The mark must not exist, so no two cuts start a release at once.
  push_options+=(--force-with-lease="$mark_ref:")
  push_refs+=("$tagged:$mark_ref")
  branches="$mark_name"
  if [[ -n "$run_id" ]]; then
    # Keep the record out of the release's history and leave its tree empty,
    # so it cannot serve as a branch tip with the release's workflows. It
    # records the tagged commit, the commit CI tested that this run checked
    # out, and the candidate marker as the cut found it.
    empty_tree="$(git mktree </dev/null)"
    record="$(git commit-tree "$empty_tree" \
      -m "Record release cut for workflow run $run_id" -m "$tagged $head $marker_was")"
    push_options+=(--force-with-lease="$record_ref:")
    push_refs+=("$record:$record_ref")
  fi
  push_cut "$phase" "$tagged" "$branches" "${push_options[@]}" origin "${push_refs[@]}" "${tags[@]}"
  cleanup_candidate "$marker_was"
  report_release "$release" "$release_plan_json" "$record"
}

push_cut() {
  local phase="$1" commit="$2" branches="$3" result changed
  shift 3
  if result="$(git push "$@" 2>&1)"; then
    printf '%s\n' "$result"
    return 0
  fi
  printf '%s\n' "$result" >&2
  if workflow_permission_refused "$result"; then
    if [[ "$phase" == landed ]]; then
      local cause="Could not tag landed commit $commit because no branch tip has its .github/workflows/ files."
      if [[ "$route" == pull-request ]]; then
        release_notice error "$cause ${candidate_ref#refs/heads/} was ${marker_was:-missing}. Land an intent, let version.yml rebuild $release_branch, then merge the rebuilt pull request. Or point ${candidate_ref#refs/heads/} at $commit and re-run version.yml for CI on the current default-branch tip."
      else
        release_notice error "$cause Restore a branch tip with that commit's workflow files and re-run version.yml for CI on the current default-branch tip."
      fi
    elif changed="$(git diff --name-only "$commit^1" "$commit" -- .github/workflows/)"; then
      if [[ -n "$changed" ]]; then
        release_notice error "The after-apply command (${AFTER_APPLY:-none}) changed these workflow files: $changed. The version commit must keep the default branch's workflow files. Fix the command or what it writes on the default branch. The next cut applies the pending intents again."
      elif [[ "$phase" == candidate ]]; then
        release_notice error "The default branch's .github/workflows/ files changed during the cut. The run for the newer commit rebuilds $release_branch and moves ${candidate_ref#refs/heads/}."
      fi
    fi
  else
    standalone_push_refusal "$result" "$branches"
  fi
  return 1
}

summary() {
  jq --raw-output '[.release_units | sort_by(.id)[] | "\(.id) \(.new_version)"] | join(", ")' "$1"
}

# The newest commit on the first-parent history of the commit given that
# applied a release: it deletes intents and changes a changelog. Its first
# parent is the commit the release was planned from. The release model comes
# from the commit given.
version_commit() {
  local intents commit model_json
  local changelogs=()
  model_json="$(git show "$1:$model")"
  intents="$(jq --raw-output '.paths.intents' <<<"$model_json")"
  while IFS= read -r changelog; do
    changelogs+=("$changelog")
  done < <(jq --raw-output '.release_units[].changelog // empty' <<<"$model_json")
  while IFS= read -r commit; do
    if ! git rev-parse --quiet --verify "$commit^1" >/dev/null; then
      continue
    fi
    if ((${#changelogs[@]})) && ! git diff --quiet "$commit^1" "$commit" -- "${changelogs[@]}"; then
      echo "$commit"
      return 0
    fi
  done < <(git log --first-parent --diff-filter=D --format=%H --max-count=50 "$1" -- "$intents")
  return 1
}

plan_from_parent() {
  rm -rf "$work/planned-from"
  git worktree add --quiet --detach "$work/planned-from" "$1^1"
  intentional --directory "$work/planned-from" plan >"$plan_file"
  git worktree remove --force "$work/planned-from"
}

# The intents pending in the checkout in the directory given.
pending_intents() {
  intentional --directory "$1" status --json | jq '.intents | length'
}

# With pending intents, only the direct route tags, and its version commit
# is a child of the run's checkout. With no intents, both routes tag the
# version commit found in that checkout's history. The checkout is the commit
# given, checked out in the directory given.
record_matches_checkout() {
  local commit="$1" checkout="$2" directory="$3" pending expected
  pending="$(pending_intents "$directory")" || return 1
  if ((pending > 0)); then
    [[ "$route" == direct ]] || return 1
    expected="$(git rev-parse --verify "$commit^1" 2>/dev/null)" || return 1
    [[ "$expected" == "$checkout" ]]
  else
    expected="$(version_commit "$checkout")" || return 1
    [[ "$commit" == "$expected" ]]
  fi
}

# A record that fails validation is left alone, and the run starts nothing.
decline_record() {
  release_notice warning "$1 This run starts no release. Once no run of version.yml needs it, remove its cut record with: git push origin :$record_ref"
  exit 0
}

# A rerun looks up the record of its own atomic push first. If the push never
# landed, the rerun cuts as a first run does. A run CI's success started
# checks the record against the commit it checked out from its event. A
# dispatched run checks out the default branch's tip when its job starts,
# which its own landed push has moved without starting CI, so it checks the
# record against the commit CI tested that the record names, before it reads
# the tip or CI.
recover_cut() {
  local tip="$1" record metadata commit checkout marker directory tag tags found units release release_plan_json mark
  if [[ -z "$run_id" ]]; then
    echo "No workflow run ID is available to recover a cut."
    return 0
  fi
  record="$(remote_oid git "$record_ref")"
  if [[ -z "$record" ]]; then
    echo "Run $run_id has no recorded cut on origin."
    return 0
  fi
  if ! git fetch --quiet origin "$record_ref" || [[ "$(git rev-parse FETCH_HEAD)" != "$record" ]]; then
    release_notice warning "Could not fetch the observed cut record $record_ref for run $run_id. Check whether it changed during recovery."
    exit 0
  fi
  metadata="$(git show --no-patch --format=%b "$record")"
  read -r commit checkout marker <<<"$metadata"
  if [[ -z "$commit" || -z "$checkout" ]]; then
    decline_record "The cut record $record_ref does not name the commit it tagged and the commit its run checked out."
  fi
  if [[ "${GITHUB_EVENT_NAME:-}" != workflow_dispatch ]]; then
    checkout="$head"
  fi
  if ! git rev-parse --quiet --verify "$checkout^{commit}" >/dev/null; then
    decline_record "The cut record $record_ref names $checkout as the commit CI tested, which this checkout does not have."
  fi
  directory="."
  if [[ "$checkout" != "$head" ]]; then
    directory="$work/recorded-checkout"
    rm -rf "$directory"
    git worktree add --quiet --detach "$directory" "$checkout"
  fi
  if ! record_matches_checkout "$commit" "$checkout" "$directory"; then
    decline_record "The recorded cut at $commit does not match the release this run would tag from $checkout."
  fi
  if ! git merge-base --is-ancestor "$commit" "$tip"; then
    decline_record "The recorded cut at $commit is no longer on $default_branch."
  fi
  mark="$(remote_oid git "$mark_ref")"
  if [[ "$mark" != "$commit" ]]; then
    decline_record "$mark_name points to ${mark:-nothing}, not the recorded cut at $commit, so its release is no longer in flight."
  fi
  plan_from_parent "$commit"
  tags="$(jq --raw-output '.tags[].name' "$plan_file")"
  if [[ -z "$tags" ]]; then
    decline_record "The plan for the recorded cut at $commit has no tags."
  fi
  while IFS= read -r tag; do
    found="$(remote_oid git "refs/tags/$tag^{}")"
    if [[ "$found" != "$commit" ]]; then
      decline_record "Tag $tag on origin does not point to the recorded cut at $commit (found ${found:-no annotated tag})."
    fi
  done <<<"$tags"
  git show "$commit:$plan_data" >"$work/landed-plan-data.json"
  units="$(units_of "$plan_file")"
  release="$(jq --raw-output '.[0].tag' <<<"$units")"
  release_plan_json="$(release_plan "$work/landed-plan-data.json" "$units")"
  cleanup_candidate "$marker"
  echo "Starting the already-tagged release $release at $commit for run $run_id."
  report_release "$release" "$release_plan_json" "$record"
  exit 0
}

# While a release is in flight, a cut tags nothing and leaves every intent
# pending for the release that follows it, and says which release is in
# flight and which run carries it.
report_in_flight() {
  local mark="$1" tags claim run line
  # An annotated tag is listed with its commit as <tag>^{}.
  tags="$(git ls-remote --tags origin | awk -v sha="$mark" '$1 == sha {
    sub(/^refs\/tags\//, "", $2); sub(/\^\{\}$/, "", $2); printf "%s%s", sep, $2; sep = ", "
  }')"
  line="The release ${tags:-at $mark} is in flight: $mark_name points to $mark."
  claim="$(remote_oid git "$(claim_ref "$mark")")"
  if [[ -n "$claim" ]] && git fetch --quiet origin "$(claim_ref "$mark")" &&
    run="$(recorded_run_id FETCH_HEAD)" && [[ -n "$run" ]]; then
    line+=" Its run is $server/actions/runs/$run."
  else
    line+=" No run of release.yml has claimed it yet: $server/actions/workflows/release.yml"
  fi
  release_notice notice "$line This cut tags nothing and leaves the pending intents for the next release, which version.yml cuts when this one ends or is abandoned."
}

# A dispatched run cuts only once CI's newest run for a push of the commit
# it checked out has succeeded, as a run CI's success started does, and
# otherwise exits. The runs of every workflow for the commit are read, every
# page of them, and matched by the CI workflow's name.
cut_after_ci() {
  local commit="$1" runs latest status conclusion url
  if ! runs="$(gh api --paginate --method GET "repos/$GITHUB_REPOSITORY/actions/runs" \
    -f event=push -f branch="$default_branch" -f head_sha="$commit" -F per_page=100)"; then
    echo "Could not read the runs of $CI_WORKFLOW for $commit." >&2
    exit 1
  fi
  # gh writes each page as a JSON object of its own.
  latest="$(jq --slurp --compact-output --arg name "$CI_WORKFLOW" \
    '[.[].workflow_runs[] | select(.name == $name)] | sort_by(.created_at, .id) | last // empty' <<<"$runs")"
  if [[ -z "$latest" ]]; then
    echo "$CI_WORKFLOW has no run for a push of $commit, so this run cuts nothing. The cut that follows a passing run of $CI_WORKFLOW cuts."
    exit 0
  fi
  status="$(jq --raw-output '.status' <<<"$latest")"
  conclusion="$(jq --raw-output '.conclusion // ""' <<<"$latest")"
  url="$(jq --raw-output '.html_url' <<<"$latest")"
  if [[ "$status" != completed ]]; then
    echo "$CI_WORKFLOW is $status for $commit ($url), so this run cuts nothing. The run its success starts cuts."
    exit 0
  fi
  if [[ "$conclusion" != success ]]; then
    echo "$CI_WORKFLOW ended $conclusion for $commit ($url), so this run cuts nothing. The cut that follows a fix cuts."
    exit 0
  fi
  echo "$CI_WORKFLOW succeeded for $commit: $url"
}

git fetch --quiet origin "refs/heads/$default_branch"
head="$(git rev-parse HEAD)"
tip="$(git rev-parse FETCH_HEAD)"
# intentional-release/candidate as this cut found it. A rerun's recovery
# reads it from its record instead.
marker_was=""
if ((attempt > 1)); then
  recover_cut "$tip"
fi

mark="$(remote_oid git "$mark_ref")"
if [[ -n "$mark" ]]; then
  report_in_flight "$mark"
  exit 0
fi

if [[ "$head" != "$tip" ]]; then
  echo "$default_branch has moved on from $head to $tip; the run for its newer commit cuts instead."
  exit 0
fi

if [[ "${GITHUB_EVENT_NAME:-}" == workflow_dispatch ]]; then
  : "${CI_WORKFLOW:?a dispatched cut needs the name of the CI workflow}"
  cut_after_ci "$head"
fi

# intentional-release/next as this cut found it. The cut updates it only if
# no one else has since.
release_branch_was=""
if [[ "$route" == pull-request ]]; then
  release_branch_was="$(remote_oid git "$release_ref")"
  marker_was="$(remote_oid git "$candidate_ref")"
fi

pending="$(pending_intents .)"

if ((pending > 0)); then
  echo "Applying $pending pending intents."
  intentional plan >"$plan_file"
  intentional apply
  if [[ -n "${AFTER_APPLY:-}" ]]; then
    echo "Running: $AFTER_APPLY"
    bash -c "$AFTER_APPLY"
  fi
  git add --all
  subject="chore(release): $(summary "$plan_file")"
  git commit --quiet --message "$subject"
  case "$route" in
    direct)
      # The release hooks of the version commit are checked before it lands.
      bash "$here/hooks.sh" . direct "${HOOKS_CALLER:-release.yml}"
      # The version commit, its tags and the in-flight mark land together, or
      # not at all.
      tag_and_push "$plan_file" . direct "HEAD:refs/heads/$default_branch"
      echo "Released: $subject"
      ;;
    pull-request)
      {
        echo "Merge this pull request when you want to release. The next run of version.yml then tags the merged commit and starts the release. Until then, version.yml rebuilds this branch from $default_branch on each push."
        jq --raw-output '.release_units | sort_by(.id)[] | "\n### \(.id) \(.new_version)\n\n\(.release_notes | sub("^## [^\n]*\n+"; ""))"' "$plan_file"
      } >"$work/pull-request.md"
      # intentional-release/next's version commit is the release pull request's
      # candidate. A refused release hook still updates the branch, puts the
      # problem at the top of the pull request and fails version.yml's run,
      # but does not block the merge.
      hooks_refused=false
      : >"$work/hooks-refused.md"
      if ! HOOKS_REFUSALS="$work/hooks-refused.md" bash "$here/hooks.sh" . candidate "${HOOKS_CALLER:-release.yml}"; then
        hooks_refused=true
        if [[ ! -s "$work/hooks-refused.md" ]]; then
          echo "- The release hook check failed without naming a problem. version.yml's log for this run says where it stopped." >>"$work/hooks-refused.md"
        fi
        {
          echo "> [!WARNING]"
          echo "> version.yml will not tag this release once it is merged, because a release hook's workflow is refused. Fix it before you merge:"
          echo ">"
          sed 's/^/> /' "$work/hooks-refused.md"
          echo
          cat "$work/pull-request.md"
        } >"$work/pull-request-checked.md"
        mv "$work/pull-request-checked.md" "$work/pull-request.md"
      fi
      # The default branch must still be the base, or the run for its newer
      # commit rebuilds intentional-release/next instead.
      git fetch --quiet origin "refs/heads/$default_branch"
      if [[ "$(git rev-parse FETCH_HEAD)" != "$(git rev-parse 'HEAD^1')" ]]; then
        echo "$default_branch has moved on from $(git rev-parse 'HEAD^1') to $(git rev-parse FETCH_HEAD); the run for its newer commit cuts instead."
        exit 0
      fi
      release_branch_is="$(remote_oid git "$release_ref")"
      if [[ "$release_branch_is" != "$release_branch_was" ]]; then
        echo "$release_branch changed while this cut ran, from ${release_branch_was:-nothing} to ${release_branch_is:-nothing}. The next cut rebuilds it." >&2
        exit 1
      fi
      if [[ -n "$release_branch_was" ]] &&
        git fetch --quiet origin "refs/heads/$release_branch" &&
        [[ "$(git rev-parse FETCH_HEAD)" == "$release_branch_was" ]] &&
        [[ "$(git rev-parse "$release_branch_was^{tree}")" == "$(git rev-parse 'HEAD^{tree}')" ]] &&
        [[ "$(git rev-parse "$release_branch_was^1")" == "$(git rev-parse 'HEAD^1')" ]]; then
        echo "$release_branch already holds this release."
        if [[ "$marker_was" != "$release_branch_was" ]]; then
          push_cut candidate "$release_branch_was" "${candidate_ref#refs/heads/}" \
            --force-with-lease="$candidate_ref:$marker_was" origin "$release_branch_was:$candidate_ref"
        fi
      else
        push_cut candidate "$(git rev-parse HEAD)" "$release_branch and ${candidate_ref#refs/heads/}" \
          --atomic --force-with-lease="$release_ref:$release_branch_was" --force-with-lease="$candidate_ref:$marker_was" \
          origin "HEAD:$release_ref" "HEAD:$candidate_ref"
        echo "Pushed $release_branch: $subject"
      fi
      output pull-request true
      output title "$subject"
      output pull-request-body "$work/pull-request.md"
      output base "$(git rev-parse 'HEAD^1')"
      output hooks-refused "$hooks_refused"
      ;;
  esac
  exit 0
fi

if ! commit="$(version_commit "$head")"; then
  echo "No intent is pending and no release waits for its tags."
  exit 0
fi
planned_from="$(git rev-parse "$commit^1")"
plan_from_parent "$commit"

if jq --exit-status '.release_units | length == 0' "$plan_file" >/dev/null; then
  echo "No intent is pending and no release waits for its tags."
  exit 0
fi
missing=0
while IFS= read -r tag; do
  if ! git rev-parse --quiet --verify "refs/tags/$tag" >/dev/null; then
    missing=$((missing + 1))
  fi
done < <(jq --raw-output '.tags[].name' "$plan_file")
if ((missing == 0)); then
  echo "No intent is pending, and the last release, $(summary "$plan_file"), is tagged."
  exit 0
fi
# The tag goes on the commit that landed the release, not on a later commit
# of the default branch.
echo "Tagging $(summary "$plan_file") at $commit, which landed it, planned from $planned_from."
rm -rf "$work/landed"
git worktree add --quiet --detach "$work/landed" "$commit"
# The release hooks of the landed commit are checked before it is tagged.
if ! bash "$here/hooks.sh" "$work/landed" landed "${HOOKS_CALLER:-release.yml}"; then
  git worktree remove --force "$work/landed"
  exit 1
fi
tag_and_push "$plan_file" "$work/landed" landed
git worktree remove --force "$work/landed"
