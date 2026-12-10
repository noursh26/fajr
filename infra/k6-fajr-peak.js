import http from 'k6/http';
import { check, sleep } from 'k6';

/**
 * Fajr Post-Prayer Sync Peak Load Test (k6)
 * Simulates 500–1,000 students leaving the mosque and reconnecting to Wi-Fi/4G within 5 minutes.
 *
 * Run:
 *   k6 run -e API_URL=http://127.0.0.1:8000/api/v1 infra/k6-fajr-peak.js
 */
export const options = {
  stages: [
    { duration: '30s', target: 100 }, // First wave stepping outside mosque
    { duration: '2m', target: 500 },  // Peak home Wi-Fi auto-sync burst
    { duration: '1m', target: 1000 }, // Extreme stress wave (1,000 concurrent VUs)
    { duration: '30s', target: 0 },   // Cool-down
  ],
  thresholds: {
    http_req_failed: ['rate<0.01'],   // <1% errors across full peak
    http_req_duration: ['p(95)<800'], // p95 API latency < 800ms
  },
};

const API_URL = __ENV.API_URL || 'http://127.0.0.1:8000/api/v1';

export default function () {
  const health = http.get(`${API_URL}/health`, {
    headers: { Accept: 'application/json' },
  });

  check(health, {
    'health 200 OK': (r) => r.status === 200,
    'has PQC ML-DSA-65 header/payload': (r) => r.body.includes('ML-DSA-65'),
  });

  if (__ENV.DEMO_TOKEN) {
    const pack = http.get(`${API_URL}/bootstrap/offline-pack`, {
      headers: {
        Accept: 'application/json',
        Authorization: `Bearer ${__ENV.DEMO_TOKEN}`,
      },
    });
    check(pack, { 'offline-pack 200': (r) => r.status === 200 });
  }

  sleep(0.5);
}
