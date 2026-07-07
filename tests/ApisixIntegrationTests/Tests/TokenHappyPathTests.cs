using ApisixIntegrationTests.Infrastructure;

namespace ApisixIntegrationTests.Tests;

/// <summary>
/// Happy path con credenciales REALES de farmacia (mismas para los 4 servicios: NFV,
/// REP, RecetaPapel y PreciosNotificados). No importa la respuesta final que de
/// NodoFarma/RMEP -- lo que se prueba es que check-authorization + extract-soe +
/// validate-conditions + *-token-rewrite se ejecutan correctamente y la peticion
/// llega de verdad al backend real (GatewayErrors.ReachedRealBackend).
///
/// Si no hay credenciales configuradas (.env), todos los tests se omiten (Assert.Ignore).
/// </summary>
[TestFixture]
public class TokenHappyPathTests
{
    [OneTimeSetUp]
    public void SkipIfNoCreds()
    {
        if (!TestConfig.HasPharmacyCreds)
        {
            Assert.Ignore("NFV_PHARMACY_CLIENT_ID/CLIENT_SECRET/SOE/SCOPE no configurados en .env -- se omite esta seccion.");
        }
    }

    [Test]
    public async Task NfvToken_ConCredencialesReales_Devuelve200YAccessToken()
    {
        var result = await NfvTokenClient.GetTokenAsync(
            TestConfig.PharmacyClientId!, TestConfig.PharmacyClientSecret!, TestConfig.PharmacySoe!, TestConfig.PharmacyScope!);

        if (GatewayErrors.IsBackendConnectivityFailure(new HttpResult(result.Status, result.Body)))
        {
            Assert.Inconclusive($"El backend real de NodoFarma no respondio (problema de red externo, no del gateway). HTTP {result.Status}");
        }

        Assert.That(result.Status, Is.EqualTo(200), result.Body);
        Assert.That(result.AccessToken, Is.Not.Null.And.Not.Empty, result.Body);
    }

    [Test]
    public async Task Pingsingle_SinToken_BloqueadoPorFaltaDeAutenticacion()
    {
        var result = await Http.GetAsync($"{TestConfig.BaseUrl}/verify/3.0/pingsingle");

        // El backend real de preproduccion (94.143.136.151) es intermitente: a veces
        // rechaza la conexion TCP (502 desde openresty) sin que tenga nada que ver con
        // nuestro pipeline. Cuando pasa, el test es inconclusive, no un fallo nuestro.
        if (GatewayErrors.IsBackendConnectivityFailure(result))
        {
            Assert.Inconclusive($"El backend real de NodoFarma no respondio (problema de red externo, no del gateway). HTTP {result.Status}");
        }

        Assert.That(result.Status, Is.EqualTo(401));
        Assert.That(result.Body, Does.Contain("AuthorizationHeaderException").Or.Contain("NFV_SE_04"));
    }

    [Test]
    public async Task Pingsingle_ConTokenReal_YaNoLoBloqueaLaFaltaDeAutenticacion()
    {
        var token = await GetRealAccessTokenAsync();

        var result = await Http.GetAsync($"{TestConfig.BaseUrl}/verify/3.0/pingsingle",
            new Dictionary<string, string> { ["Authorization"] = $"Bearer {token}" });

        if (GatewayErrors.IsBackendConnectivityFailure(result))
        {
            Assert.Inconclusive($"El backend real de NodoFarma no respondio (problema de red externo, no del gateway). HTTP {result.Status}");
        }

        Assert.That(result.Body, Does.Not.Contain("AuthorizationHeaderException"), result.Body);
    }

    [Test]
    public async Task Pingmixedbulk_ConTokenReal_YaNoLoBloqueaLaFaltaDeAutenticacion()
    {
        var token = await GetRealAccessTokenAsync();

        var result = await Http.GetAsync($"{TestConfig.BaseUrl}/verify/3.0/pingmixedbulk",
            new Dictionary<string, string> { ["Authorization"] = $"Bearer {token}" });

        if (GatewayErrors.IsBackendConnectivityFailure(result))
        {
            Assert.Inconclusive($"El backend real de NodoFarma no respondio (problema de red externo, no del gateway). HTTP {result.Status}");
        }

        Assert.That(result.Body, Does.Not.Contain("AuthorizationHeaderException"), result.Body);
    }

    // REP/RecetaPapel/PreciosNotificados usan grant_type=password con username/password
    // (las mismas credenciales de farmacia, confirmado por el equipo), y 'pharmacy' para
    // que extract-soe encuentre el SOE. rep-token-rewrite sustituye username/password por
    // las credenciales del colegio (COF_*) antes de proxiar -- por eso el backend real
    // puede rechazarlas (ICS01 "Credenciales invalidas") sin que eso sea un fallo nuestro:
    // lo que probamos es que el circuito completo (check-authorization, extract-soe,
    // validate-conditions, rep-token-rewrite) se ejecuta y llega al intento de proxy.
    private static IEnumerable<TestCaseData> OtherServiceTokenRoutes()
    {
        yield return new TestCaseData($"{TestConfig.BaseUrl}/rmep/api/oauth/token").SetName("rep-token: credenciales reales -> llega al RMEP real");
        yield return new TestCaseData($"{TestConfig.BaseUrl}/recetaPapel/api/oauth/token").SetName("recetaPapel-token: credenciales reales -> llega al backend real");
        yield return new TestCaseData($"{TestConfig.BaseUrl}/preno/api/oauth/token").SetName("preno-token: credenciales reales -> llega al backend real");
    }

    [TestCaseSource(nameof(OtherServiceTokenRoutes))]
    public async Task TokenConCredencialesReales_LlegaAlBackendReal(string url)
    {
        var body = new Dictionary<string, string>
        {
            ["username"] = TestConfig.PharmacyClientId!,
            ["password"] = TestConfig.PharmacyClientSecret!,
            ["grant_type"] = "password",
            ["pharmacy"] = TestConfig.PharmacySoe!,
        };

        var result = await Http.PostFormAsync(url, body);

        Assert.That(GatewayErrors.ReachedRealBackend(result), Is.True,
            $"HTTP {result.Status}: {result.Body}");
    }

    private static async Task<string> GetRealAccessTokenAsync()
    {
        var token = await NfvTokenClient.GetTokenAsync(
            TestConfig.PharmacyClientId!, TestConfig.PharmacyClientSecret!, TestConfig.PharmacySoe!, TestConfig.PharmacyScope!);

        if (GatewayErrors.IsBackendConnectivityFailure(new HttpResult(token.Status, token.Body)))
        {
            Assert.Inconclusive($"El backend real de NodoFarma no respondio al pedir el token (problema de red externo, no del gateway). HTTP {token.Status}");
        }

        Assert.That(token.AccessToken, Is.Not.Null.And.Not.Empty, "No se pudo obtener un access_token real: " + token.Body);
        return token.AccessToken!;
    }
}
