# Decisiones pendientes (auditoría de comportamiento de los plugins)

Estos puntos **no son bugs de código ni huecos de test**: son comportamientos que hoy
están **indefinidos o son accidentales** porque nunca se tomó una decisión de producto. Más
tests no los resuelven — hay que **decidir** el requisito y, después, fijarlo con un test.

Salieron de la auditoría que cruzó las ramas de decisión reales de `soe_core`, `redact` y
`check_authorization_core` contra lo que fijan los specs busted, los `.feature` y la suite
.NET. (Los huecos de *cobertura* reales — clase A — ya se cerraron con tests; ver el final.)

Prioridad: **D1** es la única con impacto de cara al cliente; el resto son de consistencia
o robustez.

---

## D1 ★ — Un 5xx del backend de autorización se transforma en 401 "Credenciales no autorizadas"

**Dónde:** `check-authorization` (`resolve_outcome`) vs `validate-conditions`.

**Comportamiento actual:** ante el mismo backend (farmameterms), los dos plugins hermanos
deciden distinto cuando el backend responde un status ≠ 200:

| Status de farmameterms | check-authorization | validate-conditions |
|---|---|---|
| transporte caído (sin respuesta) | 500 | 500 |
| 401 | 401 | 401 |
| 403 | **401** | **403** (propaga) |
| ≥ 500 | **401** | **≥ 500** (propaga, fail-closed honesto) |

**Por qué importa:** mapear un **5xx del servicio de autorización a un 401** le **miente al
cliente** — le decimos "tus credenciales no son válidas" cuando en realidad *nuestro* servicio
de auth tuvo un error interno. `validate-conditions` ya toma la decisión opuesta y más honesta.
Esta asimetría no está documentada; solo hay un test que congela el comportamiento actual.

**Opciones:** (a) unificar en la política honesta: 5xx del backend → 5xx en ambos (recomendado);
(b) mantener el colapso a 401 y **documentar por qué** (p.ej. no revelar el estado interno del
sistema de auth). **Recomendación: (a).** Al decidir, actualizar `check_authorization_core_spec`
(hoy fija 403→401 y 500→401 a propósito).

---

## D2 — Criterio de coincidencia del nombre de campo en la redacción (exacto vs subcadena)

**Dónde:** `redact` — `redact_json` vs `redact_form_string`.

**Comportamiento actual:** en **JSON** la detección es por igualdad **exacta** de clave
(`SENSITIVE_FIELDS[lower(k)]`): una clave `xpassword` **no** se redacta. En **form** el regex
`(campo=)[^&]*` **no ancla** el inicio, así que `xpassword=secreto` **sí** se enmascara como
`xpassword=[REDACTED]`. Mismo concepto, dos criterios.

**Por qué importa:** inconsistencia de comportamiento entre dos formatos del mismo dato. La
sobre-redacción del form es *segura* (no filtra secretos) pero incorrecta, y podría ocultar en
el log un campo legítimo que el negocio quisiera ver.

**Opción recomendada:** adoptar **match exacto de nombre de campo** también en form (anclar el
regex con `(^|&)` antes del nombre). Al decidirlo, el test de caracterización
`redact_form_string("xpassword=secreto")` debe pasar a esperar `xpassword=secreto`.

---

## D3 — Ganador cuando hay dos SOEs válidos distintos en la misma fuente

**Dónde:** `soe_core.find_by_names` (paso de *fallback* insensible a mayúsculas).

**Comportamiento actual:** el paso rápido respeta el **orden de la lista de nombres** solo si
las claves casan **exactamente**. Si dos nombres reconocidos con SOEs válidos **distintos**
llegan con *case* que no casa exacto (p.ej. `SOE=290123&idFarmacia=410123`), la resolución cae
al bucle `pairs(tbl)`, cuyo **orden es indefinido** → el ganador es **accidental**.

**Por qué importa:** dos peticiones equivalentes podrían resolver SOEs distintos de forma no
determinista. Improbable en la práctica (los clientes mandan un solo identificador), pero es un
comportamiento sin decidir.

