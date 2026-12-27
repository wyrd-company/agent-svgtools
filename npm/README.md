# @wyrd-company/agent-svgtools

npm wrapper for [`agent-svgtools`](https://github.com/wyrd-company/agent-svgtools), a
machine-first CLI that closes the feedback loop for AI agents authoring SVGs
from raster references.

```bash
npx @wyrd-company/agent-svgtools judge logo.png candidate.svg
# or install it
npm install --global @wyrd-company/agent-svgtools
```

Prebuilt native binaries are distributed as platform-specific optional
dependencies with no postinstall scripts, so installation works out of the box
with `npm` and `pnpm`. No native toolchain is required.

Supported: macOS (arm64/x64), Linux (x64/arm64, musl static), Windows (x64).

See the [main README](https://github.com/wyrd-company/agent-svgtools) and run
`agent-svgtools skill` for the full agent workflow guide.

Licensed MIT.
