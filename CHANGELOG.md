# Changelog

## 0.2.4

### Fixes

- Distribute prebuilt npm binaries as platform-specific optional dependencies so installation works with pnpm and npm without postinstall scripts.

## 0.2.3

### Fixes

- Complete --help descriptions for trace coloring modes and max-regions default.

## 0.2.2

### Features

- Default TOON output follows TOON spec v4.4. Empty arrays print as `key: []` instead of `key[0]:`, and strings that start with `#`, such as hex colours, are quoted. A decoder for an earlier TOON spec cannot read the new output.

### Fixes

- Update trace to vtracer 1.0 for shared cutout boundaries and revised path fitting. Trace summaries count the paths and fill colors emitted in the SVG.
- Install agent-svgtools from npm on Windows when Git Bash is on PATH.
- SVG parsing rejects repeated default namespace declarations, reserved XML processing instructions, invalid character references, and elements with more than 65,535 attributes. Rendering also rejects general references to parameter entities.
- Render SVG colors written with CSS hwb() syntax and decode lossless WebP references with a width or height of 16,384 pixels.
- Building from source now requires Rust 1.89 or later. SVG rendering uses resvg 0.51, which changes the rendering of some filters, clips, markers, dashed paths, and text.
- Update SVG rendering to resvg 0.50 for corrected inherited colors, filters, and fractional patterns, and apply stylesheet rules across XML comments.
  
  The renderer lowers its SVG tree nesting limit to 256 levels, including elements reached through `<use>`. Some previously accepted SVGs now return a parse error.
- Manage versions, changelog entries, and release tags with Intentional.
- Add a command reference, score-reading guidance, text handling, and warning signs for unsuitable images to the agent skill.
- Run the Windows release executable without installing the Microsoft Visual C++ Redistributable.
- Inspect ignores SVG attribute names in other namespaces and prefers href over xlink:href.

## 0.2.1

### Fixes

- Publish the npm package under the `@wyrd-company` scope. Run it with
  `npx @wyrd-company/agent-svgtools` or install it with
  `npm install --global @wyrd-company/agent-svgtools`.

## 0.2.0

### Breaking

- Building from source now requires Rust 1.88 or later.

### Features

- Add the `inspect` command. It audits an SVG's structure, authored palette,
  component naming, and external-resource safety without rendering it.
- Add the `--foreground` option to `compare` and `judge`. It scores only pixels
  that are not transparent in both images, so shared empty canvas no longer
  raises the score. Reports now include a `score_scope` field with the value
  `canvas` or `foreground`.
- Replace the embedded agent skill with a component-first SVG reconstruction
  workflow. `agent-svgtools skill` prints it.
- Publish the crate to crates.io.

## 0.1.0

### Features

- Initial release. Render an SVG candidate and score it against a raster
  reference with `judge`, using pixel match, SSIM, a combined score, and ranked
  error regions.
- Add the `render`, `trace`, `colors`, and `compare` commands, and the `skill`
  command that prints the agent-facing workflow guide.
- Write diff heatmaps, side-by-side panels, onion-skin blends, and coordinate
  grids for vision models.
- Print results as TOON by default, or as JSON or JSONL.
- Attach prebuilt binaries for macOS, Linux, and Windows to the GitHub release.
