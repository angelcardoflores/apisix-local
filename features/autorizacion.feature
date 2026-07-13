# language: es
Característica: Autorización contra farmameterms (fail-closed)
  Para no dejar pasar peticiones no autorizadas
  Como plugin check-authorization
  Quiero autorizar solo con un 200 del backend y cerrar ante la duda

  # Núcleo puro: apisix/plugins/lib/check_authorization_core.lua  (unit: busted)
  # Comportamiento en pasarela: apisix/plugins/check-authorization.lua  (integración: .NET)

  Regla: La decisión depende del estado del backend de autorización

    Escenario: Backend responde 200 -> se autoriza
      Cuando el backend de autorización responde 200
      Entonces la petición continúa hacia el upstream

    Esquema del escenario: Cualquier estado distinto de 200 -> 401
      Cuando el backend de autorización responde <estado>
      Entonces la pasarela responde 401 "Credenciales no autorizadas"

      Ejemplos:
        | estado |
        | 401    |
        | 403    |
        | 500    |

    Escenario: Sin respuesta del backend -> fail-closed 500
      Dado que el backend de autorización no responde tras los reintentos
      Entonces la pasarela responde 500 "Error interno de autorización"

  Regla: Se reintenta para drenar conexiones keepalive muertas del pool

    Escenario: Recuperación tras conexiones muertas
      Dado un pool con 2 conexiones muertas seguidas de una viva
      Cuando el plugin llama al backend con máximo 3 intentos
      Entonces obtiene un 200 al tercer intento
      Y la petición se autoriza

    Escenario: Se agotan los intentos sin respuesta
      Dado un backend que falla en el transporte en los 3 intentos
      Cuando el plugin llama al backend
      Entonces devuelve el error del último intento
      Y la pasarela responde 500
