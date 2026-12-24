#!/usr/bin/env bash
# Sourced by npm.sh and crates.sh. A registry accepts a version and serves it
# a little later, so a job that waits for a registry reads it again every
# POLL_SECONDS until it serves the version, within one bound of WAIT_SECONDS
# for the whole job: from its first read to its last, across all its
# packages and all its requests. A request never runs past the bound.
#
# publish-npm.yml and publish-crates-io.yml set WAIT_SECONDS and POLL_SECONDS
# for the steps that wait.

# The longest one request may take while time is left.
request_seconds=60
# Microseconds since the epoch at which the job's waits end, set by its first
# read.
deadline=""

now_us() {
  local now="${EPOCHREALTIME/[.,]/}"
  echo "$((10#$now))"
}

start_waiting() {
  : "${WAIT_SECONDS:?the bound of the waits, in seconds, is required}"
  : "${POLL_SECONDS:?the seconds between reads are required}"
  if [[ -z "$deadline" ]]; then
    deadline=$(($(now_us) + WAIT_SECONDS * 1000000))
  fi
}

# What a read's result, as fetch and read_once set it, says happened.
answered() {
  local status="${1%%!*}" exit=""
  if [[ "$1" == *!* ]]; then
    exit="${1#*!}"
  fi
  if [[ "$status" == 000 ]]; then
    echo "gave no answer${exit:+ (curl exit $exit)}"
  else
    echo "answered HTTP ${status}${exit:+, and the transfer failed (curl exit $exit)}"
  fi
}

# Reads the URL $2 into the file $3 once, with any further curl options, and
# sets the variable named $1 to the HTTP status, followed by ! and curl's exit
# status when the transfer failed, such as 200!18 for a body cut short. Only a
# complete 200 is the status 200. 000 means no answer came. It follows no
# redirect, so a check that takes only 200 or 404 stops on one.
read_once() {
  # Named so that no caller's variable it sets is one of its own.
  local read_into="$1" read_url="$2" read_output="$3" read_status="" read_exit=0
  shift 3
  read_status="$(curl --silent --show-error \
    --header 'Cache-Control: no-cache' "$@" \
    --output "$read_output" --write-out '%{http_code}' -- "$read_url")" || read_exit=$?
  read_status="${read_status:-000}"
  if ((read_exit != 0)); then
    read_status="$read_status!$read_exit"
  fi
  printf -v "$read_into" '%s' "$read_status"
}

# Reads as read_once does, following redirects, as installers do, within the
# job's bound: the request's limit is the time left, at most request_seconds,
# and no request starts after the bound. It runs in the job's shell, not a
# subshell, so the bound its first read sets holds for all the job's reads.
fetch() {
  local fetch_into="$1" fetch_url="$2" fetch_output="$3" fetch_left
  shift 3
  start_waiting
  fetch_left=$((deadline - $(now_us)))
  if ((fetch_left > request_seconds * 1000000)); then
    fetch_left=$((request_seconds * 1000000))
  fi
  if ((fetch_left <= 0)); then
    printf -v "$fetch_into" '%s' 000
    return
  fi
  read_once "$fetch_into" "$fetch_url" "$fetch_output" "$@" --location \
    --max-time "$(printf '%d.%06d' $((fetch_left / 1000000)) $((fetch_left % 1000000)))"
}

# Waits until the next read, or returns 1 when the next read would come after
# the bound.
pause() {
  if ((deadline - $(now_us) < POLL_SECONDS * 1000000)); then
    return 1
  fi
  sleep "$POLL_SECONDS"
}

# Seconds since the job's first read, to two decimals.
waited() {
  local spent=$(($(now_us) - deadline + WAIT_SECONDS * 1000000))
  printf '%d.%02d' $((spent / 1000000)) $((spent % 1000000 / 10000))
}
