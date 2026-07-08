using System.Text.RegularExpressions;
using ApisixIntegrationTests.Infrastructure;

namespace ApisixIntegrationTests.Tests;

/// <summary>
/// El test que pidio el usuario explicitamente: para una peticion dada, comprobar el
/// RECORRIDO COMPLETO -- pasa por todos los plugins de la ruta, se escribe en el log de
/// APISIX, Fluent Bit lee esa linea y termina llegando a Kafka -- con un nonce unico
/// para poder rastrear la MISMA peticion en cada eslabon de la cadena.
///
/// Se cubren tres formas de pipeline distintas para no depender de una sola:
///   1. NFV ping        -> solo file-logger-pw (sin extract-soe/validate-conditions).
///   2. Ruta de negocio -> extract-soe + validate-conditions + file-logger-pw.
///   3. registrarActividad -> extract-soe + validate-conditions + strip-json-fields
///      (antes de proxiar) + file-logger-pw con snapshot_original_body.
/// </summary>
[TestFixture]
public class FullPipelineTraceabilityTests
{
    private static readonly TimeSpan KafkaWaitTimeout = TimeSpan.FromSeconds(20);

    [Test]
    public async Task Nfv_Ping_RecorreFileLoggerYLlegaAKafka()
    {
        var nonce = $"trace-ping-{TestConfig.RunId}";

        // Paso 1: la peticion pasa por el pipeline (route nfv-ping: solo file-logger-pw)
        // y llega al backend real (con o sin autenticacion valida, eso es indiferente aqui).
        var response = await Http.GetAsync($"{TestConfig.BaseUrl}/verify/3.0/pingsingle?_test={nonce}");
        Assert.That(response.Reached, Is.True, "Paso 1 (pipeline+proxy): la peticion deberia llegar al backend real");

        // Paso 2: file-logger-pw escribe la peticion en nfv-*.log.
        await Task.Delay(2000);
        var logLine = await ApisixLog.FindLineAsync("nfv-*.log*", nonce);
        Assert.That(logLine, Is.Not.Null, "Paso 2 (file-logger-pw): la peticion deberia quedar escrita en nfv-*.log");

        // Paso 3: Fluent Bit ha leido esa linea y la ha publicado en el topic Kafka logs-nfv.
        var foundInKafka = await KafkaHelper.CountMatchingAsync("logs-nfv", nonce, KafkaWaitTimeout);
        Assert.That(foundInKafka, Is.EqualTo(1), "Paso 3 (Fluent Bit -> Kafka): la linea deberia llegar exactamente una vez al topic logs-nfv");
    }

    [Test]
    public async Task RutaDeNegocio_ExtractSoeValidateConditionsLogYKafka()
    {
        var nonce = $"trace-business-{TestConfig.RunId}";

        // Paso 1: extract-soe encuentra el SOE en la query string.
        // Paso 2: validate-conditions acepta el SOE (autorizado) y deja pasar la peticion.
        // Paso 3: la peticion llega al backend real de NotificaMES.
        var response = await Http.GetAsync(
            $"{TestConfig.BaseUrl}/stockfarma/farmacia/ping/idFarmacia/{TestConfig.TestSoe}?swGestion=TestSW1.0&_test={nonce}");
        // 400/403 tambien pueden venir del backend real (su propio negocio), asi que se
        // distingue por CONTENIDO del mensaje, no por el codigo HTTP crudo (Pasos 1 y 2
        // son "no bloqueado por NUESTROS plugins", no "el backend dijo que si").
        Assert.That(GatewayErrors.IsGatewayBlock(response.Body), Is.False,
            $"Paso 1-2 (extract-soe/validate-conditions): no deberian bloquear con SOE autorizado. HTTP {response.Status}: {response.Body}");
        Assert.That(GatewayErrors.ReachedRealBackend(response), Is.True, $"Paso 3 (proxy): HTTP {response.Status}: {response.Body}");

        // Paso 4: file-logger-pw escribe la peticion en notificames-*.log.
        await Task.Delay(2000);
        var logLine = await ApisixLog.FindLineAsync("notificames-*.log*", nonce);
        Assert.That(logLine, Is.Not.Null, "Paso 4 (file-logger-pw): la peticion deberia quedar escrita en notificames-*.log");

        // Paso 5: Fluent Bit ha leido esa linea y la ha publicado en el topic Kafka logs-notificames.
        var foundInKafka = await KafkaHelper.CountMatchingAsync("logs-notificames", nonce, KafkaWaitTimeout);
        Assert.That(foundInKafka, Is.EqualTo(1), "Paso 5 (Fluent Bit -> Kafka): la linea deberia llegar exactamente una vez al topic logs-notificames");
    }

