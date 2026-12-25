---
title: How scoring works
order: 5
product: agent-svgtools
relationships:
  references: agent-svgtools-comparison-engine
---

Every `judge` and `compare` run computes three headline metrics and a ranked list of localized error regions. Both commands run the same comparison engine: `judge` first rasterizes the candidate SVG at the reference image's exact dimensions, while `compare` compares two raster images directly (resizing `image_b` to `image_a` when their dimensions differ).

## Headline metrics

- **`pixel_match`** (`0` to `100`) is the mean per-channel RGB agreement (`100 * (1 - MAE / 255)`) after compositing both images over opaque white. Identical images score `100`; pure black against pure white scores `0`. In foreground scope, RGB agreement is restricted to foreground pixels and multiplied by alpha agreement (`rgb * alpha / 100`).
- **`ssim`** (`0` to `100`) is an in-house mean Structural Similarity Index Measure (Wang et al., 2004) over an 11-tap separable Gaussian window (`sigma = 1.5`) on Rec. 601 luma, clamped to `0..=1` and scaled to `0..=100`. In foreground scope, luma SSIM over the foreground mask is multiplied by alpha-plane SSIM (`luma * alpha / 100`).
- **`combined`** (`0` to `100`) is the equally weighted mean of `pixel_match` and `ssim` (`0.5 * pixel_match + 0.5 * ssim`). This is the value checked by `--threshold`.

All reported scores and region error values are rounded to two decimal places.

## Canvas scope vs. foreground scope

- **`canvas` (default)** evaluates every pixel in the frame after compositing over white. Use canvas scope when the full background is intentionally part of both images or when checking against an existing canvas-scoped threshold.
- **`foreground` (`--foreground`)** evaluates only the union of pixels whose alpha is non-zero in either image and multiplies both `pixel_match` and `ssim` by alpha agreement.

For transparent icons and illustrations, `foreground` is usually the accurate signal: large areas of shared transparent canvas cannot inflate similarity, and adding an opaque white background behind a transparent artwork is penalized instead of matching the composited white canvas. Compare scores only when both runs use the same `scope`.

## Ranked error regions

To show *where* two images disagree, the engine divides the frame into a grid of square blocks, measures mean per-channel RGB error (`0` to `100`) for each block, and flood-fills 4-connected blocks whose error is at least `2.0` into bounding boxes in reference-image pixel coordinates. Boxes are ranked descending by total error contribution (`error * width * height`).

- By default, block size is `clamp(max(width, height) / 16, 8, 64)` pixels and at most `8` regions are returned. Override them with `--block` and `--max-regions` (see [Command reference](commands.md#agent-svgtools-judge)).

## Interpreting the signals together

- **High `pixel_match`, lower `ssim`:** Colors are close, but edges or shapes are misaligned. Inspect a `--blend` or `--side-by-side` artifact for ghosting or offset contours.
- **Lower `pixel_match`, high `ssim`:** Shapes match closely, but fill colors or contrast are off. Re-run `colors` on the reference and compare against `inspect`'s palette.
- **One dominant region:** A single component is missing or misplaced. Fix that component before refining smaller details.
- **Many small regions along edges:** Antialiasing or stroke-width differences, which are usually lower priority than silhouette or proportion errors.
- **Dimension or aspect-ratio warnings:** `judge` stretches the SVG to match the reference dimensions and warns whenever the aspect ratios diverge by more than 1%. Fix the `viewBox` first so subsequent scores reflect real alignment.

## What numeric scores do not measure

Scores cannot tell whether an SVG has clean semantic naming, editable geometry, a disciplined palette, or safe vector-only content, and a high global score can still hide a noticeable local defect. Always combine `judge` scores with `inspect` and visual artifact review (see [Run the reconstruction workflow](usage.md)).
