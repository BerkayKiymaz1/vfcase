import http from 'k6/http';
import { check } from 'k6';

const RATE = Number(__ENV.RATE || 10);   // saniyede kaç istek
const BASE_URL = __ENV.BASE_URL || 'http://web-portal.prod.svc.cluster.local:8080';

export const options = {
  scenarios: {
    load: {
      executor: 'constant-arrival-rate',  // açık model
      rate: RATE,
      timeUnit: '1s',
      duration: __ENV.DURATION || '2m',
      preAllocatedVUs: 50,                // başta hazırda bekleyen VU
      maxVUs: 200,                        // gerekirse en fazla bu kadar
    },
  },
  thresholds: {
    checks: [{ threshold: 'rate>=0.99', abortOnFail: false }],
    http_req_duration: ['p(95)<500'],
    dropped_iterations: ['count==0'],     // k6 hedef hızı tutturamadıysa kırmızı
  },
};

export default function () {
  const res = http.get(`${BASE_URL}/`, { timeout: '5s' });
  check(res, {
    'siparisler gorunuyor': (r) => r.status === 200 && r.body.includes('ORD-1001'),
  });
}