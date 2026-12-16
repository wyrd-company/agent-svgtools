---
title: Command reference
order: 4
product: agent-svgtools
relationships:
  references: README
---

| Command | Purpose |
| --- | --- |
| `judge <reference> <candidate.svg>` | Render an SVG at the reference resolution and report pixel match, structural similarity (SSIM), a combined score, and ranked error regions. |
| `compare <image-a> <image-b>` | Run the same comparison engine on two raster images. |
| `render <candidate.svg> <output.png>` | Rasterize an SVG, with optional width, height, scale, and background controls. |
| `colors <image>` | Report dominant colors with coverage and sample locations. |
| `inspect <candidate.svg>` | Audit viewBox, authored graphics, paths and commands, groups, reusable definitions, named components, authored colors, and vector safety. |
| `trace <image> [output.svg]` | Produce disposable vtracer diagnostic geometry; it is not semantic final geometry. |
| `skill` | Print the complete agent-facing reconstruction skill as Markdown. |

`judge` and `compare` accept `--foreground`, `--diff-image`,
`--side-by-side`, `--blend`, `--grid`, `--threshold <0-100>`, `--block`, and
`--max-regions`. Artifact files are written only to paths explicitly supplied
by the caller.

`render` and `judge` use resvg 0.50. Inherited `currentColor`, SVG filters, fractional pattern tiles, and some text can render differently from earlier versions. Empty SVG groups no longer expand their parent's bounding box, which can change the area affected by filters, clip paths, and masks. `judge` scores the resulting pixels, so the same SVG and reference image can produce different scores after the upgrade.

CSS rules after XML comments in `<style>` elements are applied. The renderer ignores clip, mask, pattern, marker, and filter references that would close a cycle. The renderer limits SVG tree nesting to 256 levels, down from 1,024 for nested groups. Expanded `<use>` references count toward the limit. Some SVGs that previously rendered now return `failed to parse SVG`. For example, a rectangle inside 255 nested `<g>` elements renders, while 256 nested groups exceed the limit.

`inspect`, `render`, and `judge` require well-formed XML and limit each element to 65,535 attributes. They reject repeated default namespace declarations on the same element, processing instructions with the reserved target `xml` in any letter case, and invalid numeric character references. `inspect` also rejects DTD entity declarations. For `render` and `judge`, a general entity reference must resolve to a general entity, such as a predefined entity or one declared in the DTD. When parsing fails, the command exits with code `1`, prints `failed to parse SVG` to stderr, and emits no report.

`trace` uses vtracer 1.0. Cutout layers now share fitted boundaries. Path geometry and summary counts can differ from earlier versions. Polygon and spline fitting can omit single-pixel marks that `--curve pixel` retains.

## Output conventions

- TOON is the default output format.
- `--format json`, `--format jsonl`, and `--pretty` are available globally and
  on subcommands.
- JSONL emits a header record followed by one record per list item where a
  command has list output.
- Exit code `0` means success, `1` means a usage, I/O, or parsing failure, and `2` means a `judge` or `compare` threshold was not met.

Run `agent-svgtools <command> --help` for all arguments and exact wording.
