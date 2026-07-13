using ApisixIntegrationTests.Infrastructure;
using Reqnroll;

namespace ApisixBddTests.Support;

[Binding]
public sealed class Hooks
{
    /// <summary>
    /// PoC: asume el stack ya levantado ('docker compose up -d'). Carga el .env de la raíz
    /// (mismo que docker compose / la suite .NET) y verifica que APISIX responde; si no,
    /// falla rápido con un mensaje claro. Una versión "de verdad" reflejaría GlobalSetup.cs
    /// (reiniciar apisix/fluent-bit para garantizar que se prueba el código/config actuales).
    /// </summary>
    [BeforeTestRun]
    public static async Task AntesDeTodo()
    {
        DotEnv.Load(Path.Combine(TestConfig.RepoRoot, ".env"));

        var apisixReady = await Polling.WaitUntilAsync(
            async () => (await Http.GetAsync(TestConfig.BaseUrl + "/")).Reached,
            TimeSpan.FromSeconds(20), TimeSpan.FromSeconds(1));

        if (!apisixReady)
        {
            Assert.Fail(
                $"APISIX no responde en {TestConfig.BaseUrl}. " +
                "Ejecuta 'docker compose up -d' en la raíz del repo antes de la batería BDD.");
        }
    }
}
