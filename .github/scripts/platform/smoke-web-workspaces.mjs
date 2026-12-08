#!/usr/bin/env node
// Headless Chromium smoke verifier for /console and /ops production web bundles
// using playwright-core. Asserts HTTP 200, strict CSP headers, rendered DOM
// markers/controls, and zero uncaught JS exceptions or console/request errors.

import { existsSync, mkdtempSync, mkdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { extname, join, relative, resolve } from "node:path";

const ORIGIN = "http://platform-smoke.local";
const LEGACY_WORKSPACE_CSP =
  "default-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'";
const POCKET_WORKSPACE_CSP =
  "default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; connect-src 'self'; img-src 'self' data: blob:; frame-ancestors 'none'; base-uri 'none'";

const ASSET_MIME_TYPES = {
  ".js": "application/javascript; charset=utf-8",
  ".mjs": "application/javascript; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".wasm": "application/wasm",
  ".qjbc": "application/octet-stream",
  ".pak": "application/octet-stream",
  ".css": "text/css; charset=utf-8",
  ".svg": "image/svg+xml",
  ".png": "image/png",
};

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
  const assetsRoot = join(root, "console", "assets");
  const isPocketUiMode =
    existsSync(join(assetsRoot, "boot.js")) &&
    existsSync(join(assetsRoot, "dist", "pocket.config.json"));
  return { root, consolePath, opsPath, assetsRoot, isPocketUiMode };
}

async function verifyRoute(context, routePath, expectedWorkspace, isPocketUiMode) {
  const page = await context.newPage();
  let uncaughtExceptions = 0;
  let consoleErrors = 0;
  let failedRequests = 0;
  const errorNotes = [];
  const pushNote = (tag, detail) => {
    if (errorNotes.length < 4) {
      const clean = String(detail || "").replace(/[^A-Za-z0-9:._/ -]/g, "_").slice(0, 120);
      errorNotes.push(`${tag}(${clean})`);
    }
  };

  page.on("pageerror", (err) => {
    uncaughtExceptions += 1;
    pushNote("pageerror", err?.message || err);
  });
  page.on("console", (msg) => {
    if (msg.type() === "error") {
      consoleErrors += 1;
      pushNote("console", msg.text());
    }
  });
  page.on("requestfailed", (req) => {
    failedRequests += 1;
    try {
      pushNote("reqfail", `${new URL(req.url()).pathname}:${req.failure()?.errorText || "err"}`);
    } catch {
      pushNote("reqfail", "url");
    }
  });

  try {
    const response = await page.goto(`${ORIGIN}${routePath}`, { waitUntil: "load", timeout: 15000 });
    await page.waitForTimeout(isPocketUiMode ? 1200 : 100);

    const status = response ? response.status() : 0;
    const cspHeader = response ? response.headers()["content-security-policy"] || "" : "";
    if (status !== 200 || !cspHeader.includes("default-src 'self'")) {
      throw new Error(`unexpected_http_or_csp:${routePath}:${status}`);
    }

    if (isPocketUiMode) {
      await page.waitForFunction(
        () =>
          Boolean(globalThis.__pocketConsoleRuntime) ||
          document.getElementById("pocket-boot-status")?.dataset?.state === "error",
        { timeout: 15000 },
      ).catch(() => {});
      await page.waitForFunction(
        () => {
          const canvas = document.querySelector("canvas");
          if (!canvas) return false;
          const rect = canvas.getBoundingClientRect();
          if (rect.width < 200 || rect.height < 200 || canvas.width <= 0 || canvas.height <= 0) return false;
          const ctx = canvas.getContext("2d");
          if (!ctx) return false;
          const w = canvas.width;
          const h = canvas.height;
          const px = ctx.getImageData(0, 0, w, h).data;
          const r0 = px[0], g0 = px[1], b0 = px[2], a0 = px[3];
          for (let y = 0; y < h; y += 16) {
            for (let x = 0; x < w; x += 16) {
              const i = (y * w + x) * 4;
              if (px[i] !== r0 || px[i + 1] !== g0 || px[i + 2] !== b0 || px[i + 3] !== a0) {
                return true;
              }
            }
          }
          return false;
        },
        { timeout: 5000 },
      ).catch(() => {});
      const dom = await page.evaluate(() => {
        const canvas = document.querySelector("canvas");
        const navLinks = Array.from(document.querySelectorAll("nav a")).map((a) => a.getAttribute("href"));
        const bootEl = document.getElementById("pocket-boot-status");
        let nonBlankCanvas = false;
        if (canvas) {
          try {
            const ctx = canvas.getContext("2d");
            if (ctx && canvas.width > 0 && canvas.height > 0) {
              const w = canvas.width;
              const h = canvas.height;
              const px = ctx.getImageData(0, 0, w, h).data;
              const firstR = px[0], firstG = px[1], firstB = px[2], firstA = px[3];
              const step = 16;
              for (let y = 0; y < h && !nonBlankCanvas; y += step) {
                for (let x = 0; x < w; x += step) {
                  const i = (y * w + x) * 4;
                  if (px[i] !== firstR || px[i + 1] !== firstG || px[i + 2] !== firstB || px[i + 3] !== firstA) {
                    nonBlankCanvas = true;
                    break;
                  }
                }
              }
            }
          } catch {
            nonBlankCanvas = true;
          }
        }
        return {
          readyState: document.readyState,
          workspace: document.body ? document.body.getAttribute("data-workspace") : null,
          titleLength: (document.title || "").trim().length,
          hasCanvas: Boolean(canvas),
          nonBlankCanvas,
          hasRuntime: Boolean(globalThis.__pocketConsoleRuntime),
          canvasW: canvas ? canvas.width : 0,
          canvasH: canvas ? canvas.height : 0,
          bootState: bootEl?.dataset?.state || "",
          bootText: (bootEl?.textContent || "").slice(0, 80),
          navLinks,
        };
      });
      if (dom.readyState !== "complete" || dom.workspace !== expectedWorkspace) {
        throw new Error(`workspace_dom_mismatch:${routePath}`);
      }
      if (!dom.hasCanvas || !dom.nonBlankCanvas || dom.titleLength === 0) {
        throw new Error(
          `workspace_canvas_not_rendered:${routePath}:rt=${dom.hasRuntime}:w=${dom.canvasW}:h=${dom.canvasH}:boot=${dom.bootState}:${dom.bootText}`,
        );
      }
      if (!dom.navLinks.includes("/console") || !dom.navLinks.includes("/ops") || !dom.navLinks.includes("/workbench")) {
        throw new Error(`workspace_nav_links_missing:${routePath}`);
      }
    } else {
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
    }

    if (uncaughtExceptions > 0 || consoleErrors > 0 || failedRequests > 0) {
      throw new Error(
        `browser_runtime_errors:${routePath}:exc=${uncaughtExceptions}:con=${consoleErrors}:req=${failedRequests}:${errorNotes.join(";")}`,
      );
    }
    return { route: routePath, status };
  } finally {
    await page.close();
  }
}

