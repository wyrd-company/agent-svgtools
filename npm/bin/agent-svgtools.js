#!/usr/bin/env node
// Launcher shim: resolve the platform-specific optionalDependency package from
// this package's own directory, exec its native binary, and forward argv,
// stdio, and the exit code (preserving the agent-svgtools 0/1/2 contract).

"use strict";

const path = require("path");
const fs = require("fs");
const { spawnSync } = require("child_process");

const PLATFORMS = {
  "darwin/arm64": {
    pkg: "@wyrd-company/agent-svgtools-darwin-arm64",
    bin: "bin/agent-svgtools",
  },
  "darwin/x64": {
    pkg: "@wyrd-company/agent-svgtools-darwin-x64",
    bin: "bin/agent-svgtools",
  },
  "linux/arm64": {
    pkg: "@wyrd-company/agent-svgtools-linux-arm64",
    bin: "bin/agent-svgtools",
  },
  "linux/x64": {
    pkg: "@wyrd-company/agent-svgtools-linux-x64",
    bin: "bin/agent-svgtools",
  },
  "win32/x64": {
    pkg: "@wyrd-company/agent-svgtools-win32-x64",
    bin: "bin/agent-svgtools.exe",
  },
};

function resolveBinary(platform = process.platform, arch = process.arch, searchDir = __dirname) {
  const key = `${platform}/${arch}`;
  const target = PLATFORMS[key];
  if (!target) {
    throw new Error(
      `unsupported platform ${key}. Build from source with \`cargo install agent-svgtools\`.`
    );
  }

  let realDir;
  try {
    realDir = fs.realpathSync(searchDir);
  } catch {
    realDir = searchDir;
  }

  let pkgJsonPath;
  try {
    pkgJsonPath = require.resolve(`${target.pkg}/package.json`, {
      paths: [realDir],
    });
  } catch {
    throw new Error(
      `platform package ${target.pkg} is not installed. Reinstall @wyrd-company/agent-svgtools with optional dependencies enabled, or run \`cargo install agent-svgtools\`.`
    );
  }

  const binPath = path.join(path.dirname(pkgJsonPath), target.bin);
  if (!fs.existsSync(binPath)) {
    throw new Error(
      `native binary not found in ${target.pkg} (${binPath}). Reinstall @wyrd-company/agent-svgtools or run \`cargo install agent-svgtools\`.`
    );
  }

  return binPath;
}

if (require.main === module) {
  let binPath;
  try {
    binPath = resolveBinary();
  } catch (err) {
    console.error(`agent-svgtools: ${err.message}`);
    process.exit(1);
  }

  const result = spawnSync(binPath, process.argv.slice(2), { stdio: "inherit" });
  if (result.error) {
    console.error(`agent-svgtools: ${result.error.message}`);
    process.exit(1);
  }
  if (result.signal) {
    process.kill(process.pid, result.signal);
  }
  process.exit(result.status === null ? 1 : result.status);
}

module.exports = { PLATFORMS, resolveBinary };
