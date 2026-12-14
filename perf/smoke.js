import http from 'k6/http';
import { check, sleep } from 'k6';

export const options = {
  vus: 1,            // tek kullanıcı
  duration: '30s',   // 30 saniye boyunca
  thresholds: {
    checks: ['rate>=0.99'],              // başarı oranı ≥ %99
    http_req_duration: ['p(95)<500'],    // p95 < 500 ms
  },
};

const BASE_URL = __ENV.BASE_URL || 'http://web-portal.prod.svc.cluster.local:8080';

export default function () {
  const res = http.get(`${BASE_URL}/`);
  check(res, {
    'durum 200': (r) => r.status === 200,
    'siparisler gorunuyor': (r) => r.body.includes('ORD-1001'),
  });
  sleep(1);
}