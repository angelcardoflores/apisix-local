# Criterios de aceptación (Gherkin)

Especificación **viva** del comportamiento de los plugins de la pasarela, escrita
*outside-in*: la tabla de `Ejemplos:` es la fuente de verdad del requisito, y los
tests existentes son solo *bindings* que la comprueban. Idioma: español (`# language: es`).

## Features

| Feature | Regla de negocio | Núcleo puro (unit / busted) | Comportamiento en pasarela (integración / .NET) |
|---|---|---|---|
| [`extraccion_soe.feature`](extraccion_soe.feature) | Extraer el SOE o rechazar (400) | `apisix/plugins/lib/soe_core.lua` | `apisix/plugins/extract-soe.lua` |
| [`redaccion_logs.feature`](redaccion_logs.feature) | No filtrar secretos al log | `apisix/plugins/lib/redact.lua` | `apisix/plugins/file-logger-pw.lua` |
| [`autorizacion.feature`](autorizacion.feature) | Fail-closed + reintentos | `apisix/plugins/lib/check_authorization_core.lua` | `apisix/plugins/check-authorization.lua` |

## Doble binding por capa

Cada `.feature` describe **un comportamiento**, no un fichero. Sus escenarios se
enganchan a **una de dos capas** según lo que afirmen:

- **Escenarios puros** (validación de un valor, redacción de una cadena, política de
  reintentos): binding a los módulos `lib/*_core.lua` mediante los specs `busted`
  (`apisix/plugins/spec/*_spec.lua`, ejecutables con `tests/lua-unit/run-tests.sh`).
- **Escenarios de pasarela** ("la pasarela responde 400/401/500", snapshot del body):
  binding al stack vivo mediante la suite de integración .NET
  (`tests/ApisixIntegrationTests`).

Así el requisito es trazable en ambos sentidos: de la fila de la tabla al test, y del
test al criterio de aceptación acordado.

## Estado actual

Estos `.feature` documentan el comportamiento **ya cubierto** por los 90 unit tests
(busted) y los 80 tests de integración (.NET) de la rama `feature/plugins-tdd`. No hay
todavía un *runner* Gherkin conectado; si se quisiera, las opciones naturales serían
`busted` para los escenarios puros y `godog`/`behave`/`SpecFlow` para los de integración.
