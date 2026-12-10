/**
 * Local Concurrency Benchmark for Fajr Laravel 13 API
 * Runs concurrent bursts against /api/v1/health & authenticated /api/v1/bootstrap/offline-pack
 * Usage: node infra/bench-local-peak.mjs
 */
const API = process.env.API_URL || "http://127.0.0.1:8000/api/v1";
const CONCURRENCY = Number(process.env.CONCURRENCY || 20);
const TOTAL = Number(process.env.TOTAL || 100);

async function run() {
  // 1. Login once as seeded student to get Bearer token
  const loginRes = await fetch(`${API}/auth/login`, {
    method: "POST",
    headers: { "Content-Type": "application/json", Accept: "application/json" },
    body: JSON.stringify({ identifier: "ahmad_01", pin: "1234", platform: "android" }),
  });
  const loginData = await loginRes.json();
  if (!loginRes.ok || !loginData.token) {
    throw new Error(`Login failed: ${loginRes.status} ${JSON.stringify(loginData)}`);
  }

  const token = loginData.token;
  const latencies = [];
  let errors = 0;
  let idx = 0;
  const startAll = performance.now();

  async function worker() {
    while (true) {
      const current = idx++;
      if (current >= TOTAL) break;
      const t0 = performance.now();
      try {
        const res = await fetch(`${API}/bootstrap/offline-pack`, {
          headers: { Authorization: `Bearer ${token}`, Accept: "application/json" },
        });
        if (!res.ok) errors++;
        await res.text();
      } catch {
        errors++;
      }
      latencies.push(performance.now() - t0);
    }
  }

  await Promise.all(Array.from({ length: CONCURRENCY }, () => worker()));
  const totalSec = (performance.now() - startAll) / 1000;
  latencies.sort((a, b) => a - b);

  const p50 = latencies[Math.floor(latencies.length * 0.5)] || 0;
  const p95 = latencies[Math.floor(latencies.length * 0.95)] || 0;
  const rps = latencies.length / totalSec;

  console.log(
    JSON.stringify(
      {
        endpoint: "/api/v1/bootstrap/offline-pack",
        total_requests: latencies.length,
        concurrency: CONCURRENCY,
        errors,
        error_rate_pct: Number(((errors / latencies.length) * 100).toFixed(2)),
        throughput_rps: Number(rps.toFixed(1)),
        p50_ms: Number(p50.toFixed(1)),
        p95_ms: Number(p95.toFixed(1)),
      },
      null,
      2
    )
  );

  if (errors > 0) process.exit(1);
}

run().catch((e) => {
  console.error(e);
  process.exit(1);
});