**Opción recomendada:** definir la regla explícita ("gana el primer nombre de `param_names`
que aparezca, sin importar el *case*") y hacer el fallback determinista respetando ese orden.

---

## D4 — ¿Un 200 de farmameterms con body vacío/erróneo autoriza igual?

**Dónde:** `check-authorization` — solo inspecciona `res.status == 200`, nunca el body.

**Comportamiento actual:** cualquier 200 autoriza, aunque el cuerpo venga vacío o malformado.

**Por qué importa:** si el contrato de farmameterms **garantiza** que un 200 = autorizado, es
correcto y basta documentarlo. Si no lo garantiza (p.ej. un proxy intermedio podría devolver un
200 espurio), es un hueco de política. **Acción:** confirmar el contrato con el equipo de
farmameterms y documentarlo (o añadir una comprobación del body).

---

## D5 — `Set-Cookie` múltiple (varias cookies) en la respuesta

**Dónde:** `redact.redact_headers`.

**Comportamiento actual:** si APISIX entrega `set-cookie` como **array** de N cookies, el código
hace `headers[name] = "[REDACTED]"` y **colapsa el array entero** en un único `[REDACTED]`.

**Por qué importa:** es seguro (no filtra), pero el log pierde la señal de *cuántas* cookies
había. **Decisión:** ¿basta un `[REDACTED]` único, o el log debe conservar N entradas
redactadas? Recomendación: un único `[REDACTED]` (simple y suficiente para auditoría), pero
decidirlo explícitamente.

---

## D6 — Campo sensible con valor numérico o array en JSON

**Dónde:** `redact.redact_json`.

**Comportamiento actual:** `{"password":123}` o `{"password":[1,2]}` se reemplazan por el
**string** `"[REDACTED]"` (cambia el tipo). Es coherente con el colapso de subárbol, pero es
una decisión implícita no fijada.

**Opción recomendada:** aceptarlo (redactar siempre a string `[REDACTED]` sea cual sea el tipo)
y fijarlo con un test; el consumidor de Kafka no debería asumir el tipo de un campo redactado.

---

## D7 — `max_attempts <= 0` en el bucle de reintentos

**Dónde:** `check_authorization_core.with_retries`.

**Comportamiento actual:** con `max_attempts <= 0` el bucle no se ejecuta → `res=nil, err=nil`
→ `resolve_outcome` devuelve 500 "desconocido". **Hoy es inalcanzable** (`MAX_ATTEMPTS = 3` es
constante y no está en el schema).

**Decisión:** ¿se acepta como comportamiento definido (fail-closed silencioso) o, si algún día
`max_attempts` se hace configurable, debe validarse como error de configuración? Recomendación:
si se expone en el schema, exigir `minimum: 1`.

---

## D8 — Entrada malformada (UTF-8 inválido) en body/URI

**Dónde:** transversal (`ngx.re`, `cjson.safe`).

**Comportamiento actual:** el comportamiento de `ngx.re`/`cjson.safe` ante bytes UTF-8 inválidos
no está decidido ni probado. Probablemente "no casa / no decodifica" (degradación segura), pero
no está fijado.

**Decisión:** confirmar que la degradación es segura (no excepción, no bypass de validación) y,
si importa, fijar un caso.

---

## Anexo — Estado de los huecos de cobertura (clase A)

Cerrados con test en esta misma tanda (no requerían decisión, solo faltaba el test):

| Hueco | Qué se fijó | Dónde |
|---|---|---|
| A1 | Prioridad real path>query>cabecera>body **end-to-end** (6 casos en conflicto) | `ExtractSoePriorityTests.cs` |
| A2 | SOE numérico sin comillas en JSON | `soe_core_spec.lua` |
| A3 | Campo sensible con valor tabla → colapsa el subárbol | `redact_spec.lua` |
| A4 | `xpassword=` sobre-redactado (**caracterización**; ligado a **D2**) | `redact_spec.lua` |
| A5 | Campo sensible repetido en form (`gsub` global) | `redact_spec.lua` |
| A6 | `maybe_decode_json` con literal `false` (guard `~= nil`) | `redact_spec.lua` |
| A7 | Truncado del body en el log a 512 KiB **end-to-end** | `FileLoggerTruncationTests.cs` |
| A9 | `on_attempt_failed` se invoca en el último intento cuando fallan todos | `check_authorization_core_spec.lua` |
| A10 | Fallback de Content-Type en check-authorization | `CheckAuthorizationDefaultContentTypeTests.cs` |

**Hueco A abierto (necesita infraestructura, no decisión):**

- **A8 — redacción del lado RESPUESTA (cabeceras/body).** `file-logger-pw` aplica el mismo
  enmascarado a `entry.response`, pero ningún test lo verifica end-to-end porque hace falta una
  respuesta con un secreto **determinista** (un `set-cookie`/token). Opciones: un endpoint
  *mock* en farmameterms que devuelva un `set-cookie`, o una aserción sobre el token real en el
  happy-path de token (dependiente de credenciales de entorno). Pendiente de montar ese soporte.

## Nota de mantenibilidad (no es una decisión)

El orden de prioridad de fuentes vive **duplicado**: en `soe_core.resolve` (probado por busted
pero **no usado en producción**) y reimplementado a mano en `extract-soe.rewrite` (el que se
ejecuta). A7... (A1) se cubrió con tests de integración, pero el arreglo de fondo es hacer que
`rewrite` **delegue en `resolve`**, para que los tests unitarios del orden tengan valor real y
no haya dos fuentes de verdad.
