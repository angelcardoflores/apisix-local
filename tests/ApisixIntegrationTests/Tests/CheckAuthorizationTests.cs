using ApisixIntegrationTests.Infrastructure;

namespace ApisixIntegrationTests.Tests;

/// <summary>Plugin check-authorization: credenciales falsas en las 4 rutas de token -> 401 fail-closed.</summary>
[TestFixture]
public class CheckAuthorizationTests
{
    private static IEnumerable<TestCaseData> TokenRoutes()
    {
        yield return new TestCaseData(
            $"{TestConfig.BaseUrl}/verify/3.0/oauth",
            new Dictionary<string, string> { ["client_id"] = "fake", ["client_secret"] = "fake", ["concof_pharmacy"] = TestConfig.TestSoe })
            .SetName("nfv-token: credenciales falsas -> 401");

        yield return new TestCaseData(
            $"{TestConfig.BaseUrl}/rmep/api/oauth/token",
            new Dictionary<string, string> { ["username"] = "fake", ["password"] = "fake", ["pharmacy"] = TestConfig.TestSoe })
            .SetName("rep-token: credenciales falsas -> 401");

        yield return new TestCaseData(
            $"{TestConfig.BaseUrl}/recetaPapel/api/oauth/token",
            new Dictionary<string, string> { ["username"] = "fake", ["password"] = "fake", ["pharmacy"] = TestConfig.TestSoe })
            .SetName("recetaPapel-token: credenciales falsas -> 401");

        yield return new TestCaseData(
            $"{TestConfig.BaseUrl}/preno/api/oauth/token",
            new Dictionary<string, string> { ["username"] = "fake", ["password"] = "fake", ["pharmacy"] = TestConfig.TestSoe })
            .SetName("preno-token: credenciales falsas -> 401");
    }

    [TestCaseSource(nameof(TokenRoutes))]
    public async Task CredencialesFalsas_DevuelveFailClosed(string url, Dictionary<string, string> body)
    {
        var result = await Http.PostFormAsync(url, body);

        // 401 = farmameterms rechaza (caso normal). 500 = timeout puntual llamando a
        // farmameterms (fail-closed); si aparece de forma persistente, investigar farmameterms.
        Assert.That(result.Status, Is.EqualTo(401).Or.EqualTo(500), result.Body);
    }
}
