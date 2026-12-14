import http from 'k6/http';
import { check } from 'k6';

// Spike: normal yük → bir anda 3 katı → normal.
// Her faz ayrı bir senaryo: özet, "HPA yetişmeden önce" ile "sonra"yı ayrı gösterir.
const BASE = Number(__ENV.BASE_RATE || 10);
const PEAK = Number(__ENV.PEAK_RATE || 30);
const BASE_URL = __ENV.BASE_URL || 'http://web-portal.prod.svc.cluster.local:8080';

const phase = (rate, startTime, duration) => ({
  executor: 'constant-arrival-rate',
  rate,
  timeUnit: '1s',
  startTime,
  duration,
  preAllocatedVUs: 50,
  maxVUs: 300,
  exec: 'hit',
});

export const options = {
  scenarios: {
    a_normal:      phase(BASE, '0s', '60s'),
    b_spike_ilk45: phase(PEAK, '60s', '45s'),   // HPA henüz yetişmemiş olmalı
    c_spike_sonra: phase(PEAK, '105s', '135s'), // HPA yetiştiyse burası iyileşmeli
    d_normal:      phase(BASE, '240s', '60s'),
  },
  thresholds: {
    checks: ['rate>=0.99'],
    http_req_duration: ['p(95)<500'],
    dropped_iterations: ['count==0'],
    // Faz bazında görünsün diye (k6 sadece threshold'u olan alt metrikleri özette gösterir)
    'http_req_duration{scenario:a_normal}': ['p(95)<500'],
    'http_req_duration{scenario:b_spike_ilk45}': ['p(95)<500'],
    'http_req_duration{scenario:c_spike_sonra}': ['p(95)<500'],
    'http_req_duration{scenario:d_normal}': ['p(95)<500'],
    'checks{scenario:b_spike_ilk45}': ['rate>=0.99'],
    'checks{scenario:c_spike_sonra}': ['rate>=0.99'],
  },
};

export function hit() {
  const res = http.get(`${BASE_URL}/`, { timeout: '5s' });
  check(res, {
    'siparisler gorunuyor': (r) => r.status === 200 && r.body.includes('ORD-1001'),
  });
}
