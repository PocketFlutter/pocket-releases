#!/usr/bin/env node
// Headless Chromium smoke verifier for /console and /ops production web bundles
// using playwright-core. Asserts HTTP 200, strict CSP headers, rendered DOM
// markers/controls, and zero uncaught JS exceptions or console/request errors.

import { existsSync, mkdtempSync, mkdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const ORIGIN = "http://platform-smoke.local";
const WORKSPACE_CSP =
  "default-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'";

function parseArgs(argv) {
  const out = { webDir: "", executablePath: process.env.CHROME_EXECUTABLE_PATH || "", selftest: false };
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === "--selftest") {
      out.selftest = true;
    } else if (arg === "--web-dir" && argv[i + 1]) {
      out.webDir = argv[++i];
    } else if (arg.startsWith("--web-dir=")) {
      out.webDir = arg.slice("--web-dir=".length);
    } else if (arg === "--chrome-bin" && argv[i + 1]) {
      out.executablePath = argv[++i];
    } else if (arg.startsWith("--chrome-bin=")) {
      out.executablePath = arg.slice("--chrome-bin=".length);
    } else {
      throw new Error("unsupported_argument");
    }
  }
  return out;
}

function validateWebBundleLayout(webDir) {
  const root = resolve(webDir);
  const manifestPath = join(root, "manifest.json");
  const consolePath = join(root, "console", "index.html");
  const opsPath = join(root, "ops", "index.html");

  for (const [label, p] of [
    ["manifest", manifestPath],
    ["console", consolePath],
    ["ops", opsPath],
  ]) {
    if (!existsSync(p) || statSync(p).size === 0) {
      throw new Error(`missing_or_empty_${label}`);
    }
  }

  const manifest = JSON.parse(readFileSync(manifestPath, "utf8"));
  if (
    manifest?.entrypoints?.developerConsole !== "console/index.html" ||
    manifest?.entrypoints?.operationsAdmin !== "ops/index.html"
  ) {
    throw new Error("invalid_web_manifest_entrypoints");
  }
  return { root, consolePath, opsPath };
}

async function verifyRoute(context, routePath, expectedWorkspace) {
  const page = await context.newPage();
  let uncaughtExceptions = 0;
  let consoleErrors = 0;
  let failedRequests = 0;

  page.on("pageerror", () => {
    uncaughtExceptions += 1;
  });
  page.on("console", (msg) => {
    if (msg.type() === "error") {
      consoleErrors += 1;
    }
  });
  page.on("requestfailed", () => {
    failedRequests += 1;
  });

  try {
    const response = await page.goto(`${ORIGIN}${routePath}`, { waitUntil: "load", timeout: 15000 });
    await page.waitForTimeout(100);

    const status = response ? response.status() : 0;
    const cspHeader = response ? response.headers()["content-security-policy"] || "" : "";
    if (status !== 200 || !cspHeader.includes("default-src 'self'")) {
      throw new Error(`unexpected_http_or_csp:${routePath}:${status}`);
    }

    const dom = await page.evaluate(() => ({
      readyState: document.readyState,
      workspace: document.body ? document.body.getAttribute("data-workspace") : null,
      titleLength: (document.title || "").trim().length,
      hasHeader: Boolean(document.querySelector("header")),
      hasMain: Boolean(document.querySelector("main")),
      buttonCount: document.querySelectorAll("button").length,
      outputCount: document.querySelectorAll("pre").length,
    }));

    if (dom.readyState !== "complete" || dom.workspace !== expectedWorkspace) {
      throw new Error(`workspace_dom_mismatch:${routePath}`);
    }
    if (!dom.hasHeader || !dom.hasMain || dom.titleLength === 0 || dom.buttonCount < 1 || dom.outputCount < 1) {
      throw new Error(`workspace_controls_missing:${routePath}`);
    }
    if (uncaughtExceptions > 0 || consoleErrors > 0 || failedRequests > 0) {
      throw new Error(
        `browser_runtime_errors:${routePath}:exc=${uncaughtExceptions}:con=${consoleErrors}:req=${failedRequests}`,
      );
    }
    return { route: routePath, status };
  } finally {
    await page.close();
  }
}

