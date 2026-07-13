using ApisixIntegrationTests.Infrastructure;

namespace ApisixBddTests.Support;

/// <summary>
/// Estado compartido entre pasos de un mismo escenario. Reqnroll lo inyecta por
/// constructor (context injection), creando una instancia nueva por escenario.
/// </summary>
public sealed class ScenarioState
{
    public HttpResult? Last { get; set; }
}
