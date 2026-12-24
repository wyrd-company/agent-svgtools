#!/usr/bin/env bash
# Extracts one build's archive into a new folder, with a tool the runner's
# operating system provides, so a change to a runner image's extra tools
# cannot break the smoke test.
#
# Usage: extract.sh ARCHIVE DESTINATION
#
# ARCHIVE ends in .zip, .tar.gz or .tgz. DESTINATION must not exist yet.
# Windows extracts both with its own tar.exe, a bsdtar, and macOS with
# /usr/bin/tar, also a bsdtar. Linux extracts a .tar.gz or .tgz with tar, and
# a .zip with unzip or bsdtar, whichever it finds first, because no zip tool
# comes with every Linux image.
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "::error::Usage: extract.sh ARCHIVE DESTINATION"
  exit 2
fi
archive="$1"
destination="$2"
system="${RUNNER_OS:-$(uname -s)}"
case "$system" in
  Windows | MINGW* | MSYS* | CYGWIN*)
    system=Windows
    archive="$(cygpath -u "$archive")"
    destination="$(cygpath -u "$destination")"
    ;;
  macOS | Darwin) system=macOS ;;
  *) system=Linux ;;
esac
if [[ ! -f "$archive" ]]; then
  echo "::error::The archive ${archive##*/} is not among the build's files."
  if [[ -d "$(dirname "$archive")" ]]; then
    echo "The files are:"
    ls -1 "$(dirname "$archive")"
  fi
  exit 1
fi
if [[ -e "$destination" ]]; then
  echo "::error::$destination already exists."
  exit 1
fi
case "$archive" in
  *.zip) format=zip ;;
  *.tar.gz | *.tgz) format=tar.gz ;;
  *)
    echo "::error::${archive##*/} is not a .zip, .tar.gz or .tgz archive."
    exit 1
    ;;
esac
mkdir -p "$destination"

case "$system" in
  Windows)
    root="${SYSTEMROOT:-${SystemRoot:-C:\\Windows}}"
    tar_exe="$(cygpath -u "$root")/System32/tar.exe"
    "$tar_exe" -xf "$(cygpath -w "$archive")" -C "$(cygpath -w "$destination")"
    ;;
  macOS)
    /usr/bin/tar -xf "$archive" -C "$destination"
    ;;
  *)
    if [[ "$format" == tar.gz ]]; then
      tar -xzf "$archive" -C "$destination"
    elif command -v unzip >/dev/null; then
      unzip -q "$archive" -d "$destination"
    elif command -v bsdtar >/dev/null; then
      bsdtar -xf "$archive" -C "$destination"
    else
      echo "::error::No tool on this runner extracts ${archive##*/}: install unzip or bsdtar, or build a .tar.gz for Linux."
      exit 1
    fi
    ;;
esac
echo "Extracted ${archive##*/} into $destination:"
find "$destination" -maxdepth 2 | LC_ALL=C sort
