import { execFileSync } from "node:child_process";
import { closeSync, openSync, readFileSync } from "node:fs";
import { join } from "node:path";

export const readPlan = () =>
  JSON.parse(readFileSync(".github/intentional/plan.json", "utf8"));

export const targetPackages = (plan, target, version) =>
  plan.targets[target].consumer_path.packages.map((name) => ({
    target,
    name,
    version,
    file: `${name.replace(/^@/, "").replace("/", "-")}-${version}.tgz`,
  }));

// Feed tar through stdin so native Windows drive letters never become
// part of its archive argument.
export function readTar(archive, args) {
  const fd = openSync(archive, "r");
  try {
    return execFileSync("tar", args, {
      stdio: [fd, "pipe", "pipe"],
      encoding: "utf8",
    });
  } finally {
    closeSync(fd);
  }
}

// npm and pnpm take one value for these fields as a string or as a list.
function readManifest(archive) {
  const manifest = JSON.parse(
    readTar(archive, ["-xzOf", "-", "package/package.json"]),
  );
  for (const field of ["os", "cpu", "libc"]) {
    if (typeof manifest[field] === "string") {
      manifest[field] = [manifest[field]];
    }
  }
  return manifest;
}

export function classifyPackages(packages, archiveOf) {
  const packed = packages.map((entry) => {
    const archive = archiveOf(entry);
    try {
      return { ...entry, archive, manifest: readManifest(archive) };
    } catch (error) {
      throw new Error(
        `${entry.name}: cannot read package.json from ${entry.file}: ${error.message}`,
      );
    }
  });
  const optional = new Set(
    packed.flatMap(({ manifest }) =>
      Object.keys(manifest.optionalDependencies ?? {}),
    ),
  );
  const platforms = packed.filter(
    ({ name, manifest }) =>
      optional.has(name) &&
      (Object.hasOwn(manifest, "os") || Object.hasOwn(manifest, "cpu")),
  );
  return packed.map((entry) => ({
    ...entry,
    platform: platforms.includes(entry),
    platforms: platforms
      .filter(({ name }) =>
        Object.hasOwn(entry.manifest.optionalDependencies ?? {}, name),
      )
      .map(({ name, version, manifest: { os, cpu, libc } }) => ({
        name,
        version,
        os,
        cpu,
        libc,
      })),
  }));
}

export function checkPublishConfig(packages, plan) {
  for (const entry of packages) {
    const publishConfig = entry.manifest.publishConfig;
    if (
      !publishConfig ||
      typeof publishConfig !== "object" ||
      Array.isArray(publishConfig)
    ) {
      continue;
    }
    if (Object.hasOwn(publishConfig, "tag")) {
      throw new Error(
        `${entry.name}: publishConfig.tag (${JSON.stringify(publishConfig.tag)}) is not allowed; the release chain manages npm dist-tags.`,
      );
    }
    const expected = plan.targets[entry.target]?.consumer_path?.registry?.replace(
      /\/+$/,
      "",
    );
    if (!expected) continue;
    for (const [key, value] of Object.entries(publishConfig)) {
      if (key !== "registry" && !key.endsWith(":registry")) continue;
      if (
        typeof value !== "string" ||
        value.replace(/\/+$/, "") !== expected
      ) {
        const field =
          key === "registry"
            ? "publishConfig.registry"
            : `publishConfig[${JSON.stringify(key)}]`;
        throw new Error(
          `${entry.name}: ${field} (${JSON.stringify(value)}) does not match ${expected}.`,
        );
      }
    }
  }
}

export function stagedPackages(directory, target, version, dependencies = []) {
  const plan = readPlan();
  const packages = classifyPackages(
    [...targetPackages(plan, target, version), ...dependencies],
    ({ file }) => join(directory, file),
  );
  checkPublishConfig(packages, plan);
  return packages;
}
