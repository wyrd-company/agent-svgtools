import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

// The Visual C++ v14 Redistributable uses the 140 DLL names.
const redistributable =
  /^(?:concrt|mfcm?|msvcp|vcamp|vccorlib|vcomp|vcruntime)140[^/\\]*\.dll$/i;

// The COFF import and delay-import directories name imported DLLs by RVA
// (relative virtual address). The section table maps those addresses to bytes
// in the file. Read these directories without loading the executable.
function* importedDlls(image) {
  const pe = image.readUInt32LE(0x3c);
  if (image.readUInt16LE(0) !== 0x5a4d || image.readUInt32LE(pe) !== 0x4550)
    throw new Error("Invalid PE signature");

  const optional = pe + 24;
  const magic = image.readUInt16LE(optional);
  if (magic !== 0x10b && magic !== 0x20b)
    throw new Error("Unknown PE optional header format");
  const pe32 = magic === 0x10b;
  const directories = optional + (pe32 ? 96 : 112);
  const directoryCount = image.readUInt32LE(directories - 4);
  const sections = optional + image.readUInt16LE(pe + 20);
  const sectionCount = image.readUInt16LE(pe + 6);

  function offset(rva) {
    if (rva < image.readUInt32LE(optional + 60)) return rva;
    for (let index = 0; index < sectionCount; index++) {
      const section = sections + 40 * index;
      const start = image.readUInt32LE(section + 12);
      const size = image.readUInt32LE(section + 16);
      if (rva >= start && rva - start < size)
        return image.readUInt32LE(section + 20) + rva - start;
    }
    throw new Error("PE import points outside the file's sections");
  }

  // [data directory index, descriptor size, position of DLL name]
  for (const [index, stride, nameOffset] of [
    [1, 20, 12],
    [13, 32, 4],
  ]) {
    if (index >= directoryCount) continue;
    const directory = directories + index * 8;
    const address = image.readUInt32LE(directory);
    if (address === 0) continue;
    const first = offset(address);
    const end = first + image.readUInt32LE(directory + 4);
    for (let entry = first; entry + stride <= end; entry += stride) {
      const name = image.readUInt32LE(entry + nameOffset);
      if (name === 0) break;
      const start = offset(name);
      const endOfName = image.indexOf(0, start);
      if (endOfName === -1) throw new Error("Unterminated PE import name");
      yield image.toString("ascii", start, endOfName);
    }
  }
}

const archive = process.env["INPUT_ARCHIVE-DIRECTORY"];
for (const entry of readdirSync(archive, {
  recursive: true,
  withFileTypes: true,
})) {
  if (!entry.isFile() || !entry.name.toLowerCase().endsWith(".exe")) continue;
  const executable = join(entry.parentPath, entry.name);
  try {
    for (const dll of new Set(importedDlls(readFileSync(executable)))) {
      if (redistributable.test(dll)) {
        console.error(
          `::error::${executable} imports ${dll} from the Microsoft Visual C++ Redistributable. Link the runtime statically and rebuild the archive.`,
        );
        process.exitCode = 1;
      }
    }
  } catch (error) {
    console.error(
      `::error::Cannot inspect Windows imports in ${executable}: ${error.message}`,
    );
    process.exitCode = 1;
  }
}
