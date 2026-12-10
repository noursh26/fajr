#!/usr/bin/env node
import { execSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, "..");
const appDir = path.join(rootDir, "src", "app");
const internalConsolePage = path.join(rootDir, "src", "internal-console", "page.tsx");
const outDir = path.join(rootDir, "out");
const nextDir = path.join(rootDir, ".next");
const distBundleDir = path.join(rootDir, "dist-bundle");

const rawSecretPath = (process.env.ADMIN_SECRET_PATH || "").trim().replace(/^\/+|\/+$/g, "");
const adminGateKey = (process.env.ADMIN_GATE_KEY || "").trim();
const apiBaseUrl = (process.env.NEXT_PUBLIC_API_BASE_URL || "/api/v1").trim();

function rmrf(target) {
  fs.rmSync(target, { recursive: true, force: true });
}

function runNextBuild(extraEnv) {
  rmrf(outDir);
  // Clear .next/types & server manifests between distinct basePath builds while preserving .next/cache
  if (fs.existsSync(nextDir)) {
    for (const entry of fs.readdirSync(nextDir)) {
      if (entry !== "cache") {
        rmrf(path.join(nextDir, entry));
      }
    }
  }
  execSync("npx next build", {
    cwd: rootDir,
    stdio: "inherit",
    env: {
      ...process.env,
      NEXT_STATIC_EXPORT: "true",
      ...extraEnv,
    },
  });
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
          `SECURITY VIOLATION: Forbidden admin marker "${pat}" leaked into public file ${path.relative(dir, file)}!`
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
  NEXT_PUBLIC_ADMIN_GATE_KEY: "",
});

fs.cpSync(outDir, distBundleDir, { recursive: true });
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
  const backupDir = path.join(rootDir, ".app-public-backup");
  rmrf(backupDir);
  fs.cpSync(appDir, backupDir, { recursive: true });

  try {
    // Strip public download/privacy pages from the hidden console build and mount internal console as index
    rmrf(path.join(appDir, "download"));
    rmrf(path.join(appDir, "privacy"));
    fs.copyFileSync(internalConsolePage, path.join(appDir, "page.tsx"));

    runNextBuild({
      NEXT_BASE_PATH: `/${rawSecretPath}`,
      NEXT_PUBLIC_API_BASE_URL: apiBaseUrl,
      NEXT_PUBLIC_ADMIN_GATE_KEY: adminGateKey,
    });

    const hiddenTargetDir = path.join(distBundleDir, rawSecretPath);
    fs.mkdirSync(hiddenTargetDir, { recursive: true });

    // Copy only admin HTML + isolated _next/ chunks (brand images & fonts are already served from root /)
    for (const entry of fs.readdirSync(outDir)) {
      if (entry === "brand" || entry === "fonts" || entry === "robots.txt") continue;
      fs.cpSync(path.join(outDir, entry), path.join(hiddenTargetDir, entry), {
        recursive: true,
      });
    }

    // Add strict anti-indexing, no-referrer, and no-cache .htaccess inside the secret directory
    const secretHtaccess = [
      "Options -Indexes -MultiViews",
      "DirectoryIndex index.html",
      "<IfModule mod_headers.c>",
      '    Header always set X-Robots-Tag "noindex, nofollow, noarchive, nosnippet, noimageindex"',
      '    Header always set Referrer-Policy "no-referrer"',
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
    for (const file of walkFiles(path.join(hiddenTargetDir, "_next"))) {
      if (!file.endsWith(".js")) continue;
      const content = fs.readFileSync(file, "utf8");
      if (content.includes("127.0.0.1:8000")) {
        throw new Error(`ERROR: Localhost API URL leaked into hidden admin bundle (${file})!`);
      }
    }

    console.log("[build-split] Hidden Admin Console exported & hardened successfully.");
  } finally {
    rmrf(appDir);
    fs.cpSync(backupDir, appDir, { recursive: true });
    rmrf(backupDir);
  }
} else {
  console.log("[build-split] ADMIN_SECRET_PATH not set — exported Public App-Only bundle only.");
}

console.log(`[build-split] Ready at ${distBundleDir}`);
