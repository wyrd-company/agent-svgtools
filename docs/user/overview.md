---
title: Overview
order: 1
product: agent-svgtools
relationships:
  demonstrates: owl-reconstruction-demo
  references: README
---

`agent-svgtools` gives coding agents and developers a measurable feedback loop for reconstructing raster artwork as clean, maintainable SVG. It renders candidate SVGs, compares them with a reference image, localizes visible differences, and audits the vector structure that similarity scores alone cannot evaluate.

![Terminal recording of an agent reconstructing an owl from a raster image with agent-svgtools, showing colors, foreground scores, comparison cards, and a final inspect audit](assets/demo.gif)

The recording replays three real iterations on an owl reference image: reading the palette with `colors`, scoring a semantic first pass and two focused revisions with `judge --foreground`, inspecting visual side-by-side comparisons after each round, and running `inspect` to confirm a concise, vector-only final SVG.

## Why component-first reconstruction

Automatic tracing converts pixel contours into hundreds of micro-paths and sampled edge colors, which produces files that are hard to edit or maintain. `agent-svgtools` supports a component-first workflow instead: identify the silhouette and semantic parts, author deliberate primitives and Bézier curves, audit the SVG structure with `inspect`, and use scores and visual artifacts to guide focused revisions. Automatic `trace` remains available as a disposable diagnostic for an isolated shape when a task permits it.

## Core capabilities

- **Pure Rust executable** — ships as a single static binary with no C runtime dependencies.
- **Machine-first output** — emits TOON by default for token efficiency, with `--format json`, `--format jsonl`, and `--pretty` available for scripts and CI.
- **Structural inspection** — reports `viewBox`, authored graphics, path and command counts, groups, reusable definitions, named components, authored palette colors, and unsafe or external resources.
- **Alpha-aware scoring** — combines pixel match and SSIM, with `--foreground` scope to exclude shared transparent canvas and penalize alpha disagreement. See [How scoring works](scoring.md).
- **Visual comparison artifacts** — writes diff heatmaps, labeled side-by-side panels, onion-skin blends, and optional coordinate grids only to explicit paths you pass.

## Scores are evidence, not acceptance

`agent-svgtools` makes structural defects and visual discrepancies observable so each revision is grounded in data. A person or vision-capable agent still decides whether the SVG looks finished; a numeric score is evidence, not acceptance.

## Where to go next

- Walk through a complete reconstruction with downloadable sample files in [Getting started](getting-started.md).
- Install the binary in [Installation](install.md).
- Follow the day-to-day agent loop in [Run the reconstruction workflow](usage.md).
- Look up every subcommand, option, and exit code in [Command reference](commands.md).