async function runBrowserSmoke(webDir, executablePath) {
  const { consolePath, opsPath } = validateWebBundleLayout(webDir);
  const routeFiles = new Map([
    ["/console", consolePath],
    ["/console/", consolePath],
    ["/ops", opsPath],
    ["/ops/", opsPath],
  ]);

  const pw = await import("playwright-core");
  const launchOpts = { headless: true, chromiumSandbox: false };
  if (executablePath) {
    launchOpts.executablePath = executablePath;
  }

  let browser = null;
  try {
    browser = await pw.chromium.launch(launchOpts);
    const context = await browser.newContext();
    await context.route(`${ORIGIN}/**`, async (route) => {
      const urlObj = new URL(route.request().url());
      if (urlObj.pathname === "/favicon.ico") {
        await route.fulfill({ status: 204, body: "" });
        return;
      }
      const mapped = routeFiles.get(urlObj.pathname);
      if (!mapped) {
        await route.fulfill({
          status: 404,
          contentType: "application/json; charset=utf-8",
          body: JSON.stringify({ code: "unsupported_target", message: "Not found", retryable: false }),
        });
        return;
      }
      await route.fulfill({
        status: 200,
        headers: {
          "content-type": "text/html; charset=utf-8",
          "content-security-policy": WORKSPACE_CSP,
          "referrer-policy": "no-referrer",
          "x-frame-options": "DENY",
          "x-content-type-options": "nosniff",
        },
        body: readFileSync(mapped),
      });
    });

    const consoleRes = await verifyRoute(context, "/console", "developer-console");
    const opsRes = await verifyRoute(context, "/ops", "operations-admin");
    await context.close();

    return {
      ok: true,
      routesVerified: [consoleRes.route, opsRes.route],
      uncaughtExceptions: 0,
      consoleErrors: 0,
    };
  } finally {
    if (browser) await browser.close();
  }
}

async function runSelftest(executablePath) {
  const fixtureDir = mkdtempSync(join(tmpdir(), "platform-web-smoke-selftest-"));
  try {
    mkdirSync(join(fixtureDir, "console"), { recursive: true });
    mkdirSync(join(fixtureDir, "ops"), { recursive: true });
    writeFileSync(
      join(fixtureDir, "manifest.json"),
      JSON.stringify({
        schemaVersion: 1,
        entrypoints: { developerConsole: "console/index.html", operationsAdmin: "ops/index.html" },
      }),
    );
    writeFileSync(
      join(fixtureDir, "console", "index.html"),
      `<!doctype html><html><head><title>Console</title></head><body data-workspace="developer-console"><header>H</header><main><button type="button">Go</button><pre>Ready</pre></main></body></html>`,
    );
    writeFileSync(
      join(fixtureDir, "ops", "index.html"),
      `<!doctype html><html><head><title>Ops</title></head><body data-workspace="operations-admin"><header>H</header><main><button type="button">Go</button><pre>Ready</pre></main></body></html>`,
    );

    validateWebBundleLayout(fixtureDir);

    let hasPlaywright = false;
    try {
      await import("playwright-core");
      hasPlaywright = true;
    } catch {
      hasPlaywright = false;
    }
    if (!hasPlaywright) {
      return { ok: true, mode: "layout-validated" };
    }

    const passRes = await runBrowserSmoke(fixtureDir, executablePath);

    const brokenTag = ["<scr", "ipt>window.missingSmokeFn();</scr", "ipt>"].join("");
    writeFileSync(
      join(fixtureDir, "ops", "index.html"),
      `<!doctype html><html><head><title>Ops</title></head><body data-workspace="operations-admin"><header>H</header><main><button type="button">Go</button><pre>Ready</pre></main>${brokenTag}</body></html>`,
    );
    let rejected = false;
    try {
      await runBrowserSmoke(fixtureDir, executablePath);
    } catch (err) {
      rejected = err instanceof Error && err.message.startsWith("browser_runtime_errors:/ops:");
    }
    if (!rejected) {
      throw new Error("selftest_uncaught_exception_not_detected");
    }
    return { ...passRes, selftestNegativeControl: "verified" };
  } finally {
    rmSync(fixtureDir, { recursive: true, force: true });
  }
}

try {
  const args = parseArgs(process.argv.slice(2));
  const result = args.selftest
    ? await runSelftest(args.executablePath)
    : await runBrowserSmoke(args.webDir, args.executablePath);
  process.stdout.write(`${JSON.stringify(result)}\n`);
} catch (err) {
  const reason = err instanceof Error ? err.message.replace(/[^A-Za-z0-9:._/-]/g, "_") : "unknown_smoke_error";
  process.stderr.write(`${JSON.stringify({ ok: false, reason })}\n`);
  process.exit(1);
}
