---
title: Run the reconstruction workflow
order: 4
product: agent-svgtools
relationships:
  uses: agent-svgtools-skill
  demonstrates: owl-reconstruction-demo
---

Use this guide to run a component-first raster-to-SVG reconstruction loop with an AI coding agent or from your own terminal. For a step-by-step walkthrough with downloadable sample files, start with [Getting started](getting-started.md). For how scores and error regions are calculated, see [How scoring works](scoring.md).

![Animated terminal recording showing the component-first reconstruction workflow across palette extraction, foreground judge scoring, visual comparisons, and final SVG inspection](assets/demo.gif)

In the recording, each iteration extracts or checks palette colors, scores the current SVG with `judge --foreground`, views the side-by-side comparison card before editing one named component, and ends with `inspect` confirming a clean, vector-only result.

## Install the agent workflow skill

Write the embedded agent skill into your working repository so coding agents follow the component-first rules automatically:

```sh
agent-svgtools skill > SKILL.md
```

## Extract the target palette and plan components

1. Inspect the reference image directly and extract its dominant colors:

```sh
agent-svgtools colors reference.png --max-colors 12
```

2. Separate intentional design colors from antialiased edge blends and choose a small normalized six-digit hex palette before drawing.
3. Map the artwork back-to-front into semantic components (silhouette, major parts, details), choosing primitives (`rect`, `circle`, `ellipse`, `polygon`) where they fit and `path` only for curved or irregular contours.
4. Author a complete first-pass `candidate.svg` whose `viewBox` matches the reference aspect ratio, naming each meaningful component or enclosing group with an `id`.

## Audit structure and safety before scoring

Run `inspect` on `candidate.svg` to verify vector integrity, complexity, naming, and palette discipline:

```sh
agent-svgtools inspect candidate.svg
```

Confirm `safety.vector_only` is `true` (no `<image>`, `<script>`, `<foreignObject>`, `on*` handlers, external references, or `data:` payloads), remove accidental near-duplicate colors, and keep normal flat-illustration complexity concise before investing in visual refinement.

## Render and judge with visual artifacts

Rasterize the candidate and compare it against the reference with `--foreground` (for transparent artwork) and explicit artifact paths:

```sh
agent-svgtools render candidate.svg rendered.png
agent-svgtools judge reference.png candidate.svg --foreground --grid \
  --side-by-side side-by-side.png \
  --diff-image diff.png \
  --blend blend.png
```

![Three comparison artifacts produced by agent-svgtools judge: side-by-side panels, a yellow-to-red diff heatmap with coordinate gridlines, and a 50 percent onion-skin blend](assets/workflow-artifacts.png)

Use each artifact for a specific question (artifacts are written only to paths you pass):

- **`--side-by-side`:** check component identity, proportions, palette accuracy, and layer order at a glance.
- **`--diff-image` with `--grid`:** locate the hottest disagreement areas in reference pixel coordinates alongside the ranked `regions` list.
- **`--blend`:** spot subtle silhouette offsets or edge ghosting between the reference and rendered SVG.

Omit `--foreground` only when the full opaque background is intentionally part of both images (see [How scoring works](scoring.md#canvas-scope-vs-foreground-scope)).

## Revise one named defect at a time

1. Pick the largest visible defect (prioritizing canvas placement, primary silhouette, large attached shapes, internal negative space, then small accents).
2. Edit only the responsible SVG component, then re-run `inspect` and `judge`.
3. Keep the edit only when the visual artifacts improve without unwarranted path complexity.
4. Stop once major visible defects are resolved and `inspect` reports a clean, editable structure.

## Use diagnostic crops or tracing only when needed

- **Focused region crop:** if one localized defect remains ambiguous after a measured revision, crop the same rectangle from `reference.png` and `rendered.png` and score the crop directly with `compare`:

```sh
agent-svgtools compare reference-region.png rendered-region.png --foreground \
  --side-by-side region-side-by-side.png --diff-image region-diff.png
```

- **Disposable tracing:** run `trace` only when a task explicitly permits automatic tracing, and keep it as a temporary diagnostic (for example on an isolated silhouette crop). Do not promote, simplify, or copy traced paths into the final SVG:

```sh
agent-svgtools trace reference-region.png diagnostic-trace.svg
```

## Verify before handoff

Render `candidate.svg` at target size and at a larger scale (for example `--width 1000`), re-run `judge` without `--grid` to inspect clean final artifacts, and run `agent-svgtools inspect candidate.svg` to report the final structure, naming, palette, and safety counts alongside the foreground score. See [Command reference](commands.md) for every flag and report field.
