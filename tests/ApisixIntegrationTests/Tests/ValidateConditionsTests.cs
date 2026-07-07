using ApisixIntegrationTests.Infrastructure;

namespace ApisixIntegrationTests.Tests;

/// <summary>
/// Plugin validate-conditions en las rutas "resto" de cada servicio, usando un
/// endpoint REAL representativo de cada API (con su payload de ejemplo del swagger
/// correspondiente) en vez de rutas inventadas:
///   - NFV (catch-all):        POST /nodofarmaverificacion/3.0/g110Verify/{soe}
///   - RMEP:                   POST /rmep/listadoElaboracionFMVI (SOE en el body)
///   - RecetaPapel (SVRP):     POST /recetaPapel/validarReceta/farmacia/{soe}
///   - NotificaMES:            GET  /stockfarma/farmacia/ping/idFarmacia/{soe}
///   - PreciosNotificados:     GET  /preno/farmacia/ping/idFarmacia/{soe}
///
/// Cada ruta se prueba dos veces: con RejectedSoe (403 fail-closed, sin tocar el
/// backend real) y con TestSoe (debe llegar de verdad al backend real).
/// </summary>
[TestFixture]
public class ValidateConditionsTests
{
    private sealed record RouteCase(string Name, string Method, Func<string, string> Url, Func<string, string>? Json = null);

    private static readonly RouteCase[] Routes =
    [
        new("nfv-all (catch-all, g110Verify)", "POST",
            soe => $"{TestConfig.BaseUrl}/nodofarmaverificacion/3.0/g110Verify/{soe}",
            _ => """{"body":{"product":{"productCode":{"value":"0847FF06527320","scheme":"GTIN"},"nhrn":"652FF20","batch":{"id":"112R","expDate":"210931"}},"pack":{"sn":"4N966FF7EV7V"}}}"""),

        new("rep-all (listadoElaboracionFMVI, SOE en body)", "POST",
            _ => $"{TestConfig.BaseUrl}/rmep/listadoElaboracionFMVI",
            soe => """{"idFarmacia":"SOE_PLACEHOLDER","fecha":"12/02/2025","fechaSolicitud":"12/02/2025","estado":"2","elaboradora":"0","versionSoftware":{"swGestion":"Sw.Gestion v1.0","swCof":"Sw.Colegio v2.0"}}""".Replace("SOE_PLACEHOLDER", soe)),

        new("recetaPapel-all (validarReceta)", "POST",
            soe => $"{TestConfig.BaseUrl}/recetaPapel/validarReceta/farmacia/{soe}",
            _ => """{"CVE":"a2M/+f/XEiZwOQ6ycPxZTxCHD5w="}"""),

        new("notificames-all (ping)", "GET",
            soe => $"{TestConfig.BaseUrl}/stockfarma/farmacia/ping/idFarmacia/{soe}?swGestion=TestSW1.0"),

        new("preciosNotificados-all (ping)", "GET",
            soe => $"{TestConfig.BaseUrl}/preno/farmacia/ping/idFarmacia/{soe}?swGestion=TestSW1.0&swCof=cofcormal"),
    ];

    private static IEnumerable<TestCaseData> RouteCases() =>
        Routes.Select(r => new TestCaseData(r).SetArgDisplayNames(r.Name));

    [TestCaseSource(nameof(RouteCases))]
    public async Task ConSoeNoAutorizado_Devuelve403(object routeObj)
    {
        var route = (RouteCase)routeObj;
        var result = await SendAsync(route, TestConfig.RejectedSoe);
        Assert.That(result.Status, Is.EqualTo(403), result.Body);
    }

    [TestCaseSource(nameof(RouteCases))]
    public async Task ConSoeAutorizado_LlegaAlBackendReal(object routeObj)
    {
        var route = (RouteCase)routeObj;
        var result = await SendAsync(route, TestConfig.TestSoe);
        Assert.That(GatewayErrors.ReachedRealBackend(result), Is.True, $"HTTP {result.Status}: {result.Body}");
    }

    private static Task<HttpResult> SendAsync(RouteCase route, string soe)
    {
        var url = route.Url(soe);
        return route.Method switch
        {
            "GET" => Http.GetAsync(url),
            "POST" => Http.PostJsonAsync(url, route.Json!(soe)),
            _ => throw new NotSupportedException(route.Method),
        };
    }
}
