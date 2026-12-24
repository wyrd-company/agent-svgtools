# Contributing

## Development

```bash
cargo test                                      # unit + integration + e2e tests
cargo fmt --all --check
cargo clippy --all-targets -- -D warnings
cargo run -- judge ref.png candidate.svg        # run locally
```

The crate is organized as focused subsystems (`render`, `compare`, `palette`,
`tracing`, `artifacts`, `output`, `skill`) with one module per CLI subcommand
under `commands/`.

Architectural decisions that matter for a change are recorded as MADR blocks in
the commit message for that change.

## Brand

[`DESIGN.md`](DESIGN.md) is the design system for the logo, favicons and social
images in `docs/user/assets/`. Their source is [`demo/logo/`](demo/logo/):
`gen.mjs` draws the owl and `assets.mjs` builds the assets from it. Do not edit
the files in `docs/user/assets/` by hand. Rebuild them, PNGs and `favicon.ico`
included:

```bash
demo/logo/build.sh v1
```

To revise the owl, edit `gen.mjs` and build the next version, for example
`demo/logo/build.sh v2`; see [`demo/logo/README.md`](demo/logo/README.md).

The build needs node, agent-svgtools and ImageMagick. The social images set
their text in Geist and Geist Mono, so install both before you build. Validate a
change to `DESIGN.md` with `npx @google/design.md lint DESIGN.md`.

## Releasing

[Intentional](https://wyrd.foo/docs/intentional/) is the only mechanism for
versions and releases. Do not edit the version in `Cargo.toml` or
`npm/package.json`, edit `CHANGELOG.md`, or create release tags by hand. The
configuration lives in `.intentional/config.yml`: the code unit
`agent-svgtools`, projected onto `Cargo.toml`, `npm/package.json` and
`docs/user/docs.yml` and tagged with bare SemVer (no `v` prefix, e.g. `1.2.3`),
and the docs unit `agent-svgtools-docs` (see [Public docs](#public-docs)).

1. **Intent.** Every pull request with a user-facing change adds an intent:

   ```bash
   intentional add --release-unit agent-svgtools:patch \
     --message "Describe the user-visible outcome."
   ```

   Use `major`, `minor`, or `patch`; before 1.0 the configured compatibility
   mapping applies. Commit the intent with the change.
2. **Status.** `intentional status` shows pending intents and the next version;
   `intentional check` validates configuration, intents, and tag history.
3. **Release.** After `ci` succeeds on `main`, the Intentional Release chain consumes pending intents, updates the changelog and versions, and tags the release. It builds and smoke tests the archives before publishing to GitHub Releases, crates.io, npm, and the Homebrew tap.

The release plan lives in `.github/intentional/plan.json`. The [Intentional Release adoption guide](https://intentional.foo/docs/release/adopt/) covers updating the Toha template and setting up trusted publishing. Pull requests rehearse the binary builds and smoke tests.

## Public docs

The public docs are `docs/user/`: `docs.yml` and the Markdown pages, each with
`product: agent-svgtools` in its front matter. Everything under `docs/user/` is
published to [wyrd.foo](https://wyrd.foo/tools/agent-svgtools/); other `docs/`
folders are private. Validate a change from a wyrd.foo checkout:

```bash
node publisher/cli.ts validate <path to this checkout> --owner wyrd-company/agent-svgtools
```

Docs release on their own through the `agent-svgtools-docs` release unit
(`docs/user`, tagged `agent-svgtools-docs@{version}`), so a docs-only change adds
an intent for that unit:

```bash
intentional add --release-unit agent-svgtools-docs:patch \
  --message "Describe the docs change."
```

Intentional writes `version` and `docs-version` into `docs/user/docs.yml`. The release chain calls `Publish docs` for product and docs releases. You can also run `Publish docs` manually for an existing tag or commit.
