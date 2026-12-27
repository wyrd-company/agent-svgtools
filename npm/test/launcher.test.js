"use strict";

const assert = require("node:assert/strict");
const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");

const { PLATFORMS, resolveBinary } = require("../bin/agent-svgtools.js");

const LAUNCHER_SRC = path.resolve(__dirname, "..", "bin", "agent-svgtools.js");

function writeJson(filePath, value) {
  fs.mkdirSync(path.dirname(filePath), { recursive: true });
  fs.writeFileSync(filePath, `${JSON.stringify(value, null, 2)}\n`);
}

function makeFakeBinary(filePath, label) {
  fs.mkdirSync(path.dirname(filePath), { recursive: true });
  if (process.platform === "win32") {
    fs.writeFileSync(filePath, `@echo off\r\necho ${label} %*\r\n`);
  } else {
    fs.writeFileSync(filePath, `#!/bin/sh\necho "${label} $*"\n`);
    fs.chmodSync(filePath, 0o755);
  }
}

function createLauncherPackage(rootDir, version, optionalDependencies) {
  const pkgDir = path.join(rootDir, "@wyrd-company", "agent-svgtools");
  const binPath = path.join(pkgDir, "bin", "agent-svgtools.js");
  fs.mkdirSync(path.dirname(binPath), { recursive: true });
  fs.copyFileSync(LAUNCHER_SRC, binPath);
  fs.chmodSync(binPath, 0o755);
  writeJson(path.join(pkgDir, "package.json"), {
    name: "@wyrd-company/agent-svgtools",
    version,
    bin: { "agent-svgtools": "bin/agent-svgtools.js" },
    optionalDependencies,
  });
  return { pkgDir, binPath };
}

function createPlatformPackage(nodeModulesDir, pkgName, manifest, binRelPath, label) {
  const pkgDir = path.join(nodeModulesDir, ...pkgName.split("/"));
  writeJson(path.join(pkgDir, "package.json"), manifest);
  if (binRelPath) {
    makeFakeBinary(path.join(pkgDir, binRelPath), label);
  }
  return pkgDir;
}

function runLauncher(binPath, args = []) {
  const env = { ...process.env };
  delete env.NODE_PATH;
  return spawnSync(process.execPath, [binPath, ...args], {
    env,
    encoding: "utf8",
  });
}

function withTempDir(fn) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "agent-svgtools-launcher-test-"));
  try {
    return fn(dir);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

test("resolves and runs exact matching platform package in pnpm-style layout", () => {
  const currentKey = `${process.platform}/${process.arch}`;
  const target = PLATFORMS[currentKey];
  if (!target) {
    return;
  }

  withTempDir((tmp) => {
    const storeNodeModules = path.join(
      tmp,
      "node_modules",
      ".pnpm",
      "@wyrd-company+agent-svgtools@0.2.3",
      "node_modules"
    );
    const { binPath } = createLauncherPackage(storeNodeModules, "0.2.3", {
      [target.pkg]: "0.2.3",
    });
    createPlatformPackage(
      storeNodeModules,
      target.pkg,
      { name: target.pkg, version: "0.2.3" },
      target.bin,
      "ok-0.2.3"
    );

    const resolved = resolveBinary(process.platform, process.arch, path.dirname(binPath));
    assert.equal(
      fs.realpathSync(resolved),
      fs.realpathSync(path.join(storeNodeModules, ...target.pkg.split("/"), target.bin))
    );

    // On Windows a .cmd/.bat stub isn't directly executable as .exe, so only spawn on Unix.
    if (process.platform !== "win32") {
      const res = runLauncher(binPath, ["--version"]);
      assert.equal(res.status, 0, res.stderr);
      assert.match(res.stdout, /ok-0\.2\.3 --version/);
    }
  });
});

test("rejects older hoisted platform package in parent node_modules with nonzero exit", () => {
  const currentKey = `${process.platform}/${process.arch}`;
  const target = PLATFORMS[currentKey];
  if (!target) {
    return;
  }

  withTempDir((tmp) => {
    // Parent node_modules contains an older 0.2.2 copy of the platform package.
    const parentNodeModules = path.join(tmp, "node_modules");
    createPlatformPackage(
      parentNodeModules,
      target.pkg,
      { name: target.pkg, version: "0.2.2" },
      target.bin,
      "stale-0.2.2"
    );

    // Nested pnpm-style launcher at 0.2.3 has its exact sibling platform package missing.
    const storeNodeModules = path.join(
      parentNodeModules,
      ".pnpm",
      "@wyrd-company+agent-svgtools@0.2.3",
      "node_modules"
    );
    const { binPath } = createLauncherPackage(storeNodeModules, "0.2.3", {
      [target.pkg]: "0.2.3",
    });

    assert.throws(
      () => resolveBinary(process.platform, process.arch, path.dirname(binPath)),
      /expected .*@0\.2\.3/
    );

    const res = runLauncher(binPath, ["--version"]);
    assert.notEqual(res.status, 0, "expected nonzero exit when only older hoisted copy exists");
    assert.equal(res.stdout, "", "must not execute older hoisted binary");
    assert.match(res.stderr, /0\.2\.2/);
    assert.match(res.stderr, /0\.2\.3/);
  });
});

test("rejects platform package with mismatched manifest name", () => {
  const target = PLATFORMS["linux/x64"];

  withTempDir((tmp) => {
    const storeNodeModules = path.join(tmp, "node_modules");
    const { binPath } = createLauncherPackage(storeNodeModules, "0.2.3", {
      [target.pkg]: "0.2.3",
    });
    createPlatformPackage(
      storeNodeModules,
      target.pkg,
      { name: "@wyrd-company/other-package", version: "0.2.3" },
      target.bin,
      "wrong-name"
    );

    assert.throws(
      () => resolveBinary("linux", "x64", path.dirname(binPath)),
      /is @wyrd-company\/other-package@0\.2\.3, expected @wyrd-company\/agent-svgtools-linux-x64@0\.2\.3/
    );
  });
});

test("exits nonzero when platform package is completely missing", () => {
  const currentKey = `${process.platform}/${process.arch}`;
  const target = PLATFORMS[currentKey];
  if (!target) {
    return;
  }

  withTempDir((tmp) => {
    const storeNodeModules = path.join(tmp, "node_modules");
    const { binPath } = createLauncherPackage(storeNodeModules, "0.2.3", {
      [target.pkg]: "0.2.3",
    });

    const res = runLauncher(binPath, ["--version"]);
    assert.notEqual(res.status, 0);
    assert.match(res.stderr, /is not installed/);
  });
});
