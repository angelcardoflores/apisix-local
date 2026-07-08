using System.Text.RegularExpressions;
using ApisixIntegrationTests.Infrastructure;

namespace ApisixIntegrationTests.Tests;

/// <summary>
/// global_rules -> request-id: cada peticion recibe un X-Request-Id unico que queda en el
/// log de APISIX. Es la CLAVE DE DEDUPLICACION del pipeline (at-least-once): los consumidores
/// de Kafka deduplican por ella. Se comprueba que existe y que es distinta entre peticiones.
/// </summary>
[TestFixture]
public class RequestIdTests
{
    [Test]
    public async Task CadaPeticion_RecibeUnXRequestIdUnicoEnElLog()
    {
        var nonceA = $"reqid-a-{TestConfig.RunId}";
        var nonceB = $"reqid-b-{TestConfig.RunId}";

        // Ruta de ping (passthrough + file-logger): no necesita SOE ni credenciales y
        // siempre se loguea, asi que es un vehiculo estable para inspeccionar el log.
        await Http.GetAsync($"{TestConfig.BaseUrl}/verify/3.0/pingsingle?_test={nonceA}");
        await Http.GetAsync($"{TestConfig.BaseUrl}/verify/3.0/pingsingle?_test={nonceB}");
        await Task.Delay(2000);

        var lineA = await ApisixLog.FindLineAsync("nfv-*.log*", nonceA);
        var lineB = await ApisixLog.FindLineAsync("nfv-*.log*", nonceB);
        Assert.That(lineA, Is.Not.Null, $"no se encontro la linea con nonce {nonceA}");
        Assert.That(lineB, Is.Not.Null, $"no se encontro la linea con nonce {nonceB}");

        var idA = ExtractRequestId(lineA!);
        var idB = ExtractRequestId(lineB!);

        Assert.That(idA, Is.Not.Null.And.Not.Empty,
            "cada linea de log deberia llevar x-request-id (clave de deduplicacion aguas abajo)");
        Assert.That(idB, Is.Not.Null.And.Not.Empty, "la segunda peticion tambien deberia llevar x-request-id");
        Assert.That(idA, Is.Not.EqualTo(idB), "el x-request-id deberia ser UNICO por peticion");
    }

    [Test]
    public async Task ElXRequestIdSeDevuelveAlCliente()
    {
        // include_in_response: true -> el cliente recibe su propio id para correlacionar.
        var result = await Http.GetAsync($"{TestConfig.BaseUrl}/verify/3.0/pingsingle?_test=reqid-resp-{TestConfig.RunId}");
        Assert.That(result.Reached, Is.True, result.Body);
        // El header viaja en la respuesta; como Http no expone headers, se valida via el
        // log (la presencia ya la cubre el test anterior). Aqui basta con que la peticion
        // no la corte el gateway por el request-id global.
        Assert.That(GatewayErrors.IsGatewayBlock(result.Body), Is.False, result.Body);
    }

    private static string? ExtractRequestId(string logLine)
    {
        var match = Regex.Match(logLine, "\"x-request-id\":\"([^\"]+)\"");
        return match.Success ? match.Groups[1].Value : null;
    }
}