    [Test]
    public async Task RegistrarActividad_ExtractSoeValidateConditionsStripJsonFieldsLogYKafka()
    {
        var nonce = $"trace-strip-{TestConfig.RunId}";
        var body = $$"""{"soe":"{{TestConfig.TestSoe}}","precio":9.99,"identificadoresProducto":["123"],"hojaHCP":"x","_nonce":"{{nonce}}"}""";

        // Pasos 1-3: extract-soe + validate-conditions + before_proxy (strip-json-fields)
        // se ejecutan y la peticion llega al RMEP real.
        var response = await Http.PostJsonAsync($"{TestConfig.BaseUrl}/rmep/registrarActividad", body);
        Assert.That(GatewayErrors.IsGatewayBlock(response.Body), Is.False,
            $"Paso 1-2 (extract-soe/validate-conditions): el SOE autorizado no deberia bloquearse en el gateway. HTTP {response.Status}: {response.Body}");
        Assert.That(response.Reached, Is.True, "Paso 3 (before_proxy + proxy): deberia llegar al RMEP real");

        // Paso 4: file-logger-pw escribe la peticion en rmep-*.log, CONSERVANDO (via
        // snapshot_original_body) los campos que strip-json-fields quito antes de proxiar.
        await Task.Delay(2000);
        var logLine = await ApisixLog.FindLineAsync("rmep-*.log*", nonce);
        Assert.That(logLine, Is.Not.Null, "Paso 4 (file-logger-pw): la peticion deberia quedar escrita en rmep-*.log");
        Assert.That(logLine, Does.Contain("hojaHCP"), "Paso 4b (snapshot_original_body): el log deberia conservar 'hojaHCP' pese al recorte");

        // Paso 5: Fluent Bit ha leido esa linea y la ha publicado en el topic Kafka logs-rmep.
        var foundInKafka = await KafkaHelper.CountMatchingAsync("logs-rmep", nonce, KafkaWaitTimeout);
        Assert.That(foundInKafka, Is.EqualTo(1), "Paso 5 (Fluent Bit -> Kafka): la linea deberia llegar exactamente una vez al topic logs-rmep");
    }

    /// <summary>
    /// El pipeline es at-least-once (ver ComponentResilienceTests): la red de seguridad
    /// contra duplicados aguas abajo es que cada peticion lleve una clave unica hasta
    /// Kafka. Esto lo aporta la regla global 'request-id' (apisix.yaml) -- este test
    /// comprueba que esa clave realmente llega distinta por peticion y propaga intacta
    /// hasta el mensaje en Kafka, no solo que el header exista en la respuesta.
    /// </summary>
    [Test]
    public async Task CadaPeticion_TieneXRequestIdUnicoQuePropagaHastaKafka()
    {
        var nonceA = $"trace-reqid-a-{TestConfig.RunId}";
        var nonceB = $"trace-reqid-b-{TestConfig.RunId}";

        await Http.GetAsync($"{TestConfig.BaseUrl}/verify/3.0/pingsingle?_test={nonceA}");
        await Http.GetAsync($"{TestConfig.BaseUrl}/verify/3.0/pingsingle?_test={nonceB}");

        await Task.Delay(2000);
        var logLineA = await ApisixLog.FindLineAsync("nfv-*.log*", nonceA);
        var logLineB = await ApisixLog.FindLineAsync("nfv-*.log*", nonceB);
        Assert.That(logLineA, Is.Not.Null, "la peticion A deberia quedar escrita en el log");
        Assert.That(logLineB, Is.Not.Null, "la peticion B deberia quedar escrita en el log");

        var requestIdA = ExtractRequestId(logLineA!);
        var requestIdB = ExtractRequestId(logLineB!);
        Assert.That(requestIdA, Is.Not.Null.And.Not.Empty,
            "el log deberia incluir x-request-id (global_rules -> plugin request-id en apisix.yaml)");
        Assert.That(requestIdB, Is.Not.Null.And.Not.Empty,
            "el log deberia incluir x-request-id (global_rules -> plugin request-id en apisix.yaml)");
        Assert.That(requestIdA, Is.Not.EqualTo(requestIdB),
            "cada peticion deberia recibir un x-request-id distinto: es la clave de deduplicacion aguas abajo");

        // La propia clave de deduplicacion (no el nonce) deberia bastar para encontrar la
        // linea en Kafka: es justo lo que usaria un consumidor real para deduplicar.
        var foundInKafka = await KafkaHelper.CountMatchingAsync("logs-nfv", requestIdA!, KafkaWaitTimeout);
        Assert.That(foundInKafka, Is.EqualTo(1), "el x-request-id deberia propagar intacto hasta el mensaje en Kafka");
    }

    private static string? ExtractRequestId(string logLine)
    {
        var match = Regex.Match(logLine, "\"x-request-id\":\"([0-9a-fA-F-]{36})\"");
        return match.Success ? match.Groups[1].Value : null;
    }
}
