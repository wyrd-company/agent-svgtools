#!/usr/bin/env bash
set -euo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(cd -- "$script_dir/../.." && pwd)
temporary_dir=$(mktemp -d)
font_file=$(fc-match -f '%{file}\n' sans | sed -n '1p')
trap 'rm -rf -- "$temporary_dir"; rm -f -- /tmp/agent-svgtools-ci-gate-raw.gif' EXIT

cd "$repo_root"
cargo build --quiet
export PATH="${CARGO_TARGET_DIR:-$repo_root/target}/debug:$PATH"

examples_dir="$repo_root/docs/user/examples"
assets_dir="$repo_root/docs/user/assets"
mkdir -p "$assets_dir"

# 1. Tutorial captures (generated directly by agent-svgtools judge)
agent-svgtools judge "$examples_dir/owl.png" "$examples_dir/first-pass.svg" \
  --foreground --grid \
  --side-by-side "$assets_dir/tutorial-first-pass-side-by-side.png" \
  --diff-image "$assets_dir/tutorial-first-pass-diff.png" >/dev/null

agent-svgtools judge "$examples_dir/owl.png" "$examples_dir/final.svg" \
  --foreground \
  --side-by-side "$assets_dir/tutorial-final-side-by-side.png" >/dev/null

# 2. Reconstruction workflow artifact overview (side-by-side, diff+grid, clean blend)
agent-svgtools judge "$examples_dir/owl.png" "$examples_dir/first-pass.svg" \
  --foreground \
  --side-by-side "$temporary_dir/sbs-clean.png" \
  --blend "$temporary_dir/blend-clean.png" >/dev/null

make_panel() {
  local src=$1
  local label=$2
  local width=$3
  local out=$4
  magick -size "${width}x360" xc:'#ffffff' \
    \( "$src" -resize "$((width - 28))x290" \) \
    -gravity center -geometry +0+14 -composite \
    -font "$font_file" -fill '#1e293b' -pointsize 16 \
    -gravity north -annotate +0+14 "$label" \
    -bordercolor '#cbd5e1' -border 1 \
    "$out"
}

make_panel "$temporary_dir/sbs-clean.png" "Side-by-side (--side-by-side)" 540 "$temporary_dir/panel-sbs.png"
make_panel "$assets_dir/tutorial-first-pass-diff.png" "Diff heatmap + grid (--diff-image --grid)" 380 "$temporary_dir/panel-diff.png"
make_panel "$temporary_dir/blend-clean.png" "Onion-skin blend (--blend)" 360 "$temporary_dir/panel-blend.png"

magick "$temporary_dir/panel-sbs.png" \
  "$temporary_dir/panel-diff.png" \
  "$temporary_dir/panel-blend.png" \
  +append -background '#f8fafc' -splice 16x16 -gravity southeast -splice 16x16 \
  "$assets_dir/workflow-artifacts.png"

# 3. CI visual gate terminal recording and still screenshot via VHS
vhs "$script_dir/ci-gate.tape"
gifsicle --loopcount=forever --colors 128 -O3 \
  /tmp/agent-svgtools-ci-gate-raw.gif \
  > "$assets_dir/ci-gate.gif"
