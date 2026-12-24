// Shared by the intentional-release actions: reads action inputs and writes
// step outputs. On the standalone chain the stage action is the only action
// that imports it, and nothing here calls Intentional Release. Each
// definition is the service chain's own, word for word.

import { randomUUID } from "node:crypto";
import { appendFileSync } from "node:fs";

// An answer that the same call would get again, such as a refusal.
export class FinalError extends Error {}

export const input = (name, { required = false } = {}) => {
  const value = (process.env[`INPUT_${name.toUpperCase()}`] ?? "").trim();
  if (required && value === "") {
    throw new FinalError(`Input required and not supplied: ${name}`);
  }
  return value;
};

export const setOutput = (name, value) => {
  const delimiter = `ghadelimiter_${randomUUID()}`;
  appendFileSync(
    process.env.GITHUB_OUTPUT,
    `${name}<<${delimiter}\n${value}\n${delimiter}\n`,
  );
};

// A workflow command's data escapes %, CR and LF.
const escapeData = (text) =>
  String(text)
    .replaceAll("%", "%25")
    .replaceAll("\r", "%0D")
    .replaceAll("\n", "%0A");
export const log = (text) => console.log(text);

// Runs an action's main function, and fails the step with its error.
export const main = async (action) => {
  try {
    await action();
  } catch (error) {
    console.log(`::error::${escapeData(error.message)}`);
    process.exitCode = 1;
  }
};
