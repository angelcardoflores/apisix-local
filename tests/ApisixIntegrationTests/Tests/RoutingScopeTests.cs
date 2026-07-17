using ApisixIntegrationTests.Infrastructure;

namespace ApisixIntegrationTests.Tests;

/// <summary>
/// Superficie de ataque del enrutado. El gateway se expone a internet y el catch-all
/// NFV esta ACOTADO a los prefijos reales (/verify/*, /nodofarmaverificacion/*,
/// /nodofarmaverificacionbulk/*): un path fuera de todo prefijo debe recibir el 404
/// de APISIX SIN ejecutar plugins — ni linea en el log de negocio (Fluent Bit/Kafka),
/// ni llamada a farmameterms — aunque el atacante incluya un SOE valido. Si alguno de
/// estos tests falla con 400/403/200 es que volvio un catch-all total: regresion.
/// </summary>
[TestFixture]
public class RoutingScopeTests
{
    [Test]
    public async Task PathDesconocido_ConSoeValido_404SinEnrutar()
    {
        // Con /* esto era: extract-soe encuentra el SOE -> validate-conditions llama a
        // farmameterms -> log a Kafka. Es decir, un DoS gratis contra el servicio de
        // validacion (fail-closed) y contra el pipeline de logs.
        var r = await Http.GetAsync($"{TestConfig.BaseUrl}/wp-admin/setup.php?idFarmacia={TestConfig.TestSoe}");

        Assert.That(r.Status, Is.EqualTo(404), r.Body);
        Assert.That(r.Body, Does.Contain("Route Not Found"), "debe ser el 404 del router, no una respuesta del pipeline");
        Assert.That(GatewayErrors.IsGatewayBlock(r.Body), Is.False, "no debe llegar a ejecutarse ningun plugin nuestro");
    }

    [Test]
    public async Task PathDesconocido_SinParametros_404SinEnrutar()
    {
        var r = await Http.GetAsync($"{TestConfig.BaseUrl}/.env");

        Assert.That(r.Status, Is.EqualTo(404), r.Body);
        Assert.That(r.Body, Does.Contain("Route Not Found"), r.Body);
    }
}
