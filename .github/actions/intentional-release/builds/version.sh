#!/usr/bin/env bash
# Prints the version of one release unit that the checked-out commit's
# manifests carry, which is the version its build reports, as intentional
# status reads them.
#
# Usage: version.sh RELEASE_UNIT
#
# intentional status reports the version of the unit's latest release tag.
# A version commit that is not tagged yet, such as the release pull
# request's, already carries the next version in its manifests, and status
# lists each of those committed projections as drift, with that version as
# its actual value. Every committed projection must then have drifted to the
# same version, or the build's version is unknown.
#
# Status lists an injected projection's placeholder as drift too, and does
# not say which projection a drift entry belongs to, so a unit with injected
# projections and drift cannot be rehearsed until it does, nor one whose
# release model is stale, since the model says which projections are
# injected:
# https://github.com/wyrd-company/intentional-cli/issues/79
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "::error::Usage: version.sh RELEASE_UNIT" >&2
  exit 2
fi
unit="$1"
status="$(intentional status --json)"
current="$(jq -er --arg unit "$unit" '.release_units[] | select(.id == $unit) | .current' <<<"$status")" || {
  echo "::error::intentional status names no release unit $unit." >&2
  exit 1
}
mapfile -t drifted < <(jq -r --arg unit "$unit" '.drift[]? | select(.release_unit == $unit) | .actual' <<<"$status")
if [[ ${#drifted[@]} -eq 0 ]]; then
  echo "$current"
  exit 0
fi
if jq -e '.release_model_stale == true' <<<"$status" >/dev/null; then
  echo "::error::The release model is stale, so the rehearsal cannot tell which of $unit's projections are injected. Run intentional model and commit .intentional/release-model.json." >&2
  exit 1
fi
injected="$(jq -er --arg unit "$unit" '[.release_units[$unit].projections[]? | select(.mode == "injected")] | length' .intentional/release-model.json)"
if [[ $injected -gt 0 ]]; then
  echo "::error::The rehearsal cannot tell $unit's version: intentional status reports drift, and $unit has injected projections, whose placeholders status lists as drift without saying which projection each entry is. Rehearse a commit with no drift, or follow https://github.com/wyrd-company/intentional-cli/issues/79, which makes status name each entry's projection." >&2
  exit 1
fi
committed="$(jq -er --arg unit "$unit" '[.release_units[$unit].projections[]? | select(.mode == "committed")] | length' .intentional/release-model.json)"
mapfile -t versions < <(printf '%s\n' "${drifted[@]}" | LC_ALL=C sort -u)
if [[ ${#versions[@]} -ne 1 || ${#drifted[@]} -ne $committed ]]; then
  echo "::error::The committed versions of $unit disagree: its latest release is $current, and its manifests carry $(printf '%s ' "${drifted[@]}")across ${#drifted[@]} of its $committed committed projections." >&2
  exit 1
fi
echo "${versions[0]}"
