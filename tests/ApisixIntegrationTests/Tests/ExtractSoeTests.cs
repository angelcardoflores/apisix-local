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

    [TestCase("990123", TestName = "SoeConProvinciaInexistente_Devuelve400")]
    [TestCase("280123", TestName = "SoeConProvinciaRealPeroNoAndaluza_Devuelve400")]
    [TestCase("291234", TestName = "SoeConTercerDigitoDistintoDeCero_Devuelve400")]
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

    // --- Edge cases del escaneo por nombre y del formato ---

    [Test]
    public async Task ValorConFormatoSoeBajoNombreNoReconocido_NoSeExtrae_Devuelve400()
    {
        // '290531' casa el patron andaluz (podria ser una fecha de caducidad tipo AAMMDD),
        // pero va bajo 'expDate', que NO es un nombre de SOE reconocido. El escaneo por
        // nombre no debe confundirlo con el SOE -> 400 (evita el falso positivo).
        var result = await Http.PostJsonAsync($"{TestConfig.BaseUrl}/stockfarma/algo", """{"expDate":"290531"}""");
        Assert.That(result.Status, Is.EqualTo(400), result.Body);
    }

    [Test]
    public async Task ConValorFechaYSoeReconocido_CogeElSoeReconocido_NoBloquea()
    {
        // Mismo valor-fecha, pero ahora hay ademas un 'soe' reconocido: debe extraerse ESE
        // (no la fecha) y no bloquearse en el gateway. La respuesta final del backend es
        // indiferente aqui; solo importa que NO lo corta extract-soe.
        var result = await Http.PostJsonAsync($"{TestConfig.BaseUrl}/stockfarma/algo",
            $$"""{"expDate":"290531","soe":"{{TestConfig.TestSoe}}"}""");
        Assert.That(GatewayErrors.IsGatewayBlock(result.Body), Is.False, $"HTTP {result.Status}: {result.Body}");
    }

    [Test]
    public async Task SoeIncrustadoEnUnNumeroMayorEnElPath_NoSeExtrae_Devuelve400()
    {
        // 2024290999 contiene '290999' pero incrustado en un numero mayor: el escaneo del
        // path (lookbehind/lookahead de no-digito) no debe extraerlo -> 400.
        var result = await Http.GetAsync($"{TestConfig.BaseUrl}/stockfarma/2024290999/algo");
        Assert.That(result.Status, Is.EqualTo(400), result.Body);
    }
}
