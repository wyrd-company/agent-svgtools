---
agent-svgtools: patch
agent-svgtools-docs: patch
---

Update SVG rendering to resvg 0.50 for corrected inherited colors, filters, and fractional patterns, and apply stylesheet rules across XML comments.

The renderer lowers its SVG tree nesting limit to 256 levels, including elements reached through `<use>`. Some previously accepted SVGs now return a parse error.
