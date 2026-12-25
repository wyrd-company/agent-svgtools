---
title: Installation
order: 3
product: agent-svgtools
install: true
relationships:
  references: README
---

Install a prebuilt release binary with Homebrew or GitHub Releases, build from source with Cargo, or run without installing via `npx`.

## Homebrew

On macOS or Linux, install directly from the tap:

```sh
brew install wyrd-company/tools/agent-svgtools
```

Or tap once and install by name:

```sh
brew tap wyrd-company/tools
brew install agent-svgtools
```

## Build and install with Cargo

Building from source requires Rust 1.89 or newer. Install the latest published release from crates.io:

```sh
cargo install agent-svgtools
```

Or install the latest source from the repository:

```sh
cargo install --git https://github.com/wyrd-company/agent-svgtools.git
```

To build from a local checkout:

```sh
git clone https://github.com/wyrd-company/agent-svgtools.git
cd agent-svgtools
cargo build --release
```

Cargo writes the compiled binary to `target/release/agent-svgtools`.

## Run with npx

The `@wyrd-company/agent-svgtools` npm package downloads the release binary for your platform and runs it. Node.js 16 or newer is required:

```sh
npx @wyrd-company/agent-svgtools --help
```

## Prebuilt release binaries

Each [GitHub release](https://github.com/wyrd-company/agent-svgtools/releases) provides archives and adjacent `.sha256` checksum files for these targets:

| Platform | Target triple | Archive |
| --- | --- | --- |
| macOS (Apple Silicon) | `aarch64-apple-darwin` | `.tar.gz` |
| macOS (Intel) | `x86_64-apple-darwin` | `.tar.gz` |
| Linux x64 | `x86_64-unknown-linux-musl` | `.tar.gz` |
| Linux arm64 | `aarch64-unknown-linux-musl` | `.tar.gz` |
| Windows x64 | `x86_64-pc-windows-msvc` | `.zip` |

The Linux archives ship musl static binaries. Verify an archive against its `.sha256` file before unpacking it onto your `PATH`.

## Verify the install

Confirm the binary is on your `PATH` and prints its version and command list:

```sh
agent-svgtools --version
agent-svgtools --help
```

Once both commands succeed, follow [Getting started](getting-started.md) to run your first reconstruction check, or browse every subcommand in [Command reference](commands.md).
