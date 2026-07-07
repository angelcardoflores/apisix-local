using ApisixIntegrationTests.Infrastructure;

namespace ApisixIntegrationTests.Tests;

/// <summary>
/// Plugin extract-soe: las 4 fuentes del SOE (path/query/header/body) y la validacion
/// de formato. Usa $RejectedSoe para no tocar el backend real (403 de validate-conditions
/// confirma que extract-soe SI encontro el SOE); el ultimo caso usa $TestSoe para
/// demostrar que, con un SOE autorizado, la peticion llega de verdad al backend.
/// </summary>
[TestFixture]
public class ExtractSoeTests
{
    [Test]
    public async Task SinSoeEnNingunSitio_Devuelve400()
    {
        var result = await Http.GetAsync($"{TestConfig.BaseUrl}/stockfarma/algo");
        Assert.That(result.Status, Is.EqualTo(400), result.Body);
    }

    [Test]
    public async Task SoeEnElPath_PasaDeExtractSoe()
    {
        var result = await Http.GetAsync($"{TestConfig.BaseUrl}/stockfarma/{TestConfig.RejectedSoe}/algo");
        Assert.That(result.Status, Is.EqualTo(403), result.Body);
    }

    [Test]
    public async Task SoeEnQueryString_PasaDeExtractSoe()
    {
        var result = await Http.GetAsync($"{TestConfig.BaseUrl}/stockfarma/algo?idFarmacia={TestConfig.RejectedSoe}");
        Assert.That(result.Status, Is.EqualTo(403), result.Body);
    }

    [Test]
    public async Task SoeEnCabecera_PasaDeExtractSoe()
    {
        var result = await Http.GetAsync($"{TestConfig.BaseUrl}/stockfarma/algo",
            new Dictionary<string, string> { ["idFarmacia"] = TestConfig.RejectedSoe });
        Assert.That(result.Status, Is.EqualTo(403), result.Body);
    }

    [Test]
    public async Task SoeEnBodyJson_PasaDeExtractSoe()
    {
        var result = await Http.PostJsonAsync($"{TestConfig.BaseUrl}/stockfarma/algo",
            $$"""{"soe":"{{TestConfig.RejectedSoe}}"}""");
        Assert.That(result.Status, Is.EqualTo(403), result.Body);
    }

    [Test]
    public async Task SoeEnBodyForm_PasaDeExtractSoe()
    {
        var result = await Http.PostFormAsync($"{TestConfig.BaseUrl}/stockfarma/algo",
            new Dictionary<string, string> { ["soe"] = TestConfig.RejectedSoe });
        Assert.That(result.Status, Is.EqualTo(403), result.Body);
    }

    [TestCase("990123", TestName = "SoeConProvinciaNoAndaluza_Devuelve400")]
    [TestCase("2901234", TestName = "SoeDeSieteDigitos_Devuelve400")]
    public async Task SoeConFormatoInvalido_Devuelve400(string soe)
    {
        var result = await Http.GetAsync($"{TestConfig.BaseUrl}/stockfarma/algo?idFarmacia={soe}");
        Assert.That(result.Status, Is.EqualTo(400), result.Body);
    }

    [Test]
    public async Task SoeAutorizado_NoSeCortaEnElGateway_LlegaAlBackendReal()
    {
        var result = await Http.GetAsync($"{TestConfig.BaseUrl}/stockfarma/algo?idFarmacia={TestConfig.TestSoe}");
        Assert.That(result.Status, Is.Not.EqualTo(400).And.Not.EqualTo(403), result.Body);
    }
}