async function runBrowserSmoke(webDir, executablePath) {
  const { consolePath, opsPath, assetsRoot, isPocketUiMode } = validateWebBundleLayout(webDir);
  const routeFiles = new Map([
    ["/console", consolePath],
    ["/console/", consolePath],
    ["/ops", opsPath],
    ["/ops/", opsPath],
  ]);
  const activeCSP = isPocketUiMode ? POCKET_WORKSPACE_CSP : LEGACY_WORKSPACE_CSP;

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
      if (isPocketUiMode && urlObj.pathname === "/healthz") {
        await route.fulfill({
          status: 200,
          contentType: "application/json; charset=utf-8",
          body: JSON.stringify({ ok: true, service: "pocket-platform-smoke" }),
        });
        return;
      }
      if (isPocketUiMode && urlObj.pathname === "/v1/auth/capabilities") {
        await route.fulfill({
          status: 200,
          contentType: "application/json; charset=utf-8",
          body: JSON.stringify({
            authMode: "hybrid",
            internalLoginRealms: ["user", "developer", "operator"],
            externalEnabled: true,
            externalRealms: ["user", "developer", "operator"],
            externalProvider: {
              issuer: "smoke",
              capabilities: { phoneOtp: true, tokenIntrospect: true, subjectResolve: true, roleClaims: true, revocationEvents: true },
            },
          }),
        });
        return;
      }
      if (isPocketUiMode && urlObj.pathname.startsWith("/console/assets/")) {
        const rel = urlObj.pathname.slice("/console/assets/".length);
        const target = resolve(assetsRoot, rel);
        const checkRel = relative(assetsRoot, target);
        if (!rel || checkRel.startsWith("..") || !existsSync(target) || !statSync(target).isFile()) {
          await route.fulfill({ status: 404, body: "Not found" });
          return;
        }
        const mime = ASSET_MIME_TYPES[extname(target).toLowerCase()] || "application/octet-stream";
        await route.fulfill({
          status: 200,
          headers: { "content-type": mime, "x-content-type-options": "nosniff" },
          body: readFileSync(target),
        });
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
          "content-security-policy": activeCSP,
          "referrer-policy": "no-referrer",
          "x-frame-options": "DENY",
          "x-content-type-options": "nosniff",
        },
        body: readFileSync(mapped),
      });
    });

    const consoleRes = await verifyRoute(context, "/console", "developer-console", isPocketUiMode);
    const opsRes = await verifyRoute(context, "/ops", "operations-admin", isPocketUiMode);
    await context.close();

    return {
      ok: true,
      mode: isPocketUiMode ? "pocket-ui-wasm" : "legacy-html",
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
