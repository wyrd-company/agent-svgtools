---
title: Getting started
order: 2
product: agent-svgtools
---

In this tutorial we download a sample raster owl and two SVG revisions, inspect the SVG structure and palette, render a candidate to PNG, score both revisions against the reference image, and read the visual comparison artifacts that show where to improve. It takes about five minutes.

Before we start, install `agent-svgtools` ([Installation](install.md)) and confirm that `agent-svgtools --version` runs in your terminal.

![Animated terminal recording of the owl reconstruction workflow showing colors, foreground judge scores across revisions, comparison cards, and a final inspect audit](assets/demo.gif)

The recording above previews the full owl reconstruction loop (`colors`, `judge --foreground` across revisions, visual comparison cards, and `inspect`). Below, we run the core steps ourselves on the same owl reference and SVG files.

## Download the sample files

First we create a working directory and download the three sample files into it:

- [owl.png](examples/owl.png) — 500×500 transparent raster reference image
- [first-pass.svg](examples/first-pass.svg) — initial semantic SVG reconstruction
- [final.svg](examples/final.svg) — revised SVG with a feathered crown and wider wing silhouettes

```sh
mkdir svgtools-tutorial && cd svgtools-tutorial
```

Place `owl.png`, `first-pass.svg`, and `final.svg` in `svgtools-tutorial/` before running the commands below.

## Extract the reference palette

Now we ask `agent-svgtools` for up to 12 dominant colors from `owl.png`:

```sh
agent-svgtools colors owl.png --max-colors 12
```

```toon
image: owl.png
colors[12]:
  - hex: "#fefefe"
    rgb[3]: 254,254,254
    coverage: 57.21
    location:
      x: 241
      y: 0
  - hex: "#7a4e40"
    rgb[3]: 122,78,64
    coverage: 12.14
    location:
      x: 207
      y: 5
  - hex: "#d56916"
    rgb[3]: 213,105,22
    coverage: 6.66
    location:
      x: 104
      y: 227
...
```

Notice that `colors` composites transparent pixels over white before clustering, so `#fefefe` covers `57.21%` of the frame (mostly the transparent background), followed by the owl's brown body (`#7a4e40`), orange wings (`#d56916`), black outlines (`#000000`), and grays (`#b0b0b0`, `#dcdbd3`). Each entry also gives a sample `(x, y)` pixel coordinate so we can verify where that color appears.

## Audit the first-pass SVG structure

Before scoring pixels, we check whether `first-pass.svg` is clean, named, and vector-only:

```sh
agent-svgtools inspect first-pass.svg
```

```toon
svg: first-pass.svg
view_box: 0 0 500 500
width: "500"
height: "500"
structure:
  authored_graphics: 29
  authored_paths: 21
  path_commands: 154
  groups: 6
  reusable_definitions: 0
naming:
  named_components: 35
  ids[35]: beak,beak-shadow,belly,belly-feathers,belly-shadow,body,brow-feathers,eyes,facial-discs,feet,left-brow-feathers,left-disc-shadow,left-eye-highlight,left-eye-patch,left-eye-ring,left-facial-disc,left-inner-toe,left-iris,left-middle-toe,left-outer-toe,left-wing,left-wing-shadow,right-brow-feathers,right-disc-shadow,right-eye-highlight,right-eye-patch,right-eye-ring,right-facial-disc,right-inner-toe,right-iris,right-middle-toe,right-outer-toe,right-wing,right-wing-shadow,wings
palette:
  count: 12
  colors[12]: "#000000","#7a4e40","#934810","#9b9474","#b07a2e","#b0b0b0","#d49c22","#d56916","#dcdbd3","#f96a00","#feb142","#fefefe"
safety:
  vector_only: true
  prohibited_tags: []
  scripted_attributes: []
  external_references: []
  embedded_data: false
```

We see a `0 0 500 500` `viewBox` matching the 500×500 reference, 29 authored graphics across 6 semantic groups, 35 named components, 12 palette colors, and `vector_only: true` with no prohibited tags, scripts, external references, or embedded data URLs.

## Render the candidate to PNG

Now we rasterize `first-pass.svg` to verify how it renders on its own:

```sh
agent-svgtools render first-pass.svg rendered.png
```

```toon
input: first-pass.svg
output: rendered.png
width: 500
height: 500
```

`render` writes `rendered.png` at the SVG's intrinsic 500×500 size with a transparent background.

## Judge the first pass and inspect the artifacts

Now we score `first-pass.svg` against `owl.png` using `--foreground` (so shared transparent canvas does not inflate the score; see [How scoring works](scoring.md)) and ask for all three visual artifacts with a coordinate grid:

```sh
agent-svgtools judge owl.png first-pass.svg --foreground --grid \
  --side-by-side first-pass-side-by-side.png \
  --diff-image first-pass-diff.png \
  --blend first-pass-blend.png
```

