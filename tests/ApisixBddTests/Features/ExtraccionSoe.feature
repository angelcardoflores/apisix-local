# language: es
@integracion
Característica: Extracción del SOE en la pasarela
  Para enrutar y validar peticiones de farmacia
  Como pasarela APISIX
  Quiero extraer el SOE de la petición o rechazarla si no aparece

  # Binding: Steps/ExtraccionSoeSteps.cs (HTTP real contra el stack Docker).
  # 290123 = SOE con formato VÁLIDO pero NO autorizado -> validate-conditions responde 403,
  #          lo que demuestra que extract-soe SÍ lo encontró (no se cortó por falta de SOE).
  # Sin SOE reconocible o con formato inválido -> 400.

  Regla: Un formato de SOE inválido se rechaza con 400

    Esquema del escenario: Formato inválido en la query
      Cuando hago un GET a "/stockfarma/algo?idFarmacia=<soe>"
      Entonces la pasarela responde 400

      Ejemplos:
        | soe     | motivo                       |
        | 990123  | provincia inexistente        |
        | 280123  | Madrid no es andaluza        |
        | 291234  | tercer dígito distinto de 0  |
        | 2901234 | siete dígitos                |

  Regla: Un SOE válido se extrae de cualquier fuente (lo confirma el 403)

    Escenario: SOE en el path
      Cuando hago un GET a "/stockfarma/290123/algo"
      Entonces la pasarela responde 403

    Escenario: SOE en la query
      Cuando hago un GET a "/stockfarma/algo?idFarmacia=290123"
      Entonces la pasarela responde 403

    Escenario: SOE en el body JSON
      Cuando hago un POST JSON a "/stockfarma/algo" con '{"soe":"290123"}'
      Entonces la pasarela responde 403

  Regla: En texto libre solo cuenta un valor pegado a un nombre conocido

    Escenario: Una fecha de 6 dígitos no se confunde con un SOE
      Cuando hago un POST JSON a "/stockfarma/algo" con '{"expDate":"290531"}'
      Entonces la pasarela responde 400

    Escenario: Un SOE incrustado en un número mayor del path no cuenta
      Cuando hago un GET a "/stockfarma/2024290999/algo"
      Entonces la pasarela responde 400
