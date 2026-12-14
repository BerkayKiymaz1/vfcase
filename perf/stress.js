import http from 'k6/http';
import { check } from 'k6';

const BASE_URL = __ENV.BASE_URL || 'http://web-portal.prod.svc.cluster.local:8080';

export const options = {
  scenarios: {
    stress: {
      executor: 'ramping-arrival-rate',
      startRate: 5,
      timeUnit: '1s',
      preAllocatedVUs: 50,
      maxVUs: 300,
      stages: [
        { target: 50, duration: '5m' },
      ],
    },
  },
  thresholds: {
    http_req_duration: [{ threshold: 'p(95)<500', abortOnFail: true, delayAbortEval: '30s' }],
    checks: [{ threshold: 'rate>=0.99', abortOnFail: true, delayAbortEval: '30s' }],
  },
};

export default function () {
  const res = http.get(`${BASE_URL}/`, { timeout: '5s' });
  check(res, {
    'siparisler gorunuyor': (r) => r.status === 200 && r.body.includes('ORD-1001'),
  });
}