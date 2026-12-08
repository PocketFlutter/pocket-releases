#!/usr/bin/env bash
# Compiles web/console-app via the staged Pocket Web SDK toolchain into
# internal/workspaces/webassets/dist when present; cleanly no-ops on legacy
# pocket-platform commits lacking web/console-app/pocket.json.

set -euo pipefail

if [[ ! -f web/console-app/pocket.json ]]; then
  exit 0
fi

TOOLCHAIN_DIR="${POCKET_WEB_TOOLCHAIN_DIR:-}"
if [[ -z "$TOOLCHAIN_DIR" || ! -d "$TOOLCHAIN_DIR" ]]; then
  echo "POCKET_WEB_TOOLCHAIN_DIR is required when web/console-app/pocket.json exists" >&2
  exit 1
fi

for required_file in \
  "$TOOLCHAIN_DIR/tools/bin/pocketjs_bytecode" \
  "$TOOLCHAIN_DIR/tools/bin/pocket_probe" \
  "$TOOLCHAIN_DIR/tools/engine/pocketjs.wasm" \
  "$TOOLCHAIN_DIR/tools/web/pocket-web.js" \
  "$TOOLCHAIN_DIR/tools/manifest.json" \
  "$TOOLCHAIN_DIR/sdk/scripts/build_web.ts" \
  "$TOOLCHAIN_DIR/sdk/packages/pocket_ui/package.json"; do
  if [[ ! -s "$required_file" ]]; then
    echo "Missing required Pocket Web toolchain file: $required_file" >&2
    exit 1
  fi
done

chmod +x "$TOOLCHAIN_DIR/tools/bin/pocketjs_bytecode" "$TOOLCHAIN_DIR/tools/bin/pocket_probe"

if [[ ! -d "$TOOLCHAIN_DIR/tools/compiler/node_modules" ]]; then
  node - "$TOOLCHAIN_DIR/tools/compiler/package.json" <<'NODE'
const { existsSync, readFileSync, writeFileSync } = require("node:fs");
const p = process.argv[2];
if (existsSync(p)) {
  const pkg = JSON.parse(readFileSync(p, "utf8"));
  delete pkg.workspaces;
  for (const field of ["dependencies", "devDependencies", "optionalDependencies"]) {
    if (pkg[field] && typeof pkg[field] === "object") {
      for (const [k, v] of Object.entries(pkg[field])) {
        if (typeof v === "string" && v.startsWith("workspace:")) delete pkg[field][k];
      }
    }
  }
  writeFileSync(p, JSON.stringify(pkg, null, 2) + "\n");
}
NODE
  bun install --ignore-scripts --cwd "$TOOLCHAIN_DIR/tools/compiler"
fi

if [[ -f web/console-app/bun.lock || -f web/console-app/bun.lockb ]]; then
  bun install --frozen-lockfile --cwd web/console-app
elif [[ -f web/console-app/package-lock.json ]]; then
  npm --prefix web/console-app ci --ignore-scripts --no-audit --no-fund
fi

rm -rf -- internal/workspaces/webassets/dist

POCKET_TOOLS_PACKAGE="$TOOLCHAIN_DIR/tools" \
POCKET_BUN="$(command -v bun)" \
POCKET_WEB_ENGINE="$TOOLCHAIN_DIR/tools/engine/pocketjs.wasm" \
POCKET_WEB_RUNTIME="$TOOLCHAIN_DIR/tools/web/pocket-web.js" \
POCKET_BYTECODE_BIN="$TOOLCHAIN_DIR/tools/bin/pocketjs_bytecode" \
  bun "$TOOLCHAIN_DIR/sdk/scripts/build_web.ts" \
    --project-root="$PWD/web/console-app" \
    --outdir="$PWD/internal/workspaces/webassets/dist" \
    --no-render-worker

for output_asset in \
  internal/workspaces/webassets/dist/pocket.config.json \
  internal/workspaces/webassets/dist/app.qjbc \
  internal/workspaces/webassets/dist/app.pak \
  internal/workspaces/webassets/dist/pocket-web.js \
  internal/workspaces/webassets/dist/engine/pocketjs.wasm; do
  if [[ ! -s "$output_asset" ]]; then
    echo "Missing or empty compiled console asset: $output_asset" >&2
    exit 1
  fi
done
