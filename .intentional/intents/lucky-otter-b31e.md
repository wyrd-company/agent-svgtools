---
agent-svgtools: patch
agent-svgtools-docs: patch
---

Update SVG rendering to resvg 0.50 for corrected inherited colors, filters, and fractional patterns, and apply stylesheet rules across XML comments.

Very deeply nested SVGs return a parse error before they can exhaust the Windows stack.
