// Soak: tasa constante sostenida (por defecto 50 req/s durante 5m) con la mezcla de
// tráfico que ejercita el pipeline completo SIN tocar backends reales:
//   - camino feliz: SOE autorizado -> extract-soe + validate-conditions (farmameterms) -> mock
//   - passthrough:  ping (sin validación, solo proxy + log)
//   - rechazo 403:  SOE con formato válido no autorizado (corta validate-conditions)
//   - rechazo 400:  sin SOE (fail-closed de extract-soe)
// El objetivo es el REQUISITO NO FUNCIONAL: la latencia añadida por nuestro sistema
// (LB + APISIX + farmameterms; el mock simula ~40ms de "NodoFarma").
//
// Ejecutar:
//   docker compose -f docker-compose.casi-prod.yml --profile load run --rm k6 run /scripts/soak.js
//   ... run --rm -e RATE=100 -e DURATION=30m k6 run /scripts/soak.js
import http from 'k6/http';
import { check } from 'k6';

const BASE = __ENV.BASE_URL || 'https://lb';
const SOE_OK = __ENV.SOE_OK || '290999';      // condiciones aceptadas en farmameterms
const SOE_KO = __ENV.SOE_KO || '290123';      // formato válido, NO autorizado -> 403

// 400/403 son respuestas ESPERADAS de la mezcla (fail-closed), no fallos.
http.setResponseCallback(http.expectedStatuses(200, 400, 403));

export const options = {
  insecureSkipTLSVerify: true, // cert autofirmado del LB
  scenarios: {
    soak: {
      executor: 'constant-arrival-rate',
      rate: Number(__ENV.RATE || 50),
      timeUnit: '1s',
      duration: __ENV.DURATION || '5m',
      preAllocatedVUs: 100,
      maxVUs: 400,
    },
  },
  thresholds: {
    http_req_failed: ['rate<0.01'],
    // Presupuesto de latencia total vista por el cliente (incluye los ~40ms del mock).
    http_req_duration: ['p(95)<300', 'p(99)<500'],
  },
};

export default function () {
  const n = Math.random();
  if (n < 0.4) {
    // Camino feliz NFV: SOE en el path -> valida contra farmameterms -> llega al mock.
    const r = http.get(`${BASE}/nodofarmaverificacion/3.0/g110/${SOE_OK}`, { tags: { flujo: 'feliz' } });
    check(r, { 'feliz 200': (x) => x.status === 200 });
  } else if (n < 0.65) {
    // Passthrough: ping sin validación (mide el mínimo del gateway).
    const r = http.get(`${BASE}/verify/3.0/pingsingle`, { tags: { flujo: 'ping' } });
    check(r, { 'ping 200': (x) => x.status === 200 });
  } else if (n < 0.9) {
    // Rechazo por condiciones (veterinaria): no llega al mock.
    const r = http.get(`${BASE}/prescrivet/prescription?prescriptioncode=K6&pharmacyid=${SOE_KO}`, { tags: { flujo: 'rechazo403' } });
    check(r, { 'rechazo 403': (x) => x.status === 403 });
  } else {
    // Fail-closed sin SOE.
    const r = http.get(`${BASE}/prescrivet/prescription?prescriptioncode=K6`, { tags: { flujo: 'rechazo400' } });
    check(r, { 'sin soe 400': (x) => x.status === 400 });
  }
}
