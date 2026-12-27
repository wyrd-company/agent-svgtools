// Stages the release's files on its draft GitHub Release: creates the draft
// at the staging tag, or finds it, attaches each file, reads back
// the digest GitHub records for each, and writes the result of built: each
// publish target's staged files with their SHA-256 digests.
//
// The directory holds one folder per publish target, named as in the plan,
// with the files staged for it. A draft's files share one namespace, so a
// file name appears once across the targets.

import { createHash } from "node:crypto";
import { readdirSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import { setTimeout as sleep } from "node:timers/promises";
import { pathToFileURL } from "node:url";
import { FinalError, input, log, main, setOutput } from "../service.mjs";

const fileName = /^[^/\\\s]+$/;
const sha256 = (bytes) => createHash("sha256").update(bytes).digest("hex");

// The files to stage, by publish target.
export const stagedFiles = (directory) => {
  const targets = {};
  const seen = new Map();
  for (const target of readdirSync(directory).sort()) {
    if (!statSync(join(directory, target)).isDirectory()) continue;
    const files = readdirSync(join(directory, target))
      .filter((name) => statSync(join(directory, target, name)).isFile())
      .sort();
    if (files.length === 0) {
      throw new FinalError(
        `Nothing was built for the publish target ${target}.`,
      );
    }
    targets[target] = files.map((name) => {
      if (!fileName.test(name)) {
        throw new FinalError(
          `${target}/${name} is not a name a staged file can have.`,
        );
      }
      if (seen.has(name)) {
        throw new FinalError(
          `${name} is staged for both ${seen.get(name)} and ${target}; a draft holds each name once.`,
        );
      }
      seen.set(name, target);
      const path = join(directory, target, name);
      return { name, path, sha256: sha256(readFileSync(path)) };
    });
  }
  return targets;
};

const github = ({ api, token, repository, wait = sleep }) => {
  const headers = {
    Accept: "application/vnd.github+json",
    Authorization: `Bearer ${token}`,
    "User-Agent": "intentional-release-stage",
    "X-GitHub-Api-Version": "2022-11-28",
  };
  // Sends a request, again on a 5xx or no response when it is safe to.
  const request = async (
    method,
    url,
    { body, type, accept, retry = true } = {},
  ) => {
    for (let attempt = 1; ; attempt += 1) {
      let failure;
      try {
        const response = await fetch(url, {
          method,
          headers: {
            ...headers,
            ...(accept ? { Accept: accept } : {}),
            ...(type ? { "Content-Type": type } : {}),
          },
          body,
          signal: AbortSignal.timeout(300_000),
        });
        if (response.status < 500) return response;
        failure = `HTTP ${response.status}`;
      } catch (error) {
        failure = error.message;
      }
      if (!retry || attempt === 4) {
        throw new Error(`GitHub did not answer ${method} ${url}: ${failure}`);
      }
      await wait(2_000 * attempt);
    }
  };
  const json = async (method, url, options) => {
    const response = await request(method, url, options);
    if (!response.ok) {
      throw new Error(
        `GitHub refused ${method} ${url}: HTTP ${response.status} ${await response.text()}`,
      );
    }
    return response.status === 204 ? null : response.json();
  };
  const all = async (url) => {
    const items = [];
    for (let page = 1; ; page += 1) {
      const batch = await json("GET", `${url}?per_page=100&page=${page}`);
      items.push(...batch);
      if (batch.length < 100) return items;
    }
  };
  const base = `${api}/repos/${repository}`;
  return { request, json, all, base };
};

export const stage = async ({
  release,
  directory,
  notes = "",
  api,
  token,
  repository,
  wait,
  onDraft,
}) => {
  const targets = stagedFiles(directory);
  const gh = github({ api, token, repository, wait });

  const matching = (await gh.all(`${gh.base}/releases`)).filter(
    (candidate) => candidate.tag_name === release,
  );
  if (matching.some((candidate) => !candidate.draft)) {
    throw new FinalError(
      `The GitHub Release for ${release} is already published, so its files cannot be staged again.`,
    );
  }
  if (matching.length > 1) {
    throw new FinalError(
      `${matching.length} draft GitHub Releases name ${release}. Delete all but one, then run this again.`,
    );
  }
  let draft = matching[0];
  if (draft) {
    log(
      `Staging on the draft GitHub Release at tag ${release}, ${draft.html_url}.`,
    );
  } else {
    // Not sent again: a lost response would leave a second draft.
    draft = await gh.json("POST", `${gh.base}/releases`, {
      body: JSON.stringify({
        tag_name: release,
        name: release,
        body: notes,
        draft: true,
      }),
      type: "application/json",
      retry: false,
    });
    log(
      `Created the draft GitHub Release at tag ${release}, ${draft.html_url}.`,
    );
  }
  if (typeof draft.html_url === "string" && draft.html_url) {
    onDraft?.(draft.html_url);
  }

  const assets = async () => gh.all(`${gh.base}/releases/${draft.id}/assets`);
  const present = new Map((await assets()).map((asset) => [asset.name, asset]));
  // Publishing the draft publishes every file it holds, so it may hold only
  // the files this run stages and reports, which are the files smoke tested.
  const expected = new Set(
    Object.values(targets)
      .flat()
      .map(({ name }) => name),
  );
  const unreported = (names) => {
    const extra = [...names].filter((name) => !expected.has(name)).sort();
    if (extra.length > 0) {
      throw new FinalError(
        `The draft GitHub Release for ${release} holds ${extra.join(", ")}, which this run does not stage. Publishing the draft would publish them untested. Delete them from the draft, then run this again.`,
      );
    }
  };
  unreported(present.keys());
  const uploadUrl = draft.upload_url.replace(/\{.*\}$/, "");
  for (const file of Object.values(targets).flat()) {
    const asset = present.get(file.name);
    if (
      asset?.state === "uploaded" &&
      asset.digest === `sha256:${file.sha256}`
    ) {
      log(`${file.name} is already staged.`);
      continue;
    }
    for (let attempt = 1; ; attempt += 1) {
      const stale = (await assets()).find(
        (candidate) => candidate.name === file.name,
      );
      if (stale) {
        await gh.json("DELETE", `${gh.base}/releases/assets/${stale.id}`);
      }
      const bytes = readFileSync(file.path);
      const response = await gh
        .request("POST", `${uploadUrl}?name=${encodeURIComponent(file.name)}`, {
          body: bytes,
          type: "application/octet-stream",
          retry: false,
        })
        .catch((error) => ({ ok: false, status: error.message }));
      if (response.ok) break;
      if (attempt === 3) {
        throw new Error(`GitHub did not take ${file.name}: ${response.status}`);
      }
      await (wait ?? sleep)(2_000 * attempt);
    }
    log(`Staged ${file.name}.`);
  }

  // Read back what the draft holds, so the result is what GitHub serves.
  const staged = new Map((await assets()).map((asset) => [asset.name, asset]));
  const result = { targets: {} };
  for (const [target, files] of Object.entries(targets)) {
    result.targets[target] = {
      files: await Promise.all(
        files.map(async (file) => {
          const asset = staged.get(file.name);
          if (asset?.state !== "uploaded") {
            throw new Error(`The draft does not hold ${file.name}.`);
          }
          let digest = asset.digest?.replace(/^sha256:/, "");
          if (!digest) {
            const download = await gh.request("GET", asset.url, {
              accept: "application/octet-stream",
            });
            digest = sha256(Buffer.from(await download.arrayBuffer()));
          }
          if (digest !== file.sha256) {
            throw new Error(
              `The draft's ${file.name} has the digest ${digest}, not the staged file's ${file.sha256}.`,
            );
          }
          return { name: file.name, sha256: digest };
        }),
      ),
    };
  }
  unreported(staged.keys());
  return result;
};

// Runs as the action when node runs this file, and not when a test imports it.
if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) {
  await main(async () => {
    const notesFile = input("notes");
    const result = await stage({
      release: input("release", { required: true }),
      directory: input("directory", { required: true }),
      notes: notesFile ? readFileSync(notesFile, "utf8") : "",
      api: process.env.GITHUB_API_URL,
      token: input("token", { required: true }),
      repository: process.env.GITHUB_REPOSITORY,
      onDraft: (url) => setOutput("draft-url", url),
    });
    setOutput("result", JSON.stringify(result));
  });
}
