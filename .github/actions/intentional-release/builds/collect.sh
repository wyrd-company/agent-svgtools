#!/usr/bin/env bash
# Collects the files each build wrote into one folder and writes SHA256SUMS,
# as the GitHub Release carries them. release.yml stages what it collects;
# rehearse.yml smoke tests it.
#
# Environment: BUILDS, the build names separated by spaces; RUNNER_TEMP, whose
# builds/<build> folder holds each build's files; STAGED, the folder whose
# github-release folder receives them.
set -euo pipefail

# Every build must have written files, and a release's files share one
# folder, so each name comes from one build.
# shellcheck disable=SC2153 # BUILDS comes from the environment.
read -r -a builds <<<"$BUILDS"
mkdir -p "$RUNNER_TEMP/builds" "$STAGED/github-release"
for folder in "$RUNNER_TEMP"/builds/*; do
  if [[ -e "$folder" && " ${builds[*]} " != *" ${folder##*/} "* ]]; then
    echo "::error::${folder##*/} is from no build of the GitHub Release."
    exit 1
  fi
done
for build in "${builds[@]}"; do
  folder="$RUNNER_TEMP/builds/$build"
  if [[ ! -d "$folder" || -z "$(find "$folder" -type f -print -quit)" ]]; then
    echo "::error::The build $build wrote no files."
    exit 1
  fi
  while IFS= read -r -d '' file; do
    name="$(basename "$file")"
    # The names smoke.yml and the publishers download by: SHA256SUMS lists
    # each name on one line, and a GitHub Release asset name is one word.
    if [[ "$name" == *\\* || "$name" =~ [[:space:][:cntrl:]] ]]; then
      echo "::error::The build $build wrote a file whose name has a space, a backslash or a control character, which the GitHub Release cannot stage: $(printf '%q' "$name")"
      exit 1
    fi
    if [[ "$name" == SHA256SUMS || -e "$STAGED/github-release/$name" ]]; then
      echo "::error::Two builds wrote $name, or a build wrote SHA256SUMS, which the chain writes."
      exit 1
    fi
    mv "$file" "$STAGED/github-release/$name"
  done < <(find "$folder" -type f -print0)
done
cd "$STAGED/github-release"
mapfile -t files < <(find . -maxdepth 1 -type f -printf '%f\n' | LC_ALL=C sort)
sha256sum -- "${files[@]}" >SHA256SUMS
cat SHA256SUMS
