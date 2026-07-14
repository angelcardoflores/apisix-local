using ApisixIntegrationTests.Infrastructure;

namespace ApisixIntegrationTests.Tests;

/// <summary>
/// Servicio RecetaVeterinaria (Nodofarma Veterinaria / Prescrivet), rutas /prescrivet/*.
/// Mismo pipeline que REP: extract-soe (path/query/body) + validate-conditions
/// (Service=RecetaVeterinaria) + check-authorization en el token. Se usa RejectedSoe
/// (formato valido pero no autorizado) para provocar el 403 de validate-conditions sin
/// tocar el backend real; el token con creds falsas para el fail-closed de check-authorization.
/// </summary>
[TestFixture]
public class RecetaVeterinariaTests
{
    [Test]
    public async Task PrescriptionSinPharmacyId_Devuelve400()
    {
        var r = await Http.GetAsync($"{TestConfig.BaseUrl}/prescrivet/prescription?prescriptioncode=X");
        Assert.That(r.Status, Is.EqualTo(400), r.Body);
    }

    [Test]
    public async Task PrescriptionConSoeRechazadoEnQuery_ValidaServicioVeterinario_403()
    {
        var r = await Http.GetAsync($"{TestConfig.BaseUrl}/prescrivet/prescription?prescriptioncode=X&pharmacyid={TestConfig.RejectedSoe}");
        Assert.That(r.Status, Is.EqualTo(403), r.Body);
    }

    [Test]
    public async Task NewcodeConSoeRechazadoEnQuery_403()
    {
        var r = await Http.GetAsync($"{TestConfig.BaseUrl}/prescrivet/newcode?prescriptioncode=X&pharmacyid={TestConfig.RejectedSoe}");
        Assert.That(r.Status, Is.EqualTo(403), r.Body);
    }

    [Test]
    public async Task DispenseConSoeEnElPathRechazado_403()
    {
        // SOE en el PATH (/dispense/{pharmacyid}); extract-soe lo saca del path, sin parsear
        // el multipart. RejectedSoe -> validate-conditions 403.
        var r = await Http.PostFormAsync($"{TestConfig.BaseUrl}/prescrivet/dispense/{TestConfig.RejectedSoe}",
            new Dictionary<string, string>());
        Assert.That(r.Status, Is.EqualTo(403), r.Body);
    }

    [Test]
    public async Task ModifyConSoeEnElPathRechazado_403()
    {
        var r = await Http.PostFormAsync($"{TestConfig.BaseUrl}/prescrivet/modify/{TestConfig.RejectedSoe}",
            new Dictionary<string, string>());
        Assert.That(r.Status, Is.EqualTo(403), r.Body);
    }

    [Test]
    public async Task TokenConCredencialesFalsas_FailClosed()
    {
        var body = new Dictionary<string, string>
        {
            ["grant_type"] = "password",
            ["username"] = "fake",
            ["password"] = "fake",
            ["scope"] = "x",
            ["pharmacy"] = TestConfig.TestSoe,
        };
        var r = await Http.PostFormAsync($"{TestConfig.BaseUrl}/prescrivet/api/oauth/token", body);

        // 401 = farmameterms rechaza (normal). 500 = timeout puntual llamando a farmameterms.
        Assert.That(r.Status, Is.EqualTo(401).Or.EqualTo(500), r.Body);
    }

    [Test]
    public async Task RefreshEsPassthrough_LlegaAlBackendReal()
    {
        var body = new Dictionary<string, string>
        {
            ["grant_type"] = "refresh_token",
            ["refresh_token"] = $"fake-{TestConfig.RunId}",
        };
        var r = await Http.PostFormAsync($"{TestConfig.BaseUrl}/prescrivet/api/oauth/refresh", body);

        if (GatewayErrors.IsBackendConnectivityFailure(r))
        {
            Assert.Inconclusive($"Sin conectividad con el backend veterinario real: HTTP {r.Status}: {r.Body}");
        }
        Assert.That(GatewayErrors.IsGatewayBlock(r.Body), Is.False,
            $"el refresh (passthrough) no deberia cortarse en el gateway. HTTP {r.Status}: {r.Body}");
    }

    [Test]
    public async Task PharmacyIdDeProvinciaNoAndaluza_Devuelve400()
    {
        // El servicio veterinario es NACIONAL, pero extract-soe solo reconoce las 8 provincias
        // andaluzas. Para este colegio (solo recibe de Andalucia) es correcto; este test
        // DOCUMENTA ese limite: 280123 (Madrid) no se reconoce como SOE -> 400.
        var r = await Http.GetAsync($"{TestConfig.BaseUrl}/prescrivet/prescription?prescriptioncode=X&pharmacyid=280123");
        Assert.That(r.Status, Is.EqualTo(400), r.Body);
    }
}
