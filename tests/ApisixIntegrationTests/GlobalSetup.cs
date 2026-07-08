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

        // La bateria debe probar SIEMPRE el codigo/config ACTUALES:
        //  - Los PLUGINS van horneados en la imagen (apisix/Dockerfile), asi que hay que
        //    RECONSTRUIR apisix ('up --build') para recoger cambios en los .lua.
        //  - config.yaml/apisix.yaml y fluent-bit.conf van montados, pero no se recargan
        //    en caliente: basta reiniciar (el recreate de apisix ya relee su config).
        // --no-deps: recrea solo apisix (no toca logs-init/farmameterms/kafka).
        // (Si el stack no existe, estos comandos fallan sin efecto y lo detecta el chequeo
        // de mas abajo con un mensaje claro.)
        TestContext.Progress.WriteLine("[SETUP] Reconstruyendo APISIX (plugins horneados) y reiniciando Fluent Bit...");
        await DockerCompose.RunAsync("up -d --build --no-deps apisix");
        await DockerCompose.RunAsync("restart fluent-bit");

        var apisixReady = await Polling.WaitUntilAsync(
            async () => (await Http.GetAsync(TestConfig.BaseUrl + "/")).Reached,
            TimeSpan.FromSeconds(40), TimeSpan.FromSeconds(1));

        // log-rotator comparte el PID namespace de apisix (pid: service:apisix): al RECREAR
        // apisix, ese namespace pertenece a un contenedor nuevo. Un 'restart' no re-resuelve
        // la referencia (sigue apuntando al apisix viejo, ya inexistente) -> hay que RECREAR
        // log-rotator para que se enganche al apisix actual.
        await DockerCompose.RunAsync("up -d --force-recreate --no-deps log-rotator");

        // Ahora si: verificar que todo el stack esta corriendo (tras los reinicios).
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

        if (!apisixReady)
        {
            Assert.Fail("APISIX no volvio a responder tras reiniciarlo en el arranque de la bateria.");
        }

        if (!TestConfig.HasPharmacyCreds)
        {
            TestContext.Progress.WriteLine(
                "[AVISO] NFV_PHARMACY_CLIENT_ID/CLIENT_SECRET/SOE/SCOPE no configurados (.env). " +
                "Los tests que requieren un token real de farmacia se omitiran (Assert.Ignore).");
        }
    }
}
