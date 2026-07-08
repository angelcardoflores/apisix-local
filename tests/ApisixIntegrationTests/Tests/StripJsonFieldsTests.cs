using ApisixIntegrationTests.Infrastructure;

namespace ApisixIntegrationTests.Tests;

/// <summary>
/// Plugin strip-json-fields en /rmep/registrarActividad con SOE AUTORIZADO: validate-conditions
/// da 200, asi que la peticion llega a before_proxy (donde se recortan precio/
/// identificadoresProducto/hojaHCP) y al RMEP real. Sin un access_token real de RMEP el
/// backend rechaza con 400 "Token no valido" ANTES de registrar nada -- comprobado en
/// preproduccion -- asi que esta prueba es siempre de solo lectura del pipeline, nunca
/// crea actividad real.
/// </summary>
[TestFixture]
public class StripJsonFieldsTests
{
    [Test]
    public async Task RegistrarActividad_ConSoeAutorizado_LlegaAlRmepReal()
    {
        var nonce = $"strip-{TestConfig.RunId}";
        var body = $$"""{"soe":"{{TestConfig.TestSoe}}","precio":9.99,"identificadoresProducto":["123"],"hojaHCP":"x","_nonce":"{{nonce}}"}""";

        var result = await Http.PostJsonAsync($"{TestConfig.BaseUrl}/rmep/registrarActividad", body);
        Assert.That(result.Reached, Is.True, result.Body);

        await Task.Delay(2000);
        var logLine = await ApisixLog.FindLineAsync("rmep-*.log*", nonce);

        Assert.That(logLine, Is.Not.Null, $"no se encontro la linea con nonce {nonce} en rmep-*.log");
        Assert.That(logLine, Does.Contain("\"precio\":9.99"), "snapshot_original_body deberia conservar 'precio' pese al recorte de strip-json-fields");
        Assert.That(logLine, Does.Contain("identificadoresProducto"), "snapshot_original_body deberia conservar 'identificadoresProducto'");
        Assert.That(logLine, Does.Contain("hojaHCP"), "snapshot_original_body deberia conservar 'hojaHCP'");
    }

    [Test]
    public async Task RegistrarActividad_ConBodyGrande_SnapshotConservaOriginalDesdeFicheroTemporal()
    {
        // Body > client_body_buffer_size (~16k): nginx lo vuelca a un fichero temporal y
        // ngx.req.get_body_data() devuelve nil. El snapshot robusto (capture_req_body) debe
        // leerlo del fichero para conservar el original pese al recorte de strip-json-fields.
        var nonce = $"strip-big-{TestConfig.RunId}";
        var filler = new string('A', 20_000);
        var body = $$"""{"soe":"{{TestConfig.TestSoe}}","precio":9.99,"identificadoresProducto":["123"],"hojaHCP":"x","_nonce":"{{nonce}}","filler":"{{filler}}"}""";

        var result = await Http.PostJsonAsync($"{TestConfig.BaseUrl}/rmep/registrarActividad", body);
        Assert.That(result.Reached, Is.True, result.Body);

        await Task.Delay(2000);
        var logLine = await ApisixLog.FindLineAsync("rmep-*.log*", nonce);

        Assert.That(logLine, Is.Not.Null, $"no se encontro la linea con nonce {nonce} en rmep-*.log");
        Assert.That(logLine!.Length, Is.GreaterThan(16 * 1024),
            "el body deberia haberse volcado a fichero temporal (>16k) y aun asi loguearse entero");
        Assert.That(logLine, Does.Contain("\"precio\":9.99"),
            "el snapshot deberia conservar 'precio' incluso con el body volcado a fichero temporal");
    }
}
