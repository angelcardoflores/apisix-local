using ApisixIntegrationTests.Infrastructure;

namespace ApisixIntegrationTests.Tests;

/// <summary>
/// Regresion del buffer del tail de Fluent Bit: una peticion "bulk" produce una LINEA de
/// log grande (el body compactado va en una sola linea). Con el buffer por defecto (32k)
/// el tail descartaba el fichero entero ("lines are too long. Skipping file") y NO llegaba
/// nada a Kafka. Con Buffer_Max_Size 2M la linea grande debe llegar igual.
///
/// Si alguien bajara Buffer_Max_Size (o volviera al default), este test lo cazaria.
/// </summary>
[TestFixture]
public class LargeBodyBufferTests
{
    // Buffer por defecto del tail de Fluent Bit. La linea de log debe superarlo.
    private const int DefaultTailBuffer = 32 * 1024;

    [Test]
    public async Task LineaDeLogGrande_SuperaBufferPorDefecto_LlegaAKafka()
    {
        var nonce = $"bulk-{TestConfig.RunId}";

        // Relleno para que la LINEA de log supere con holgura los 32k del buffer por
        // defecto (y quede por debajo del tope de 512 KiB de max_req_body_bytes, para que
        // no se trunque). ~60k basta.
        var filler = new string('A', 60_000);
        var body = $$"""{"soe":"{{TestConfig.TestSoe}}","_nonce":"{{nonce}}","filler":"{{filler}}"}""";

        // Ruta de negocio de NotificaMES: extract-soe (SOE en el body) + validate-conditions
        // (SOE autorizado -> pasa) + file-logger-pw. El path es de prueba; da igual la
        // respuesta del backend, lo que se prueba es que la linea grande fluye hasta Kafka.
        var response = await Http.PostJsonAsync($"{TestConfig.BaseUrl}/stockfarma/algo", body);
        Assert.That(GatewayErrors.IsGatewayBlock(response.Body), Is.False,
            $"el SOE autorizado no deberia bloquearse en el gateway. HTTP {response.Status}: {Truncate(response.Body)}");

        await Task.Delay(2000);

        var logLine = await ApisixLog.FindLineAsync("notificames-*.log*", nonce);
        Assert.That(logLine, Is.Not.Null, "la peticion grande deberia quedar escrita en notificames-*.log");
        Assert.That(logLine!.Length, Is.GreaterThan(DefaultTailBuffer),
            $"la linea de log deberia superar el buffer por defecto del tail ({DefaultTailBuffer} bytes) " +
            "-- es justo el escenario que motivo Buffer_Max_Size");

        var foundInKafka = await KafkaHelper.CountMatchingAsync("logs-notificames", nonce, TimeSpan.FromSeconds(25));
        Assert.That(foundInKafka, Is.EqualTo(1),
            "con el buffer ampliado, la linea grande deberia llegar (exactamente una vez) a logs-notificames");
    }

    private static string Truncate(string s) => s.Length > 300 ? s[..300] + "..." : s;
}
