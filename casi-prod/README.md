# Entorno local "casi-prod"

Reproduce en una sola máquina la **topología del diseño de producción** (ver
`docs/gateway-arquitectura.docx`) para pulir la configuración antes de la puesta en
producción: probar failover, carga y caos sin tocar la preproducción real de NodoFarma
(que rate-limita).

```
                       ┌──────────────────────── casi-prod ────────────────────────┐
 cliente ── TLS 9443 ─▶│ lb (nginx) ─┬─▶ apisix1 ─┬─▶ farmameterms ×2 (DNS RR)     │
                       │             └─▶ apisix2 ─┴─▶ mock-nfv (suplanta NodoFarma)│
                       │  apisixN ─▶ logs ─▶ fluent-bit-N ─▶ kafka1/2/3 (RF=3)     │
                       └───────────────────────────────────────────────────────────┘
```

## Uso

```powershell
.\casi-prod\up.ps1     # genera certs + apisix.yaml derivado y levanta todo
.\casi-prod\down.ps1   # tira el stack (con volúmenes)

# prueba rápida por el borde (cert autofirmado -> -k)
curl.exe -k "https://localhost:9443/prescrivet/prescription?prescriptioncode=X&pharmacyid=290123"   # 403
curl.exe -k "https://localhost:9443/nodofarmaverificacion/3.0/g110/290999"                          # 200 (llega al mock)

# carga
docker compose -f docker-compose.casi-prod.yml --profile load run --rm k6 run /scripts/soak.js
docker compose -f docker-compose.casi-prod.yml --profile load run --rm k6 run /scripts/spike.js
```

Convive con el stack de dev (`docker-compose.yml`): otro proyecto compose, otra red,
otros volúmenes y otros puertos (borde 9443/9081, kafka-ui 8082, métricas 9191/9192).

## Qué es igual que producción (y por eso sirve para pulir)

| Aspecto | Cómo se reproduce |
|---|---|
| ≥2 APISIX activo-activo, stateless | `apisix1`/`apisix2`, misma imagen y config byte a byte |
| Config/plugins DENTRO de la imagen | El Dockerfile hace COPY (dev sigue montando encima) |
| LB L7 con TLS delante | nginx: failover pasivo + reintento, keepalive, X-Forwarded-* |
| farmameterms en HA | 2 réplicas tras el mismo DNS (como un Service de K8s) |
| Un Fluent Bit por nodo | `fluent-bit-1/2`, mismo `fluent-bit.conf` (brokers por `${KAFKA_BROKERS}`) |
| Kafka clúster | 3 brokers KRaft, topics RF=3, `min.insync.replicas=2` |
| Rotación por nodo | `log-rotator-1/2` (pid namespace de su nodo) |
| Solo el borde publicado | apisix/farmameterms/kafka sin puertos al host |
| Límites de recursos | `deploy.resources.limits` en todos los servicios |
| Métricas | plugin `prometheus` en la regla global, export en :9091 |

## Qué NO es todavía como producción (pendientes)

- **Kafka sin SASL/TLS/ACL** (PLAINTEXT en red interna). Pendiente de decidir gestor de secretos.
- **real-ip sin cablear** en APISIX: los logs registran la IP del LB, no la del cliente.
  Necesita `trusted_addresses` (CIDR del borde real) — depende del entorno de prod.
- **Sin rate-limiting** (ni por farmacia ni global hacia NodoFarma). Decisión de negocio
  pendiente (D-docs); con 2 nodos stateless el límite se reparte por nodo (global/N).
- **Sin filtro por `Host`**: el enrutado es solo por URI (el catch-all NFV ya está
  acotado a sus prefijos reales). Las farmacias llegarán con un dominio PROPIO del
  colegio (no el de NodoFarma), aún sin decidir: cuando exista, exigirlo en las rutas
  (`hosts:`) o en el borde (SNI/host allowlist).
- **Imágenes sin pinear** (fluent-bit/kafka-ui `latest`) y build de farmameterms clonando
  rama (no commit pineado).
- **farmameterms sin `/health`**: K8s necesitará liveness/readiness.
- **mock-nfv ≠ NodoFarma real**: responde JSON genérico con ~40 ms de latencia. Los
  contratos reales se siguen probando en dev contra la prepro.
- Un reintento del LB genera **dos X-Request-Id** (dos entradas de log para una petición
  de cliente). Asumido: el pipeline ya es at-least-once con dedup aguas abajo.

## Cómo funciona la suplantación de NodoFarma

`generate-apisix-yaml.ps1` copia `apisix/apisix.yaml` cambiando SOLO el bloque
`upstreams:`: todos los nodos pasan a `mock-nfv:8443` y `verify: true` a `false`
(cert autofirmado). Rutas, plugins y `upstream_host` quedan intactos, así que el
`pass_host: rewrite` y el SNI se ejercitan igual que contra los hosts reales (el mock
devuelve el Host recibido para poder comprobarlo). Las respuestas `/oauth` del mock
incluyen tokens ficticios para verificar que la redacción (`[REDACTED]`) se aplica
también al cuerpo de RESPUESTA en Kafka.

## Ideas de caos (manuales, bajo carga de soak.js)

```powershell
docker compose -f docker-compose.casi-prod.yml stop apisix1          # ¿el LB desvía sin errores?
docker compose -f docker-compose.casi-prod.yml stop kafka2           # ¿RF=3 aguanta? ¿fluent-bit reintenta?
docker stop casi-prod-farmameterms-1                                 # ¿la otra réplica absorbe? (fail-closed si caen las 2)
docker compose -f docker-compose.casi-prod.yml start apisix1 kafka2  # recuperación
```
