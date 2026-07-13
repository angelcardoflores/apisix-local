using ApisixIntegrationTests.Infrastructure;

namespace ApisixIntegrationTests.Tests;

/// <summary>
/// HUECO A7 (auditoria): el truncado del body en el log a max_req_body_bytes (512 KiB por
/// defecto) estaba probado como funcion pura (redact.truncate_body) pero NUNCA end-to-end:
/// los tests grandes existentes quedan a proposito por DEBAJO de 512 KiB. Este test envia un
/// body por ENCIMA del tope, con una marca al principio y otra al final, y verifica que la
/// linea de log contiene la del principio pero NO la del final (se recorto).
/// </summary>
[TestFixture]
public class FileLoggerTruncationTests
{
    private const int MaxReqBodyBytes = 524288; // default de max_req_body_bytes en file-logger-pw

    [Test]
    public async Task BodyPorEncimaDelTope_SeTruncaEnElLog()
    {
        var startNonce = $"trunc-start-{TestConfig.RunId}";
        var endNonce = $"trunc-end-{TestConfig.RunId}";

        // > 512 KiB: la marca 'end' queda mas alla del tope y debe recortarse del log.
        var filler = new string('A', MaxReqBodyBytes + 100_000);
        var body = $$"""{"soe":"{{TestConfig.TestSoe}}","_start":"{{startNonce}}","filler":"{{filler}}","_end":"{{endNonce}}"}""";

        var response = await Http.PostJsonAsync($"{TestConfig.BaseUrl}/stockfarma/algo", body);
        Assert.That(GatewayErrors.IsGatewayBlock(response.Body), Is.False,
            $"el SOE autorizado no deberia bloquearse en el gateway. HTTP {response.Status}");

        await Task.Delay(2000);

        var logLine = await ApisixLog.FindLineAsync("notificames-*.log*", startNonce);
        Assert.That(logLine, Is.Not.Null, "la peticion deberia quedar escrita en notificames-*.log (marca de inicio)");
        Assert.That(logLine!, Does.Contain(startNonce), "la marca del PRINCIPIO deberia estar en el log");
        Assert.That(logLine!, Does.Not.Contain(endNonce),
            $"la marca del FINAL (mas alla de {MaxReqBodyBytes} bytes) deberia haberse truncado del log");
    }
}
