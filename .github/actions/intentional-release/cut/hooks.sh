#!/usr/bin/env bash
# Checks the release hooks of the commit checked out in a directory before
# version.yml tags it, as the release workflow templates design's
# hook-triggers says. Reads the plan data and the workflows at that commit
# with yq and jq.
#
# Usage: hooks.sh <directory> <direct|candidate|landed> [release.yml|promote.yml]
#
# The phase names the commit checked: direct, the version commit the cut has
# just made on the default branch route; candidate, the version commit on
# intentional-release/next, which the release pull request merges; landed, the commit
# that landed the release pull request, which the cut is about to tag.
#
# Each hook's workflow declares workflow_call with no required inputs and
# declares any input it takes for its release unit's tag as a string. It
# starts on no tag push, tag creation or GitHub Release. The check walks
# local reusable-workflow calls to check GitHub's count and depth limits.
# The hook call must pass each required secret and use declared names.
# A refusal writes an error and exits 1.
# When HOOKS_REFUSALS names a file, it also writes each problem there as a
# line of Markdown. For every other workflow that starts on a tag push, a
# tag's creation or a GitHub Release, or that cannot be read as YAML, it
# writes a warning, and adds it to the job summary when GITHUB_STEP_SUMMARY
# is set. Nothing about a workflow that is not a hook makes it exit 1.

set -euo pipefail

directory="${1:?a directory is required}"
phase="${2:?a phase is required: direct, candidate or landed}"
caller_file="${3:-${HOOKS_CALLER:-release.yml}}"
plan_data="$directory/.github/intentional/plan.json"
workflows="$directory/.github/workflows"

case "$phase" in
  direct | candidate | landed) ;;
  *)
    echo "Unknown phase $phase: use direct, candidate or landed." >&2
    exit 2
    ;;
esac

case "$caller_file" in
  release.yml | promote.yml) ;;
  *)
    echo "Unknown hooks caller $caller_file: use release.yml or promote.yml." >&2
    exit 2
    ;;
esac
caller_path=".github/workflows/$caller_file"