```toon
reference:
  path: owl.png
  width: 500
  height: 500
candidate: first-pass.svg
rendered:
  width: 500
  height: 500
scores:
  scope: foreground
  pixel_match: 80.9
  ssim: 52.37
  combined: 66.63
warnings: []
regions[1]{x,y,width,height,error}:
  62,0,372,500,16.32
artifacts:
  diff_image: first-pass-diff.png
  side_by_side: first-pass-side-by-side.png
  blend: first-pass-blend.png
```

We get a foreground `pixel_match` of `80.9`, `ssim` of `52.37`, and `combined` score of `66.63`, with `warnings: []` (confirming matching aspect ratios) and one error region spanning `(62, 0)` to `372×500`.

Open `first-pass-side-by-side.png` and `first-pass-diff.png` to recognize what those numbers look like visually:

![Gridded side-by-side comparison of owl.png on the left and the rendered first-pass.svg on the right, showing a smoother round head dome and narrower wings in the first pass](assets/tutorial-first-pass-side-by-side.png)

In `first-pass-side-by-side.png`, the left panel shows the reference (`owl.png`) and the right panel shows the rendered SVG (`first-pass.svg`), each overlaid with magenta pixel-coordinate gridlines every 50 pixels. Notice that the overall owl identity and palette match, while the rendered head crown is a smooth dome instead of feathered tufts and both wings sit higher and narrower than the reference.

![Diff heatmap with magenta coordinate gridlines showing yellow and red disagreement bands along the owl crown, wing edges, and facial contours](assets/tutorial-first-pass-diff.png)

In `first-pass-diff.png`, the reference appears in faded grayscale and yellow-to-red bands highlight per-pixel disagreement along the crown (`y` near `0–60`), outer wing silhouettes (`x` near `50–150` and `350–450`), and facial discs. `first-pass-blend.png` overlays both images at 50% opacity so contour shifts stand out as ghosting.

## Compare the revised SVG

Now we judge `final.svg` (which replaces the smooth dome with a feathered crown and widens and lowers both wings) without `--grid` to inspect clean final visuals:

```sh
agent-svgtools judge owl.png final.svg --foreground \
  --side-by-side final-side-by-side.png
```

```toon
reference:
  path: owl.png
  width: 500
  height: 500
candidate: final.svg
rendered:
  width: 500
  height: 500
scores:
  scope: foreground
  pixel_match: 83.46
  ssim: 55.72
  combined: 69.59
warnings: []
regions[1]{x,y,width,height,error}:
  62,0,372,500,14.84
artifacts:
  side_by_side: final-side-by-side.png
```

The foreground `combined` score rose from `66.63` to `69.59` (`pixel_match` `83.46`, `ssim` `55.72`), and the mean region error dropped from `16.32` to `14.84`.

![Clean side-by-side comparison of owl.png on the left and rendered final.svg on the right without a grid, showing the feathered crown and wider wing silhouettes](assets/tutorial-final-side-by-side.png)

In `final-side-by-side.png`, the feathered crown and fuller wings align much closer to the reference while keeping clean vector lines.

Finally, we re-run `inspect` on `final.svg` to confirm the revisions kept the SVG concise and vector-only:

```sh
agent-svgtools inspect final.svg
```

```toon
svg: final.svg
view_box: 0 0 500 500
width: "500"
height: "500"
structure:
  authored_graphics: 30
  authored_paths: 22
  path_commands: 173
  groups: 7
  reusable_definitions: 0
naming:
  named_components: 37
  ids[37]: beak,beak-shadow,belly,belly-feathers,belly-shadow,body,body-fill,body-lower-outline,brow-feathers,eyes,facial-discs,feet,left-brow-feathers,left-disc-shadow,left-eye-highlight,left-eye-patch,left-eye-ring,left-facial-disc,left-inner-toe,left-iris,left-middle-toe,left-outer-toe,left-wing,left-wing-shadow,right-brow-feathers,right-disc-shadow,right-eye-highlight,right-eye-patch,right-eye-ring,right-facial-disc,right-inner-toe,right-iris,right-middle-toe,right-outer-toe,right-wing,right-wing-shadow,wings
palette:
  count: 12
  colors[12]: "#000000","#7a4e40","#934810","#9b9474","#b07a2e","#b0b0b0","#d49c22","#d56916","#dcdbd3","#f96a00","#feb142","#fefefe"
safety:
  vector_only: true
  prohibited_tags: []
  scripted_attributes: []
  external_references: []
  embedded_data: false
```

`final.svg` adds only 1 graphic and 19 path commands while keeping 12 colors and `vector_only: true`.

## What we built and where to go next

We extracted a target palette, audited two SVG revisions for structural integrity, rendered a PNG, compared visual artifacts, and verified measurable improvement with `judge --foreground`.

- Learn the full agent reconstruction loop in [Run the reconstruction workflow](usage.md).
- Set up `--threshold` gates and JSON/JSONL automation in [Automate visual checks in CI](automate-visual-checks.md).
- Understand how `pixel_match`, `ssim`, foreground scope, and error regions work in [How scoring works](scoring.md).
- Look up every command, flag, default, and output field in [Command reference](commands.md#agent-svgtools-judge).
