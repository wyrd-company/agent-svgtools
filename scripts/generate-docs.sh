#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cd "$repo_root"

AGENT_SVGTOOLS_BLESS=1 cargo test --test user_docs generated_command_reference_is_up_to_date -- --exact
