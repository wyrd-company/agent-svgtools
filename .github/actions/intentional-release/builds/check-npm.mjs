// Checks the release's packages together, after packing and before staging.
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import {
  mkdtempSync,
  readFileSync,
  readdirSync,
  rmSync,
  statSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join, relative } from "node:path";
import { fileURLToPath } from "node:url";
import {
  checkPublishConfig,
  classifyPackages,
  readPlan,
  readTar,
  targetPackages,
} from "../npm-packages.mjs";

const dependencyFields = [
  "dependencies",
  "devDependencies",
  "peerDependencies",
];
const bundleFields = ["bundleDependencies", "bundledDependencies"];

function checkReferences(packages) {
  for (const pkg of packages) {
    for (const platform of packages.filter(({ platform }) => platform)) {
      const optional = pkg.manifest.optionalDependencies ?? {};
      const fields = dependencyFields.filter((field) =>
        Object.hasOwn(pkg.manifest[field] ?? {}, platform.name),
      );
      const bundle = bundleFields.find(
        (field) =>
          pkg.manifest[field]?.includes?.(platform.name) ||
          (pkg.manifest[field] === true &&
            (Object.hasOwn(optional, platform.name) ||
              fields.includes("dependencies"))),
      );
      if (bundle)
        throw new Error(`${pkg.name}: ${bundle} bundles ${platform.name}.`);
      if (!Object.hasOwn(optional, platform.name) && fields.length === 0)
        continue;
      if (pkg.target !== platform.target) {
        throw new Error(
          `${pkg.name}: dependency ${platform.name} must be in the same npm target.`,
        );
      }
      if (fields.length > 0) {
        throw new Error(
          `${pkg.name}: ${fields.join(", ")} names ${platform.name}. Use optionalDependencies alone.`,
        );
      }
      if (optional[platform.name] !== platform.version) {
        throw new Error(
          `${pkg.name}: optionalDependencies.${platform.name} must be exactly ${platform.version}, found ${optional[platform.name]}.`,
        );
      }
    }
    if (pkg.platforms.length === 0) continue;
    const files = readTar(pkg.archive, ["-tzf", "-"]).split("\n");
    for (const { name } of pkg.platforms) {
      if (
        files.some((file) => `/${file}/`.includes(`/node_modules/${name}/`))
      ) {
        throw new Error(
          `${pkg.name}: tarball bundles a copy of ${name} in node_modules.`,
        );
      }
    }
  }
}

function* filesUnder(directory) {
  for (const entry of readdirSync(directory, { withFileTypes: true })) {
    const file = join(directory, entry.name);
    if (entry.isDirectory()) yield* filesUnder(file);
    else if (entry.isFile()) yield file;
  }
}

function programHeader(bytes) {
  if (bytes.length < 8) return undefined;
  const magic = bytes.readUInt32BE(0);
  if (magic === 0x7f454c46 && bytes.length >= 20) {
    const machine =
      bytes[5] === 2 ? bytes.readUInt16BE(18) : bytes.readUInt16LE(18);
    return {
      os: "linux",
      cpu: { 0x3e: "x64", 0xb7: "arm64" }[machine] ?? `ELF machine ${machine}`,
    };
  }
  if ([0xfeedface, 0xfeedfacf, 0xcefaedfe, 0xcffaedfe].includes(magic)) {
    const machine =
      magic === 0xcefaedfe || magic === 0xcffaedfe
        ? bytes.readUInt32LE(4)
        : bytes.readUInt32BE(4);
    return {
      os: "darwin",
      cpu:
        { 0x01000007: "x64", 0x0100000c: "arm64" }[machine] ??
        `Mach-O CPU type ${machine}`,
    };
  }
  // A universal macOS program. Java class files start with the same magic,
  // followed by a version of 45 or more where this has its processor count.
  if (
    [0xcafebabe, 0xcafebabf].includes(magic) &&
    bytes.readUInt32BE(4) < 45
  ) {
    return { os: "darwin", cpu: "more than one processor" };
  }
  if (bytes.length >= 64 && bytes.readUInt16BE(0) === 0x4d5a) {
    const header = bytes.readUInt32LE(60);
    if (
      header + 6 <= bytes.length &&
      bytes.readUInt32BE(header) === 0x50450000
    ) {
      const machine = bytes.readUInt16LE(header + 4);
      return {
        os: "win32",
        cpu:
          { 0x8664: "x64", 0xaa64: "arm64" }[machine] ??
          `PE machine ${machine}`,
      };
    }
  }
  return undefined;
}

