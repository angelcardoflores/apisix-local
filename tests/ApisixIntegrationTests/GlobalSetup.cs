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

        // Reinicia APISIX y Fluent Bit para que la bateria SIEMPRE pruebe el codigo/config
        // ACTUALES. Sus plugins .lua y los .conf estan bind-mounted, pero ni APISIX (VM
        // LuaJIT) ni Fluent Bit recargan esos ficheros en caliente: solo al arrancar. Sin
        // esto, la suite podria correr contra codigo de plugin viejo cargado en un contenedor
        // que no se reinicio tras un cambio -> falsos fallos dificiles de diagnosticar.
        // (Si el stack no existe, estos 'restart' fallan sin efecto y lo detecta el chequeo
        // de mas abajo con un mensaje claro.)
        TestContext.Progress.WriteLine("[SETUP] Reiniciando APISIX y Fluent Bit para cargar el codigo/config actuales...");
        await DockerCompose.RunAsync("restart apisix fluent-bit");

        var apisixReady = await Polling.WaitUntilAsync(
            async () => (await Http.GetAsync(TestConfig.BaseUrl + "/")).Reached,
            TimeSpan.FromSeconds(40), TimeSpan.FromSeconds(1));

        // log-rotator comparte el PID namespace de apisix (pid: service:apisix): al
        // reiniciar apisix ese namespace se recrea, dejando a log-rotator sin el suyo. Hay
        // que reiniciarlo DESPUES (y con apisix ya arriba) para que se re-enganche.
        await DockerCompose.RunAsync("restart log-rotator");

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
