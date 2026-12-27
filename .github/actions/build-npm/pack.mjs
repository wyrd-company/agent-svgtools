// Packs the @wyrd-company/agent-svgtools platform packages and launcher tarball
// directly into OUTPUT_DIRECTORY using the GitHub Release archives in
// FILES_DIRECTORY.

import { execFileSync } from "node:child_process";
import {
  chmodSync,
  copyFileSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const PLATFORMS = [
  {
    name: "@wyrd-company/agent-svgtools-darwin-arm64",
    os: "darwin",
    cpu: "arm64",
    target: "aarch64-apple-darwin",
    ext: "tar.gz",
    bin: "agent-svgtools",
  },
  {
    name: "@wyrd-company/agent-svgtools-darwin-x64",
    os: "darwin",
    cpu: "x64",
    target: "x86_64-apple-darwin",
    ext: "tar.gz",
    bin: "agent-svgtools",
  },
  {
    name: "@wyrd-company/agent-svgtools-linux-arm64",
    os: "linux",
    cpu: "arm64",
    target: "aarch64-unknown-linux-musl",
    ext: "tar.gz",
    bin: "agent-svgtools",
  },
  {
    name: "@wyrd-company/agent-svgtools-linux-x64",
    os: "linux",
    cpu: "x64",
    target: "x86_64-unknown-linux-musl",
    ext: "tar.gz",
    bin: "agent-svgtools",
  },
  {
    name: "@wyrd-company/agent-svgtools-win32-x64",
    os: "win32",
    cpu: "x64",
    target: "x86_64-pc-windows-msvc",
    ext: "zip",
    bin: "agent-svgtools.exe",
  },
];

function extractArchive(archive, destination, ext) {
  mkdirSync(destination, { recursive: true });
  if (ext === "tar.gz") {
    execFileSync("tar", ["-xzf", archive, "-C", destination], {
      stdio: "inherit",
    });
    return;
  }
  if (ext === "zip") {
    if (process.platform === "win32") {
      const root = process.env.SystemRoot || process.env.WINDIR || "C:\\Windows";
      execFileSync(
        join(root, "System32", "tar.exe"),
        ["-xf", archive, "-C", destination],
        { stdio: "inherit" },
      );
      return;
    }
    try {
      execFileSync("unzip", ["-q", archive, "-d", destination], {
        stdio: "inherit",
      });
    } catch {
      execFileSync("bsdtar", ["-xf", archive, "-C", destination], {
        stdio: "inherit",
      });
    }
    return;
  }
  throw new Error(`Unsupported archive extension: ${ext}`);
}

function npmPack(packageDir, outputDir) {
  execFileSync("npm", ["pack", "--pack-destination", outputDir], {
    cwd: packageDir,
    stdio: "inherit",
  });
}

function main() {
  const version = process.env.VERSION;
  const outputDir = process.env.OUTPUT_DIRECTORY
    ? resolve(process.env.OUTPUT_DIRECTORY)
    : "";
  const filesDir = process.env.FILES_DIRECTORY
    ? resolve(process.env.FILES_DIRECTORY)
    : "";

  if (!version) throw new Error("VERSION is required.");
  if (!outputDir) throw new Error("OUTPUT_DIRECTORY is required.");
  if (!filesDir) throw new Error("FILES_DIRECTORY is required.");
  if (!existsSync(filesDir)) {
    throw new Error(`FILES_DIRECTORY does not exist: ${filesDir}`);
  }

  mkdirSync(outputDir, { recursive: true });

  const launcherSource = JSON.parse(readFileSync("npm/package.json", "utf8"));
  const licensePath = existsSync("LICENSE") ? resolve("LICENSE") : null;
  const work = mkdtempSync(join(tmpdir(), "agent-svgtools-npm-"));

  try {
    // 1. Pack each platform package with the exact binary from the release archive.
    for (const entry of PLATFORMS) {
      const archiveName = `agent-svgtools-${version}-${entry.target}.${entry.ext}`;
      const archivePath = join(filesDir, archiveName);
      if (!existsSync(archivePath)) {
        throw new Error(`Missing release archive: ${archivePath}`);
      }

      const extractedDir = join(work, `extract-${entry.os}-${entry.cpu}`);
      extractArchive(archivePath, extractedDir, entry.ext);

      const extractedBin = join(extractedDir, entry.bin);
      if (!existsSync(extractedBin)) {
        throw new Error(
          `Expected binary ${entry.bin} not found inside ${archiveName}`,
        );
      }

      const pkgDir = join(work, `pkg-${entry.os}-${entry.cpu}`);
      const binDir = join(pkgDir, "bin");
      mkdirSync(binDir, { recursive: true });

      const destBin = join(binDir, entry.bin);
      copyFileSync(extractedBin, destBin);
      if (entry.os !== "win32") {
        chmodSync(destBin, 0o755);
      }
      if (licensePath) {
        copyFileSync(licensePath, join(pkgDir, "LICENSE"));
      }

      const manifest = {
        name: entry.name,
        version,
        description: `Prebuilt ${entry.os}/${entry.cpu} binary for ${launcherSource.name}.`,
        os: [entry.os],
        cpu: [entry.cpu],
        files: ["bin/"],
        homepage: launcherSource.homepage,
        repository: launcherSource.repository,
        license: launcherSource.license,
        publishConfig: {
          access: "public",
          registry: "https://registry.npmjs.org",
        },
      };
      writeFileSync(
        join(pkgDir, "package.json"),
        `${JSON.stringify(manifest, null, 2)}\n`,
      );

      npmPack(pkgDir, outputDir);
    }

    // 2. Pack the launcher package with exact version and optionalDependencies.
    const launcherDir = join(work, "pkg-launcher");
    const launcherBinDir = join(launcherDir, "bin");
    mkdirSync(launcherBinDir, { recursive: true });

    const launcherBinDest = join(launcherBinDir, "agent-svgtools.js");
    copyFileSync("npm/bin/agent-svgtools.js", launcherBinDest);
    chmodSync(launcherBinDest, 0o755);
    if (existsSync("npm/README.md")) {
      copyFileSync("npm/README.md", join(launcherDir, "README.md"));
    }
    if (licensePath) {
      copyFileSync(licensePath, join(launcherDir, "LICENSE"));
    }

    const optionalDependencies = {};
    for (const entry of PLATFORMS) {
      optionalDependencies[entry.name] = version;
    }

    const launcherManifest = {
      ...launcherSource,
      version,
      optionalDependencies,
    };
    delete launcherManifest.scripts;

    writeFileSync(
      join(launcherDir, "package.json"),
      `${JSON.stringify(launcherManifest, null, 2)}\n`,
    );

    npmPack(launcherDir, outputDir);
  } finally {
    rmSync(work, { recursive: true, force: true });
  }
}

main();