# What a workflow starts on, from its on: key, which names one event, a list
# of events or a map of events. A push starts on a tag push unless it filters
# branches and names no tags; GitHub applies no paths filter to a tag push.
# Fails, and prints nothing, when yq cannot read the file.
triggers() {
  local on
  on="$(yq --output-format=json '.on' "$1" 2>/dev/null)" || return 1
  jq --compact-output '
    (if type == "string" then {(.): null}
     elif type == "array" then (map({(.): null}) | add // {})
     elif type == "object" then .
     else {} end) as $on
    | ($on.push) as $push
    | {
        tag_push: (($on | has("push")) and (
          ($push | type) != "object"
          or ($push | has("tags") or has("tags-ignore"))
          or (($push | has("branches") or has("branches-ignore")) | not))),
        tag_create: ($on | has("create")),
        release: ($on | has("release")),
        call: ($on | has("workflow_call")),
        inputs: ($on.workflow_call.inputs // {}),
        secrets: ($on.workflow_call.secrets // {}),
        required_inputs: [
          ($on.workflow_call | if type == "object" then (.inputs // {}) else {} end)
          | to_entries[] | select(.value | type == "object" and .required == true) | .key]
      }' <<<"$on"
}

case "$phase" in
  direct) fix="Fix it on the default branch: the next cut applies the pending intents again and tags its own version commit." ;;
  candidate) fix="Fix it before you merge the release pull request: version.yml refuses to tag a landed commit whose release hook is refused." ;;
  landed) fix="The release is tagged on the commit that landed it, so land the fix with an intent for a release unit this release carries: the next run of version.yml folds it into the release, and merging the release pull request again lands the fix." ;;
esac

refused=0
refuse() {
  refused=1
  echo "::error file=$1::$2 $fix"
  if [[ -n "${HOOKS_REFUSALS:-}" ]]; then
    echo "- \`$1\`: $2" >>"$HOOKS_REFUSALS"
  fi
}

# The standalone plan names each hook's own workflow under its ran: step.
# Read exactly one object, even if there are no hooks.
if ! plan="$(jq --compact-output --slurp '
    if length == 1 and (.[0] | type) == "object"
    then .[0] else error("not one JSON object") end' "$plan_data" 2>/dev/null)"; then
  refuse ".github/intentional/plan.json" "version.yml cannot read the standalone plan as one JSON object, so it cannot check the release hooks. Apply the release chain template again."
  exit 1
fi

declare -A hooked_files=()
declare -A call_depth=()
workflow_jobs() {
  yq --output-format=json '.jobs' "$1" 2>/dev/null
}

called_jobs() {
  jq --raw-output 'to_entries[] | select(.value.uses != null) | [.key, .value.uses] | @tsv'
}

# The caller is level one. Charge each distinct called workflow once, but
# visit its children again when reached by a deeper path. External workflow
# references count once each; only GitHub checks what they call in turn.
check_call() {
  local uses="$1" depth="$2" path="$3" caller="$4"
  local previous="${call_depth[$uses]:-0}" child_calls job child
  if ((depth > 10)); then
    refuse "$path" "$caller reaches $uses at reusable-workflow level $depth. GitHub allows at most ten levels including $caller_file."
    return
  fi
  if ((previous == 0 && ${#call_depth[@]} >= 50)); then
    refuse "$path" "$caller reaches $uses past GitHub's limit of 50 unique reusable workflows."
    return
  fi
  if ((previous >= depth)); then
    return
  fi
  call_depth["$uses"]="$depth"
  if [[ "$uses" == ./.github/workflows/* ]]; then
    if ! child_calls="$(workflow_jobs "$directory/${uses#./}" | called_jobs)"; then
      refuse "$path" "$caller calls $uses, whose jobs version.yml cannot read. Fix the workflow path or its YAML."
      return
    fi
    while IFS=$'\t' read -r job child; do
      [[ -n "$job" ]] || continue
      check_call "$child" "$((depth + 1))" "$path" "$caller"
    done <<<"$child_calls"
  fi
}

if release_jobs="$(workflow_jobs "$workflows/$caller_file")" &&
  release_calls="$(called_jobs <<<"$release_jobs")"; then
  while IFS=$'\t' read -r job uses; do
    [[ -n "$job" && "$job" != hook-* ]] || continue
    check_call "$uses" 2 "$caller_path" "The release job $job"
  done <<<"$release_calls"
else
  refuse "$caller_path" "version.yml cannot read $caller_file's jobs. Apply the release chain template again."
  exit 1
fi

while IFS= read -r name; do
  [[ -n "$name" ]] || continue
  file="$(jq --raw-output --arg step "ran:$name" '.workflows[$step] // ""' <<<"$plan")"
  if [[ ! "$file" =~ ^[A-Za-z0-9._-]+\.ya?ml$ ]]; then
    refuse ".github/intentional/plan.json" "The release hook $name does not name a workflow of this repository. Apply the release chain template again."
    continue
  fi
  path=".github/workflows/$file"
  hooked_files["$file"]=1
  if [[ ! -f "$directory/$path" ]]; then
    refuse "$path" "The release hook $name runs $path, which does not exist."
    continue
  fi
  if ! on="$(triggers "$directory/$path")"; then
    refuse "$path" "version.yml cannot read $path, the workflow of the release hook $name, as YAML."
    continue
  fi
  if [[ "$(jq '.call' <<<"$on")" != true ]]; then
    refuse "$path" "$path, the workflow of the release hook $name, does not declare workflow_call. Add it to the on: key so $caller_file can call it."
  fi
  required="$(jq --raw-output '.required_inputs | join(", ")' <<<"$on")"
  if [[ -n "$required" ]]; then
    refuse "$path" "$path, the workflow of the release hook $name, declares required workflow_call inputs: $required. Make them optional."
  fi
  tag_input="$(jq --raw-output --arg name "$name" '.hooks[$name].tag_input // ""' <<<"$plan")"
  if [[ -n "$tag_input" ]] && ! jq --exit-status --arg input "$tag_input" '.inputs[$input].type == "string"' <<<"$on" >/dev/null; then
    refuse "$path" "The release hook $name passes its tag to $tag_input. Declare that input as an optional string under on.workflow_call.inputs in $path."
  fi
  # Match release.yml's job ID encoding and check the keys actually passed by
  # that call. Different hooks can call the same workflow with different keys.
  job="hook-${name//_/__}"
  job="${job//./_d}"
  mismatch="$(jq --raw-output --argjson jobs "$release_jobs" --arg job "$job" '
    ($jobs[$job].secrets // {} | keys | map(ascii_upcase)) as $passed
    | (.secrets | keys | map(ascii_upcase)) as $declared
    | [.secrets | to_entries[] | select(.value | type == "object" and .required == true) | .key | ascii_upcase] as $required
    | (($passed - $declared) | select(length > 0) |
        "passes undeclared secrets: \(join(", ")). Declare them under on.workflow_call.secrets or remove them from secrets=."),
      (($required - $passed) | select(length > 0) |
        "omits required secrets: \(join(", ")). Name them in secrets= or make them optional under on.workflow_call.secrets.")
  ' <<<"$on")"
  while IFS= read -r problem; do
    [[ -n "$problem" ]] || continue
    refuse "$path" "The release hook $name $problem"
  done <<<"$mismatch"
  check_call "./$path" 2 "$path" "The release hook $name"
  if [[ "$(jq '.tag_push' <<<"$on")" == true ]]; then
    refuse "$path" "$path, the workflow of the release hook $name, starts on a tag push. Remove its push trigger, or give push a branches filter and no tags, so it runs once for each release, inside it."
  fi
  if [[ "$(jq '.tag_create' <<<"$on")" == true ]]; then
    refuse "$path" "$path, the workflow of the release hook $name, starts on create, which a tag's creation starts. Remove that trigger."
  fi
  if [[ "$(jq '.release' <<<"$on")" == true ]]; then
    refuse "$path" "$path, the workflow of the release hook $name, starts on a GitHub Release. Remove its release trigger; the hook runs in each release instead."
  fi
done < <(jq --raw-output '(.hooks // {}) | keys[]' <<<"$plan")

tag_effect="The chain's tags start no workflow, because version.yml pushes them with its GITHUB_TOKEN."
release_effect="The chain's GitHub Releases start no workflow, because the publish workflow publishes them with its GITHUB_TOKEN."
advice="A workflow meant to run for each release is a release hook: see https://intentional.foo/docs/release/hooks/"

warn() {
  echo "::warning file=$1::$2"
  if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    echo "- \`$1\`: $2" >>"$GITHUB_STEP_SUMMARY"
  fi
}

shopt -s nullglob
for path in "$workflows"/*.yml "$workflows"/*.yaml; do
  file="${path#"$workflows"/}"
  [[ -z "${hooked_files[$file]:-}" ]] || continue
  if ! on="$(triggers "$path")"; then
    warn ".github/workflows/$file" ".github/workflows/$file cannot be read as YAML, so version.yml cannot tell whether it starts on a tag or a GitHub Release, and GitHub runs it on no event until its syntax is fixed. It is not a release hook, so the cut goes on."
    continue
  fi
  if [[ "$(jq '.tag_push or .tag_create' <<<"$on")" == true ]]; then
    warn ".github/workflows/$file" ".github/workflows/$file starts on a tag push or a tag's creation and is not a release hook. $tag_effect $advice"
  fi
  if [[ "$(jq '.release' <<<"$on")" == true ]]; then
    warn ".github/workflows/$file" ".github/workflows/$file starts on a GitHub Release and is not a release hook. $release_effect $advice"
  fi
done

exit "$refused"
