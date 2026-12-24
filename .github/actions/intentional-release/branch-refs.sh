#!/usr/bin/env bash
# Shared by the release cut and the Action major-tag publisher.

candidate_branch_ref() {
  printf '%s\n' refs/heads/intentional-release/candidate
}

cut_branch_ref() {
  printf '%s\n' "refs/heads/intentional-release/cut/$1"
}

anchor_branch_prefix() {
  printf '%s\n' refs/heads/intentional-release/anchor/
}

uses_workflow_token() {
  jq -e '.level == "tracked" or .level == "versioned"' "$1" >/dev/null
}

remote_oid() {
  local git_command="$1" ref="$2" found
  found="$("$git_command" ls-remote origin "$ref")" || return
  awk -v ref="$ref" '$2 == ref { print $1 }' <<<"$found"
}

workflow_permission_refused() {
  [[ "$1" == *"refusing to allow a GitHub App to create or update workflow"* ]]
}

release_notice() {
  local severity="$1" message="$2"
  if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    printf '%s\n\n' "$message" >>"$GITHUB_STEP_SUMMARY" || true
  fi
  printf '::%s::%s\n' "$severity" "${message//$'\n'/%0A}"
}

branch_push_refusal() {
  local output="$1" branches="$2" ref
  case "$output" in
    *GH006*|*GH013*|*"protected branch"*|*"repository rule violations"*)
      ref="$(awk '/GH006|GH013|protected branch|repository rule violations/ {
        for (i = 1; i <= NF; i++) {
          if ($i ~ /^refs\/(heads|tags)\//) {
            sub(/\.$/, "", $i)
            print $i
            exit
          }
        }
      }' <<<"$output")"
      case "$ref" in
        refs/heads/intentional-release/*)
          release_notice error "GitHub rules refused $ref. Allow GitHub Actions to create, force-push and delete branches matching intentional-release/**/*."
          ;;
        "")
          release_notice error "GitHub rules refused a ref in this push. See the Git error above."
          ;;
        *)
          release_notice error "GitHub rules refused $ref. Check the GitHub rules for that ref."
          ;;
      esac
      ;;
    *"cannot lock ref"*|*"cannot create ref"*|*"stale info"*)
      if [[ -n "$branches" ]]; then
        release_notice error "Check the conflicting branch in the Git error for $branches. The intentional-release/ prefix is reserved for the release chain."
      fi
      ;;
  esac
}

delete_release_branch() {
  local git_command="$1" ref="$2" seen="$3" recovery="$4"
  local output now
  [[ -n "$seen" ]] || return 0
  if output="$("$git_command" push --force-with-lease="$ref:$seen" origin ":$ref" 2>&1)"; then
    printf '%s\n' "$output"
  elif now="$(remote_oid "$git_command" "$ref")" && [[ -z "$now" ]]; then
    return 0
  else
    printf '%s\n' "$output" >&2
    release_notice warning "Could not delete ${ref#refs/heads/}. $recovery If a GitHub rule refused it, allow GitHub Actions to delete branches matching intentional-release/**/*."
  fi
}
