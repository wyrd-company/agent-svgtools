---
title: Automate visual checks in CI
order: 6
product: agent-svgtools
---

Use this guide to enforce visual similarity gates in CI pipelines or shell scripts with `--threshold`, structured JSON/JSONL output, and raster-to-raster comparison. The commands below run directly against the downloadable tutorial samples ([owl.png](examples/owl.png) and [final.svg](examples/final.svg)); substitute your own reference and candidate paths in your repository. For all accepted flags and exit codes, see [Command reference](commands.md).

![Animated terminal recording running agent-svgtools judge with --threshold 65 exiting 0 in TOON format, then --threshold 80 --format json exiting 2](assets/ci-gate.gif)

The recording runs two consecutive threshold checks against `owl.png` and `final.svg`: the first passes `--threshold 65` with exit code `0`, and the second fails `--threshold 80` with exit code `2` while printing compact JSON on stdout.

## Gate an SVG against a score threshold

Pass `--threshold <0-100>` to `judge` to compare the `combined` score against a minimum floor:

```sh
agent-svgtools judge owl.png final.svg --foreground --threshold 65
```

- When `scores.combined >= threshold`, `agent-svgtools` prints the report with `threshold.passed: true` and exits with code `0`.
- When `scores.combined < threshold`, `agent-svgtools` prints the full report with `threshold.passed: false` and exits with code `2`.
- On missing files, unreadable images, or invalid SVG XML, `agent-svgtools` prints an error to stderr and exits with code `1`.

Always pass the same scope (`--foreground` or default `canvas`) that you used when establishing your threshold (see [How scoring works](scoring.md#canvas-scope-vs-foreground-scope)).

## Parse results as JSON or JSONL

Pass `--format json` (optionally with `--pretty`) when a script or CI step reads fields with `jq` or a JSON parser:

```sh
agent-svgtools judge owl.png final.svg --foreground --threshold 80 --format json
```

```json
{"reference":{"path":"owl.png","width":500,"height":500},"candidate":"final.svg","rendered":{"width":500,"height":500},"scores":{"scope":"foreground","pixel_match":83.46,"ssim":55.72,"combined":69.59},"warnings":[],"regions":[{"x":62,"y":0,"width":372,"height":500,"error":14.84}],"threshold":{"value":80.0,"passed":false}}
```

![Terminal screenshot showing agent-svgtools judge passing a foreground threshold of 65 with exit code 0 in TOON format, followed by failing a threshold of 80 with exit code 2 in JSON format](assets/ci-gate.png)

In the terminal output above, the first run clears `--threshold 65` (`combined: 69.59`, `passed: true`, exit `0`), while the second run falls below `--threshold 80` (`"passed":false`, exit `2`) and emits compact JSON on stdout.

Use `--format jsonl` when streaming line-by-line records: `judge`, `compare`, and `colors` emit one summary header object first, followed by one JSON object per region or color.

## Compare two raster images directly

When a browser or separate renderer already produced a raster PNG (here created by rendering `final.svg` to `final.png`), run `compare` with the same `--foreground`, `--threshold`, `--format`, and artifact flags:

```sh
agent-svgtools render final.svg final.png
agent-svgtools compare owl.png final.png --foreground --format jsonl
```

```json
{"type":"compare","image_a":"owl.png","image_b":"final.png","dimensions":{"width":500,"height":500},"scores":{"scope":"foreground","pixel_match":83.46,"ssim":55.72,"combined":69.59},"warnings":[],"region_count":1}
{"x":62,"y":0,"width":372,"height":500,"error":14.84,"type":"region"}
```

If the second image has different dimensions from the first image, `compare` resizes the second image to match the first and records a message in `warnings`.

## Verify a gate works

Run your threshold command once with a threshold below the current `combined` score (confirming exit `0`) and once with a threshold above it (confirming exit `2` and `"passed":false`). To keep CI logs actionable on failure, add `--diff-image` or `--side-by-side` and upload the generated PNG as a build artifact.
