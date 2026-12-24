#!/usr/bin/env bash
set -euo pipefail

packages="$(jq -er '.targets["crates-io"].consumer_path.packages[]' .github/intentional/plan.json)"
mapfile -t crates <<<"$packages"
work="$(mktemp -d "$RUNNER_TEMP/crates.XXXXXXXX")"
export CARGO_TARGET_DIR="$work/target"
for crate in "${crates[@]}"; do
  tar -xzf "$RUNNER_TEMP/staged/$crate-$VERSION.crate" -C "$work"
  test -f "$work/$crate-$VERSION/Cargo.toml"
done

for crate in "${crates[@]}"; do
  cd "$work/$crate-$VERSION"
  options=()
  for sibling in "${crates[@]}"; do
    if [[ "$sibling" != "$crate" ]]; then
      # A workspace dependency in the packaged manifest points to crates.io.
      # Use the extracted sibling even if this version is already public.
      path="$(jq -Rn --arg path "$work/$sibling-$VERSION" '$path')"
      options+=(--config "patch.crates-io.$sibling.path=$path")
    fi
  done
  if [[ ${#options[@]} == 0 ]]; then
    options=(--locked)
  fi
  cargo "+$CARGO_VERSION" build --release "${options[@]}"
  # Unit and integration tests may rely on files excluded from the package.
  # For a library, exercise its consumer-facing documentation tests.
  metadata="$(cargo "+$CARGO_VERSION" metadata --no-deps --format-version 1)"
  if jq -e 'any(.packages[].targets[]; .kind | index("lib") != null)' <<<"$metadata" >/dev/null; then
    cargo "+$CARGO_VERSION" test --release --doc "${options[@]}"
  fi
  bins="$(jq -r '.packages[].targets[] | select(.kind | index("bin")) | .name' <<<"$metadata")"
  while IFS= read -r bin; do
    if [[ -n "$bin" ]]; then
      "$CARGO_TARGET_DIR/release/$bin" --help
    fi
  done <<<"$bins"
done
