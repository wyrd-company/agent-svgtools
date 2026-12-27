#!/usr/bin/env bash
# The refs of the standalone chain, shared by its workflows. Source
# branch-refs.sh first, for remote_oid and release_notice.

# The in-flight mark, the branch that marks the release in flight.
in_flight_mark_ref() {
  printf '%s\n' refs/heads/intentional-release/in-flight
}

# The cut record of a run of version.yml: a custom ref, not a branch.
cut_record_ref() {
  printf '%s\n' "refs/intentional-release/cut/$1"
}

# The claim of a release's run on the release commit: a custom ref.
claim_ref() {
  printf '%s\n' "refs/intentional-release/claim/$1"
}

# The promotion claim of promote.yml on the release commit: a custom ref.
promote_ref() {
  printf '%s\n' "refs/intentional-release/promote/$1"
}

# The applied infrastructure record for an environment: a custom ref.
infra_applied_ref() {
  printf '%s\n' "refs/intentional-release/infra/$1"
}

# The active or failed infrastructure apply lease for an environment: a custom ref.
infra_applying_ref() {
  printf '%s\n' "refs/intentional-release/infra-applying/$1"
}

# The run ID a cut record or claim records in its message, from the
# fetched commit given.
recorded_run_id() {
  git log -1 --format=%s "$1" | sed -n 's/.*workflow run \([0-9][0-9]*\).*/\1/p'
}

# Names the cause of a push that GitHub's rules refused, with the setup item
# for the standalone chain, which exempts the chain's branches by name. A
# refused push for any other cause is left to branch_push_refusal.
standalone_push_refusal() {
  local output="$1" branches="$2" ref
  case "$output" in
    *GH006* | *GH013* | *"protected branch"* | *"repository rule violations"*)
      ref="$(awk '/GH006|GH013|protected branch|repository rule violations/ {
        for (i = 1; i <= NF; i++) {
          if ($i ~ /^refs\//) {
            sub(/\.$/, "", $i)
            print $i
            exit
          }
        }
      }' <<<"$output")"
      case "$ref" in
        refs/heads/intentional-release/*)
          release_notice error "GitHub rules refused ${ref#refs/heads/}. In your branch protection rules and rulesets, allow GitHub Actions to create, force-push and delete ${ref#refs/heads/}, as the release chain's setup list says."
          ;;
        "")
          release_notice error "GitHub rules refused a ref in this push. See the Git error above."
          ;;
        *)
          release_notice error "GitHub rules refused $ref. Check the GitHub rules for that ref."
          ;;
      esac
      ;;
    *)
      branch_push_refusal "$output" "$branches"
      ;;
  esac
}

# Deletes a custom ref with a lease on the commit it was seen at. A custom ref
# is not in GitHub's branch list, so a deletion that fails names the full ref
# and the push that removes it, with when it is safe to.
delete_custom_ref() {
  local ref="$1" seen="$2" when="$3" output now
  [[ -n "$seen" ]] || return 0
  if output="$(git push --force-with-lease="$ref:$seen" origin ":$ref" 2>&1)"; then
    printf '%s\n' "$output"
  elif now="$(remote_oid git "$ref")" && [[ -z "$now" ]]; then
    return 0
  else
    printf '%s\n' "$output" >&2
    release_notice warning "Could not delete $ref. $when, remove it with: git push origin :$ref"
  fi
}
