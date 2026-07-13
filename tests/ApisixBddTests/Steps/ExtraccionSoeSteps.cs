using ApisixBddTests.Support;
using ApisixIntegrationTests.Infrastructure;
using Reqnroll;

namespace ApisixBddTests.Steps;

/// <summary>
/// Bindings de <c>Features/ExtraccionSoe.feature</c>: traducen cada paso Gherkin a una
/// llamada HTTP real contra la pasarela, reutilizando el cliente <see cref="Http"/> y la
/// configuración <see cref="TestConfig"/> de la suite de integración.
/// </summary>
[Binding]
public sealed class ExtraccionSoeSteps
{
    private readonly ScenarioState _state;

    public ExtraccionSoeSteps(ScenarioState state) => _state = state;

    [When("hago un GET a {string}")]
    public async Task CuandoHagoGet(string ruta)
    {
        _state.Last = await Http.GetAsync(TestConfig.BaseUrl + ruta);
    }

    [When("hago un POST JSON a {string} con {string}")]
    public async Task CuandoHagoPostJson(string ruta, string json)
    {
        _state.Last = await Http.PostJsonAsync(TestConfig.BaseUrl + ruta, json);
    }

    [Then("la pasarela responde {int}")]
    public void EntoncesLaPasarelaResponde(int esperado)
    {
        Assert.That(_state.Last, Is.Not.Null, "No se registró ninguna respuesta HTTP.");
        Assert.That(_state.Last!.Status, Is.EqualTo(esperado), _state.Last.Body);
    }
}
