#!/usr/bin/env node
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, "..");
const distBundleDir = path.join(rootDir, "dist-bundle");

const rawSecretPath = (process.env.ADMIN_SECRET_PATH || "").trim().replace(/^\/+|\/+$/g, "");
const adminGateKey = (process.env.ADMIN_GATE_KEY || "").trim();
const apiBaseUrl = (process.env.NEXT_PUBLIC_API_BASE_URL || "/api/v1").trim();

function rmrf(target) {
  fs.rmSync(target, { recursive: true, force: true });
}

// Build in a private working copy. A killed build must never leave the console
// as the public home page, or overwrite edits made while Next.js was running.
function runNextBuild(extraEnv, { consoleOnly = false } = {}) {
  const workingDir = fs.mkdtempSync(path.join(rootDir, ".split-build-"));
  try {
    for (const entry of ["package.json", "tsconfig.json", "next.config.ts", "src", "public"]) {
      fs.cpSync(path.join(rootDir, entry), path.join(workingDir, entry), { recursive: true });
    }
    if (consoleOnly) {
      const app = path.join(workingDir, "src", "app");
      rmrf(path.join(app, "download"));
      rmrf(path.join(app, "privacy"));
      fs.copyFileSync(path.join(workingDir, "src", "internal-console", "page.tsx"), path.join(app, "page.tsx"));
    }

    const env = { ...process.env, NEXT_STATIC_EXPORT: "true", ...extraEnv };
    for (const key of ["ADMIN_GATE_KEY", "NEXT_PUBLIC_ADMIN_GATE_KEY", "ADMIN_SECRET_PATH"]) delete env[key];
    execFileSync(process.execPath, [path.join(rootDir, "node_modules", "next", "dist", "bin", "next"), "build"], {
      cwd: workingDir,
      stdio: "inherit",
      env,
    });

    const destination = consoleOnly ? path.join(distBundleDir, rawSecretPath) : distBundleDir;
    const output = path.join(workingDir, "out");
    for (const entry of fs.readdirSync(output)) {
      if (consoleOnly && ["brand", "fonts", "robots.txt"].includes(entry)) continue;
      fs.cpSync(path.join(output, entry), path.join(destination, entry), { recursive: true });
    }
  } finally {
    fs.rmSync(workingDir, { recursive: true, force: true, maxRetries: 3 });
  }
}

function walkFiles(dir, results = []) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      walkFiles(full, results);
    } else {
      results.push(full);
    }
  }
  return results;
}

function assertPublicBundleHasZeroAdminLeak(dir) {
  const forbiddenPatterns = [
    "/admin/overview",
    "trust-override",
    "X-Fajr-Admin-Gate",
    "لوحة التحكم الإدارية",
    "بوابة الإدارة الآمنة",
    "سجل التدقيق الكمّي",
  ];
  if (rawSecretPath) {
    forbiddenPatterns.push(rawSecretPath);
  }
  if (adminGateKey) {
    forbiddenPatterns.push(adminGateKey);
  }

  for (const file of walkFiles(dir)) {
    if (!/\.(html|js|css|json|txt)$/i.test(file)) continue;
    const text = fs.readFileSync(file, "utf8");
    for (const pat of forbiddenPatterns) {
      if (text.includes(pat)) {
        throw new Error(
          `SECURITY VIOLATION: Forbidden admin marker leaked into public file ${path.relative(dir, file)}!`
        );
      }
    }
  }
  console.log("[build-split] Security check PASSED: zero admin routes, strings, or keys in public bundle.");
}

rmrf(distBundleDir);
fs.mkdirSync(distBundleDir, { recursive: true });

// ============================================================================
// PASS 1: PUBLIC APP-ONLY SITE (/, /download/, /privacy/) — ZERO ADMIN CODE
// ============================================================================
console.log("[build-split] Pass 1/2: Exporting Public App-Only Site (/, /download/, /privacy/)...");
runNextBuild({
  NEXT_BASE_PATH: "",
  NEXT_PUBLIC_API_BASE_URL: "",
});

assertPublicBundleHasZeroAdminLeak(distBundleDir);

// Verify mandatory public entrypoints
for (const rel of ["index.html", "download/index.html", "privacy/index.html"]) {
  if (!fs.existsSync(path.join(distBundleDir, rel))) {
    throw new Error(`Missing required public file: ${rel}`);
  }
}

// ============================================================================
// PASS 2: ISOLATED HIDDEN ADMIN CONSOLE (mounted ONLY at /<ADMIN_SECRET_PATH>/)
// ============================================================================
if (rawSecretPath) {
  if (!/^[a-zA-Z0-9_-]{12,64}$/.test(rawSecretPath)) {
    throw new Error(
      "ADMIN_SECRET_PATH must be a single unguessable path segment (12-64 alphanumeric/hyphen/underscore chars)."
    );
  }

  console.log("[build-split] Pass 2/2: Exporting Isolated Hidden Admin Console...");
  runNextBuild({
    NEXT_BASE_PATH: `/${rawSecretPath}`,
    NEXT_PUBLIC_API_BASE_URL: apiBaseUrl,
  }, { consoleOnly: true });

  const hiddenTargetDir = path.join(distBundleDir, rawSecretPath);
  const secretHtaccess = [
    "Options -Indexes -MultiViews",
    "DirectoryIndex index.html",
    "<IfModule mod_headers.c>",
    '    Header always set X-Robots-Tag "noindex, nofollow, noarchive, nosnippet, noimageindex"',
    '    Header always set Referrer-Policy "no-referrer"',
    '    Header always set Permissions-Policy "camera=(), microphone=(), geolocation=(self)"',
    '    Header always set Cache-Control "no-store, no-cache, must-revalidate, private"',
    '    Header always set X-LiteSpeed-Cache-Control "no-cache"',
    "</IfModule>",
    "",
  ].join("\n");
  fs.writeFileSync(path.join(hiddenTargetDir, ".htaccess"), secretHtaccess, "utf8");

  if (!fs.existsSync(path.join(hiddenTargetDir, "index.html"))) {
    throw new Error("Hidden admin console index.html failed to export!");
  }

  // Re-check that localhost API URL did not leak into the admin bundle
  for (const file of walkFiles(hiddenTargetDir)) {
    if (!/\.(html|js|css|json|txt)$/i.test(file)) continue;
    const content = fs.readFileSync(file, "utf8");
    if (adminGateKey && content.includes(adminGateKey)) throw new Error("Admin gate key in build output");
    if (content.includes("127.0.0.1:8000")) {
      throw new Error(`ERROR: Localhost API URL leaked into hidden admin bundle (${file})!`);
    }
  }

  console.log("[build-split] Hidden Admin Console exported & hardened successfully.");
} else {
  console.log("[build-split] ADMIN_SECRET_PATH not set — exported Public App-Only bundle only.");
}

console.log(`[build-split] Ready at ${distBundleDir}`);