const sha256 = (bytes) => createHash("sha256").update(bytes).digest("hex");

function releaseDigests(directory, work) {
  const digests = new Set();
  for (const [index, name] of readdirSync(directory).entries()) {
    if (name === "SHA256SUMS") continue;
    const file = join(directory, name);
    digests.add(sha256(readFileSync(file)));
    if (!/\.(zip|tar\.gz|tgz)$/.test(name)) continue;
    const extracted = join(work, `release-archive-${index}`);
    const extract = fileURLToPath(new URL("./extract.sh", import.meta.url));
    // extract.sh says on standard output why it cannot extract an archive.
    execFileSync("bash", [extract, file, extracted], { stdio: "inherit" });
    for (const program of filesUnder(extracted))
      digests.add(sha256(readFileSync(program)));
  }
  return digests;
}

function checkPlatform({ name, manifest, archive }, directory, digests) {
  const { os, cpu } = manifest;
  if (
    !Array.isArray(os) ||
    os.length !== 1 ||
    !["linux", "darwin", "win32"].includes(os[0])
  ) {
    throw new Error(
      `${name}: os must name one system: linux, darwin or win32.`,
    );
  }
  if (
    !Array.isArray(cpu) ||
    cpu.length !== 1 ||
    !["x64", "arm64"].includes(cpu[0])
  ) {
    throw new Error(`${name}: cpu must name one processor: x64 or arm64.`);
  }
  readTar(archive, ["-xzpf", "-", "-C", directory]);
  let programs = 0;
  for (const file of filesUnder(directory)) {
    const bytes = readFileSync(file);
    const header = programHeader(bytes);
    if (!header) continue;
    programs += 1;
    const label = `${name}: ${relative(directory, file)}`;
    if (header.os !== os[0]) {
      throw new Error(
        `${label} is built for ${header.os}, but os names ${os[0]}.`,
      );
    }
    if (header.cpu !== cpu[0]) {
      throw new Error(
        `${label} is built for ${header.cpu}, but cpu names ${cpu[0]}.`,
      );
    }
    if (header.os !== "win32" && (statSync(file).mode & 0o111) === 0) {
      throw new Error(`${label} has no executable bit in the tarball.`);
    }
    if (digests && !digests.has(sha256(bytes))) {
      throw new Error(
        `${label} has no matching SHA-256 digest among the GitHub Release's files or their archive contents.`,
      );
    }
  }
  if (programs === 0)
    throw new Error(`${name}: tarball holds no ELF, Mach-O or PE program.`);
}

const work = mkdtempSync(join(tmpdir(), "check-npm-"));
try {
  const plan = readPlan();
  const versions = JSON.parse(process.env.VERSIONS);
  const targets = JSON.parse(process.env.TARGETS);
  const stage = process.env.STAGED;
  const buildsTarget = process.env.NPM_BUILDS_TARGET;
  const packages = classifyPackages(
    targets
      .filter((target) => plan.targets[target].kind === "npm")
      .flatMap((target) =>
        targetPackages(
          plan,
          target,
          versions[plan.targets[target].release_unit],
        ),
      ),
    ({ target, file }) => join(stage, target, file),
  );
  checkPublishConfig(packages, plan);
  checkReferences(packages);
  const platforms = packages.filter(({ platform }) => platform);
  const digests = platforms.some(({ target }) => target === buildsTarget)
    ? releaseDigests(join(stage, "github-release"), work)
    : undefined;
  for (const pkg of platforms) {
    const directory = mkdtempSync(join(work, "package-"));
    checkPlatform(
      pkg,
      directory,
      pkg.target === buildsTarget ? digests : undefined,
    );
  }
} catch (error) {
  console.error(`::error::${error.message}`);
  process.exitCode = 1;
} finally {
  rmSync(work, { recursive: true, force: true });
}
