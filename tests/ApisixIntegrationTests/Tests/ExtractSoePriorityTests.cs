using ApisixIntegrationTests.Infrastructure;

namespace ApisixIntegrationTests.Tests;

/// <summary>
/// HUECO A1 (auditoria): la prioridad REAL de fuentes del SOE (path > query > cabecera >
/// body) solo estaba probada a nivel unitario sobre soe_core.resolve... que NO se ejecuta
/// en produccion: extract-soe.rewrite reimplementa la cadena por su cuenta. Un cambio que
/// rompiera el orden en el plugin real pasaria verde en busted. Estos tests fijan el orden
/// contra el gateway VIVO, con dos fuentes en conflicto.
///
/// Discriminador: TestSoe (290999) esta AUTORIZADO -> validate-conditions 200 -> NO 403.
/// RejectedSoe (290123) tiene formato valido pero NO esta autorizado -> 403. Poniendo el
/// autorizado en la fuente de MAYOR prioridad y el rechazado en la menor (y viceversa),
/// el 403/no-403 revela que fuente gano.
/// </summary>
[TestFixture]
public class ExtractSoePriorityTests
{
    private static string Body(string soe) => $$"""{"soe":"{{soe}}"}""";

    // ---- path > query ----
    [Test]
    public async Task PathGanaAQuery_AutorizadoEnPath_NoBloquea()
    {
        var r = await Http.GetAsync($"{TestConfig.BaseUrl}/stockfarma/{TestConfig.TestSoe}/algo?idFarmacia={TestConfig.RejectedSoe}");
        Assert.That(r.Status, Is.Not.EqualTo(403), $"deberia ganar el SOE del path ({TestConfig.TestSoe}). {r.Body}");
    }

    [Test]
    public async Task PathGanaAQuery_RechazadoEnPath_Bloquea403()
    {
        var r = await Http.GetAsync($"{TestConfig.BaseUrl}/stockfarma/{TestConfig.RejectedSoe}/algo?idFarmacia={TestConfig.TestSoe}");
        Assert.That(r.Status, Is.EqualTo(403), $"deberia ganar el SOE del path ({TestConfig.RejectedSoe} -> 403). {r.Body}");
    }

    // ---- query > body ----
    [Test]
    public async Task QueryGanaABody_AutorizadoEnQuery_NoBloquea()
    {
        var r = await Http.PostJsonAsync($"{TestConfig.BaseUrl}/stockfarma/algo?idFarmacia={TestConfig.TestSoe}", Body(TestConfig.RejectedSoe));
        Assert.That(r.Status, Is.Not.EqualTo(403), $"deberia ganar el SOE de la query ({TestConfig.TestSoe}). {r.Body}");
    }

    [Test]
    public async Task QueryGanaABody_RechazadoEnQuery_Bloquea403()
    {
        var r = await Http.PostJsonAsync($"{TestConfig.BaseUrl}/stockfarma/algo?idFarmacia={TestConfig.RejectedSoe}", Body(TestConfig.TestSoe));
        Assert.That(r.Status, Is.EqualTo(403), $"deberia ganar el SOE de la query ({TestConfig.RejectedSoe} -> 403). {r.Body}");
    }

    // ---- cabecera > body ----
    [Test]
    public async Task CabeceraGanaABody_AutorizadoEnCabecera_NoBloquea()
    {
        var headers = new Dictionary<string, string> { ["idFarmacia"] = TestConfig.TestSoe };
        var r = await Http.PostJsonAsync($"{TestConfig.BaseUrl}/stockfarma/algo", Body(TestConfig.RejectedSoe), headers);
        Assert.That(r.Status, Is.Not.EqualTo(403), $"deberia ganar el SOE de la cabecera ({TestConfig.TestSoe}). {r.Body}");
    }

    [Test]
    public async Task CabeceraGanaABody_RechazadoEnCabecera_Bloquea403()
    {
        var headers = new Dictionary<string, string> { ["idFarmacia"] = TestConfig.RejectedSoe };
        var r = await Http.PostJsonAsync($"{TestConfig.BaseUrl}/stockfarma/algo", Body(TestConfig.TestSoe), headers);
        Assert.That(r.Status, Is.EqualTo(403), $"deberia ganar el SOE de la cabecera ({TestConfig.RejectedSoe} -> 403). {r.Body}");
    }
}
