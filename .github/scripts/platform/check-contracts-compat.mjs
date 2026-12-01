#!/usr/bin/env node
// Verifies 1:1 structural and canonical compatibility between pocket-platform's
// contracts/platform/*.schema.json and the canonical Pocket SDK schema baseline.

import { createHash } from "node:crypto";
import { mkdtempSync, cpSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const REQUIRED_SCHEMAS = [
  "catalog-entry.schema.json",
  "launch-permit.schema.json",
  "platform-catalog.schema.json",
  "platform-error.schema.json",
  "release-manifest.schema.json",
  "signed-envelope.schema.json",
];

function canonicalize(value) {
  if (Array.isArray(value)) {
    return value.map(canonicalize);
  }
  if (value !== null && typeof value === "object") {
    const out = {};
    for (const key of Object.keys(value).sort()) {
      out[key] = canonicalize(value[key]);
    }
    return out;
  }
  return value;
}

function parseArgs(argv) {
  const out = { platformDir: "", sdkDir: "", selftest: false };
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === "--selftest") {
      out.selftest = true;
    } else if (arg === "--platform-dir" && argv[i + 1]) {
      out.platformDir = argv[++i];
    } else if (arg.startsWith("--platform-dir=")) {
      out.platformDir = arg.slice("--platform-dir=".length);
    } else if (arg === "--sdk-dir" && argv[i + 1]) {
      out.sdkDir = argv[++i];
    } else if (arg.startsWith("--sdk-dir=")) {
      out.sdkDir = arg.slice("--sdk-dir=".length);
    } else {
      throw new Error(`unsupported_argument`);
    }
  }
  return out;
}

function loadAndValidateSchema(dir, name) {
  const fullPath = join(dir, name);
  const raw = readFileSync(fullPath, "utf8");
  const parsed = JSON.parse(raw);
  if (typeof parsed !== "object" || parsed === null || Array.isArray(parsed)) {
    throw new Error(`schema_not_object:${name}`);
  }
  if (typeof parsed.$schema !== "string" || !parsed.$schema.endsWith("draft/2020-12/schema")) {
    throw new Error(`schema_draft_mismatch:${name}`);
  }
  if (typeof parsed.$id !== "string" || !parsed.$id.startsWith("https://pocketjs.dev/schema/platform/")) {
    throw new Error(`schema_id_invalid:${name}`);
  }
  if (parsed.type !== "object" || parsed.additionalProperties !== false) {
    throw new Error(`schema_envelope_shape_invalid:${name}`);
  }
  if (!Array.isArray(parsed.required) || parsed.required.length === 0) {
    throw new Error(`schema_required_missing:${name}`);
  }
  if (typeof parsed.properties !== "object" || parsed.properties === null) {
    throw new Error(`schema_properties_missing:${name}`);
  }
  return { raw, parsed, canonical: JSON.stringify(canonicalize(parsed)) };
}

export function compareContractsDirs(platformDir, sdkDir) {
  const bundleHash = createHash("sha256");
  let errorCodesCount = 0;

  for (const name of REQUIRED_SCHEMAS) {
    const sdk = loadAndValidateSchema(sdkDir, name);
    const plat = loadAndValidateSchema(platformDir, name);

    if (plat.parsed.$id !== sdk.parsed.$id) {
      throw new Error(`schema_id_mismatch:${name}`);
    }

    const sdkReq = [...sdk.parsed.required].sort();
    const platReq = [...plat.parsed.required].sort();
    if (JSON.stringify(sdkReq) !== JSON.stringify(platReq)) {
      throw new Error(`schema_required_mismatch:${name}`);
    }

    if (name === "platform-error.schema.json") {
      const sdkEnum = [...(sdk.parsed.properties?.code?.enum ?? [])].sort();
      const platEnum = [...(plat.parsed.properties?.code?.enum ?? [])].sort();
      if (sdkEnum.length === 0 || JSON.stringify(sdkEnum) !== JSON.stringify(platEnum)) {
        throw new Error(`error_code_enum_mismatch:${name}`);
      }
      errorCodesCount = sdkEnum.length;
    }

    if (plat.canonical !== sdk.canonical) {
      throw new Error(`schema_canonical_mismatch:${name}`);
    }

    bundleHash.update(`${name}:${sdk.canonical}\n`);
  }

  return {
    ok: true,
    verifiedSchemas: REQUIRED_SCHEMAS.length,
    errorCodesCount,
    bundleSha256: bundleHash.digest("hex"),
  };
}

function runSelftest(defaultSdkDir) {
  const baseline = compareContractsDirs(defaultSdkDir, defaultSdkDir);
  if (baseline.verifiedSchemas !== 6 || baseline.errorCodesCount < 30) {
    throw new Error("selftest_baseline_unexpected_counts");
  }

  const tempDir = mkdtempSync(join(tmpdir(), "platform-contracts-selftest-"));
  try {
    cpSync(defaultSdkDir, tempDir, { recursive: true });
    const errSchemaPath = join(tempDir, "platform-error.schema.json");
    const mutated = JSON.parse(readFileSync(errSchemaPath, "utf8"));
    mutated.properties.code.enum.pop();
    writeFileSync(errSchemaPath, JSON.stringify(mutated, null, 2));

    let rejected = false;
    try {
      compareContractsDirs(tempDir, defaultSdkDir);
    } catch (err) {
      rejected = err instanceof Error && err.message === "error_code_enum_mismatch:platform-error.schema.json";
    }
    if (!rejected) {
      throw new Error("selftest_mutation_not_rejected");
    }
  } finally {
    rmSync(tempDir, { recursive: true, force: true });
  }

  return baseline;
}

const isMain = process.argv[1] && resolve(process.argv[1]) === resolve(fileURLToPath(import.meta.url));
if (isMain) {
  try {
    const args = parseArgs(process.argv.slice(2));
    const scriptDir = dirname(fileURLToPath(import.meta.url));
    const defaultSdkDir = resolve(scriptDir, "../../contracts/platform");
    const result = args.selftest
      ? runSelftest(args.sdkDir ? resolve(args.sdkDir) : defaultSdkDir)
      : compareContractsDirs(resolve(args.platformDir), resolve(args.sdkDir || defaultSdkDir));
    process.stdout.write(`${JSON.stringify(result)}\n`);
  } catch (err) {
    const code = err instanceof Error ? err.message.replace(/[^A-Za-z0-9:._-]/g, "_") : "unknown_error";
    process.stderr.write(`${JSON.stringify({ ok: false, reason: code })}\n`);
    process.exit(1);
  }
}
