// Spike: sube de 50 a 300 req/s (el pico instantáneo estimado en producción es
// ~150-250 req/s), lo sostiene 1 minuto y baja. Misma mezcla que soak.js.
//
//   docker compose -f docker-compose.casi-prod.yml --profile load run --rm k6 run /scripts/spike.js
import http from 'k6/http';
import { check } from 'k6';

const BASE = __ENV.BASE_URL || 'https://lb';
const SOE_OK = __ENV.SOE_OK || '290999';
const SOE_KO = __ENV.SOE_KO || '290123';

http.setResponseCallback(http.expectedStatuses(200, 400, 403));

export const options = {
  insecureSkipTLSVerify: true,
  scenarios: {
    spike: {
      executor: 'ramping-arrival-rate',
      startRate: 50,
      timeUnit: '1s',
      preAllocatedVUs: 300,
      maxVUs: 800,
      stages: [
        { duration: '30s', target: 50 },   // línea base
        { duration: '30s', target: 300 },  // subida brusca
        { duration: '1m', target: 300 },   // pico sostenido
        { duration: '30s', target: 0 },    // bajada
      ],
    },
  },
  thresholds: {
    http_req_failed: ['rate<0.01'],
    // En pico se admite más cola que en soak, pero sin descontrolarse.
    http_req_duration: ['p(95)<500', 'p(99)<1000'],
  },
};

export default function () {
  const n = Math.random();
  if (n < 0.4) {
    const r = http.get(`${BASE}/nodofarmaverificacion/3.0/g110/${SOE_OK}`, { tags: { flujo: 'feliz' } });
    check(r, { 'feliz 200': (x) => x.status === 200 });
  } else if (n < 0.65) {
    const r = http.get(`${BASE}/verify/3.0/pingsingle`, { tags: { flujo: 'ping' } });
    check(r, { 'ping 200': (x) => x.status === 200 });
  } else if (n < 0.9) {
    const r = http.get(`${BASE}/prescrivet/prescription?prescriptioncode=K6&pharmacyid=${SOE_KO}`, { tags: { flujo: 'rechazo403' } });
    check(r, { 'rechazo 403': (x) => x.status === 403 });
  } else {
    const r = http.get(`${BASE}/prescrivet/prescription?prescriptioncode=K6`, { tags: { flujo: 'rechazo400' } });
    check(r, { 'sin soe 400': (x) => x.status === 400 });
  }
}
