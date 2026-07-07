using ApisixIntegrationTests.Infrastructure;

namespace ApisixIntegrationTests;

/// <summary>
/// Se ejecuta una unica vez para todo el ensamblado. Carga el .env de la raiz del repo
/// (mismo fichero que usa docker compose y test-battery.ps1) y verifica que el stack
/// esta levantado -- si no lo esta, falla rapido con un mensaje claro en vez de dejar
/// que cada test falle por su cuenta con errores de conexion crípticos.
/// </summary>
[SetUpFixture]
public class GlobalSetup
{
    public static readonly string[] RequiredServices =
    [
        "apisix", "farmameterms", "kafka", "kafka-ui", "fluent-bit", "log-rotator",
    ];

    [OneTimeSetUp]
    public async Task RunBeforeAnyTests()
    {
        DotEnv.Load(Path.Combine(TestConfig.RepoRoot, ".env"));

        var down = new List<string>();
        foreach (var service in RequiredServices)
        {
            if (!await DockerCompose.IsRunningAsync(service))
            {
                down.Add(service);
            }
        }

        if (down.Count > 0)
        {
            Assert.Fail(
                $"El stack no esta levantado (servicios caidos: {string.Join(", ", down)}). " +
                "Ejecuta 'docker compose up -d' en la raiz del repo antes de correr esta bateria.");
        }

        if (!TestConfig.HasPharmacyCreds)
        {
            TestContext.Progress.WriteLine(
                "[AVISO] NFV_PHARMACY_CLIENT_ID/CLIENT_SECRET/SOE/SCOPE no configurados (.env). " +
                "Los tests que requieren un token real de farmacia se omitiran (Assert.Ignore).");
        }
    }
}
