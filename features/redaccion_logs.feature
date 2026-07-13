# language: es
Característica: Redacción de datos sensibles en el log de auditoría
  Para no filtrar secretos al pipeline de Kafka
  Como plugin file-logger-pw
  Quiero enmascarar cabeceras y campos sensibles antes de escribir el log

  # Núcleo puro: apisix/plugins/lib/redact.lua  (unit: busted)
  # Comportamiento en pasarela: apisix/plugins/file-logger-pw.lua  (integración: .NET)

  Regla: Las cabeceras sensibles se enmascaran; el resto se conserva

    Esquema del escenario: Enmascarado de cabecera
      Dado una cabecera "<cabecera>" con valor "secreto"
      Cuando se registra la petición
      Entonces en el log "<cabecera>" vale "<resultado>"

      Ejemplos:
        | cabecera            | resultado  |
        | Authorization       | [REDACTED] |
        | Proxy-Authorization | [REDACTED] |
        | Cookie              | [REDACTED] |
        | Set-Cookie          | [REDACTED] |
        | X-Request-Id        | secreto    |

    Escenario: No se crea una cabecera sensible que no venía
      Dado una petición sin cabecera "Cookie"
      Cuando se registra la petición
      Entonces el log no contiene la clave "Cookie"

  Regla: Los campos sensibles se enmascaran en JSON (recursivo, arrays, case-insensitive) y en formularios

    Esquema del escenario: Campo sensible en el cuerpo
      Dado un cuerpo <tipo> "<entrada>"
      Cuando se registra la petición
      Entonces el cuerpo del log es "<salida>"

      Ejemplos:
        | tipo | entrada                         | salida                                  |
        | JSON | {"password":"1234"}             | {"password":"[REDACTED]"}               |
        | JSON | {"Client_Secret":"abc"}         | {"Client_Secret":"[REDACTED]"}          |
        | JSON | {"access_token":"t"}            | {"access_token":"[REDACTED]"}           |
        | JSON | {"cred":{"refresh_token":"r"}}  | {"cred":{"refresh_token":"[REDACTED]"}} |
        | form | user=ana&password=1234          | user=ana&password=[REDACTED]            |

    Escenario: Un cuerpo sin campos sensibles no se toca
      Dado un cuerpo JSON "{"total":2,"cn":"12345"}"
      Cuando se registra la petición
      Entonces el cuerpo del log es "{"total":2,"cn":"12345"}"

  Regla: El log conserva el cuerpo ORIGINAL aunque before_proxy lo modifique

    Escenario: Snapshot del cuerpo antes de reescribir
      Dado un cuerpo original {"password":"1234","x":1}
      Y que before_proxy elimina el campo "x" antes del upstream
      Cuando se registra la petición
      Entonces el log refleja el cuerpo original con "password" enmascarado

  Regla: Los cuerpos muy grandes se truncan en el log

    Escenario: Cuerpo por encima del tope
      Dado un cuerpo de 2 MB
      Cuando se registra la petición
      Entonces el cuerpo del log queda truncado al tamaño máximo configurado
