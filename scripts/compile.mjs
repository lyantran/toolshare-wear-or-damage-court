// Compile contracts/ToolShare.sol (and the Foundry test file, to prove it
// type-checks) with the npm solc build. Usage: npm run compile
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import solc from "solc";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");

export function compileAll() {
  const sources = {
    "contracts/ToolShare.sol": {
      content: readFileSync(join(root, "contracts/ToolShare.sol"), "utf8"),
    },
    "test/ToolShare.t.sol": {
      content: readFileSync(join(root, "test/ToolShare.t.sol"), "utf8"),
    },
  };
  const input = {
    language: "Solidity",
    sources,
    settings: {
      optimizer: { enabled: true, runs: 200 },
      outputSelection: { "*": { "*": ["abi", "evm.bytecode.object"] } },
    },
  };
  const findImports = (path) => {
    // Resolve ../contracts/ToolShare.sol style imports from the test file.
    const rel = path.replace(/^\.\.\//, "").replace(/^\.\//, "");
    const key = Object.keys(sources).find((k) => k.endsWith(rel));
    return key
      ? { contents: sources[key].content }
      : { error: `import not found: ${path}` };
  };
  const output = JSON.parse(
    solc.compile(JSON.stringify(input), { import: findImports }),
  );
  const errors = (output.errors || []).filter((e) => e.severity === "error");
  const warnings = (output.errors || []).filter((e) => e.severity !== "error");
  for (const w of warnings) console.warn(w.formattedMessage);
  if (errors.length) {
    for (const e of errors) console.error(e.formattedMessage);
    throw new Error(`solc failed with ${errors.length} error(s)`);
  }
  return output.contracts["contracts/ToolShare.sol"].ToolShare;
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const c = compileAll();
  console.log(
    `ToolShare compiled OK (solc ${solc.version()}), bytecode ${c.evm.bytecode.object.length / 2} bytes`,
  );
}
