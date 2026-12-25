# Documentation captures

This folder holds the reproducible script and VHS tape that generate the published documentation screenshots and recordings under `docs/user/assets/` from the downloadable tutorial samples under `docs/user/examples/`.

## Assets produced

- `docs/user/assets/tutorial-first-pass-side-by-side.png` — gridded side-by-side comparison of `owl.png` and `first-pass.svg`.
- `docs/user/assets/tutorial-first-pass-diff.png` — gridded diff heatmap of `owl.png` and `first-pass.svg`.
- `docs/user/assets/tutorial-final-side-by-side.png` — ungridded side-by-side comparison of `owl.png` and `final.svg`.
- `docs/user/assets/workflow-artifacts.png` — three-panel visual comparison showing `--side-by-side`, `--diff-image --grid`, and `--blend` output together.
- `docs/user/assets/ci-gate.gif` — animated terminal recording of `agent-svgtools judge --threshold` passing (exit `0`) and failing (exit `2`) with TOON and JSON output.
- `docs/user/assets/ci-gate.png` — still terminal capture of the completed CI gate session.

## Reproduce

Run from anywhere inside the repository checkout (requires `cargo`, ImageMagick `magick`, `vhs`, and `gifsicle`):

```sh
./demo/docs-captures/build-captures.sh
```
