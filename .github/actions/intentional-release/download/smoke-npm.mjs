import { existsSync, readFileSync, readdirSync, realpathSync } from "node:fs";
import { dirname, join } from "node:path";
import { stagedPackages } from "../npm-packages.mjs";

const [command, ...args] = process.argv.slice(2);

function installed(packageFolder, name, version) {
  const manifest = JSON.parse(
    readFileSync(join(packageFolder, "package.json"), "utf8"),
  );
  if (manifest.name !== name || manifest.version !== version) {
    throw new Error(
      `${name}@${version}: installed package.json names ${manifest.name}@${manifest.version}.`,
    );
  }
  return manifest;
}

function findPlatform(launcher, { name, version }) {
  let directory = realpathSync(launcher);
  for (;;) {
    const candidate = join(directory, "node_modules", name);
    if (existsSync(join(candidate, "package.json"))) {
      installed(candidate, name, version);
      return realpathSync(candidate);
    }
    const parent = dirname(directory);
    if (parent === directory) return undefined;
    directory = parent;
  }
}

try {
  if (command === "list" || command === "coverage") {
    const [folder, target, version, reports] = args;
    const dependencies = JSON.parse(process.env.NPM_DEPENDENCIES ?? "[]");
    const packages = stagedPackages(folder, target, version, dependencies);
    if (command === "list") {
      console.log(JSON.stringify(packages));
    } else {
      const tested = new Set(
        existsSync(reports)
          ? readdirSync(reports).flatMap((file) =>
              readFileSync(join(reports, file), "utf8").split(/\r?\n/),
            )
          : [],
      );
      for (const pkg of packages) {
        if (pkg.target === target && pkg.platform && !tested.has(pkg.name)) {
          console.log(
            `::warning::No smoke runner tested ${pkg.name}@${pkg.version}. Add a smoke runner for ${pkg.manifest.os[0]} ${pkg.manifest.cpu[0]} to cover it.`,
          );
        }
      }
    }
  } else {
    const [folder, name, version, platforms] = args;
    if (command === "bins") {
      const { bin } = installed(folder, name, version);
      const bins =
        typeof bin === "string"
          ? [name.split("/").at(-1)]
          : Object.keys(bin ?? {});
      for (const name of bins) console.log(name);
    } else {
      const installedPlatforms = [];
      for (const platform of JSON.parse(platforms)) {
        if (
          platform.os[0] !== process.platform ||
          platform.cpu[0] !== process.arch ||
          (process.platform === "linux" &&
            platform.libc?.length === 1 &&
            platform.libc[0] === "musl")
        )
          continue;
        const found = findPlatform(folder, platform);
        if (!found)
          throw new Error(
            `${name}@${version}: missing platform package ${platform.name}@${platform.version} from the launcher's folder.`,
          );
        installedPlatforms.push({ name: platform.name, folder: found });
      }
      console.log(JSON.stringify(installedPlatforms));
    }
  }
} catch (error) {
  console.error(`::error::${error.message}`);
  process.exitCode = 1;
}
