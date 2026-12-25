# Changelog

## 0.1.2

### Features

- Bring published user documentation into compliance with the user documentation standard.

## 0.1.1

### Fixes

- SVG parsing rejects repeated default namespace declarations, reserved XML processing instructions, invalid character references, and elements with more than 65,535 attributes. Rendering also rejects general references to parameter entities.
- Building from source now requires Rust 1.89 or later. SVG rendering uses resvg 0.51, which changes the rendering of some filters, clips, markers, dashed paths, and text.
- Update SVG rendering to resvg 0.50 for corrected inherited colors, filters, and fractional patterns, and apply stylesheet rules across XML comments.
  
  The renderer lowers its SVG tree nesting limit to 256 levels, including elements reached through `<use>`. Some previously accepted SVGs now return a parse error.
- Add the agent-svgtools logo, favicons and social images, in light and dark forms, and a DESIGN.md that documents them.
