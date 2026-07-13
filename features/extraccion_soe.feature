# language: es
Característica: Extracción del SOE (código de farmacia andaluza)
  Para enrutar y validar peticiones de farmacia
  Como pasarela APISIX
  Quiero extraer el SOE de la petición o rechazarla si no aparece

  # Núcleo puro: apisix/plugins/lib/soe_core.lua  (unit: busted)
  # Comportamiento en pasarela: apisix/plugins/extract-soe.lua  (integración: .NET)

  Antecedentes:
    Dado que los nombres de parámetro conocidos son "soe, idFarmacia, pharmacy, pharmacyCode"

  Regla: Un SOE válido es provincia andaluza + "0" + 3 dígitos (6 en total)

    Esquema del escenario: Validación de un valor aislado
      Cuando valido el SOE "<valor>"
      Entonces el resultado es <válido>

      Ejemplos:
        | valor  | válido | motivo                            |
        | 290123 | true   | Málaga                            |
        | 410000 | true   | Sevilla                           |
        | 040999 | true   | Almería                           |
        | 291123 | false  | 3er dígito distinto de 0          |
        | 280123 | false  | Madrid no es provincia andaluza   |
        | 990123 | false  | provincia inexistente             |
        | 29012  | false  | longitud distinta de 6            |
        |        | false  | vacío                             |

  Regla: El SOE gana por orden de fuente path -> query -> cabecera -> body

    Escenario: El path tiene prioridad sobre el body
      Dado un path "/stockfarma/290123/algo"
      Y un body JSON {"idFarmacia":"410555"}
      Cuando la pasarela procesa la petición
      Entonces el SOE extraído es "290123"

    Escenario: La query gana al body
      Dado un path "/preno/ping"
      Y una query "?soe=290123"
      Y un body JSON {"idFarmacia":"410555"}
      Cuando la pasarela procesa la petición
      Entonces el SOE extraído es "290123"

    Escenario: La cabecera aporta el SOE si no está en path ni query
      Dado una cabecera "pharmacyCode" con valor "290123"
      Cuando la pasarela procesa la petición
      Entonces el SOE extraído es "290123"

  Regla: En texto libre solo se extrae un valor pegado a un nombre conocido

    Escenario: Una fecha de 6 dígitos NO se confunde con un SOE
      Dado un body JSON {"expDate":"290531","total":2}
      Cuando la pasarela procesa la petición
      Entonces no se extrae ningún SOE
      Y la pasarela responde 400

    Escenario: Un SOE incrustado en un número mayor del path no cuenta
      Dado un path "/stockfarma/2024290123/x"
      Cuando la pasarela procesa la petición
      Entonces la pasarela responde 400

  Regla: Sin SOE la petición se rechaza (fail-closed a nivel de enrutado)

    Escenario: Petición sin ningún SOE reconocible
      Dado un path "/stockfarma/getInfoCn"
      Y un body vacío
      Cuando la pasarela procesa la petición
      Entonces la pasarela responde 400 "No se ha podido extraer el SOE de la petición"
