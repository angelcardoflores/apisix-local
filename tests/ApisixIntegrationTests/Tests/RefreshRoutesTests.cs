using ApisixIntegrationTests.Infrastructure;

namespace ApisixIntegrationTests.Tests;

/// <summary>
/// Rutas de refresh: passthrough puro a backend real (sin extract-soe ni validate-conditions),
/// seguro porque un refresh_token falso no muta nada.
/// </summary>
[TestFixture]
public class RefreshRoutesTests
{
    private static IEnumerable<TestCaseData> RefreshRoutes()
    {
        yield return new TestCaseData($"{TestConfig.BaseUrl}/rmep/api/oauth/refresh").SetName("rep-refresh: llega al backend real");
        yield return new TestCaseData($"{TestConfig.BaseUrl}/recetaPapel/api/oauth/refresh").SetName("recetaPapel-refresh: llega al backend real");
        yield return new TestCaseData($"{TestConfig.BaseUrl}/preno/api/oauth/refresh").SetName("preciosNotificados-refresh: llega al backend real");
    }

    [TestCaseSource(nameof(RefreshRoutes))]
    public async Task Refresh_ConTokenFalso_LlegaAlBackendReal(string url)
    {
        var body = new Dictionary<string, string>
        {
            ["grant_type"] = "refresh_token",
            ["refresh_token"] = $"fake-{TestConfig.RunId}",
        };

        var result = await Http.PostFormAsync(url, body);

        Assert.That(result.Reached, Is.True, $"HTTP {result.Status}: {result.Body}");
    }
}
