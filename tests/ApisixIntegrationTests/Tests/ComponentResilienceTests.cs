using ApisixIntegrationTests.Infrastructure;

namespace ApisixIntegrationTests.Tests;

/// <summary>
/// Matriz REDUCIDA de estados de componentes (no las 32 combinaciones de 2^5): cada
/// componente caido por separado, mas una combinacion doble con sentido real. apisix
/// caido no se prueba via HTTP porque es la unica puerta de entrada -- no hay nada que
/// observar aparte de "no hay respuesta".
///
/// Cada test para el/los contenedor(es) en un try/finally para GARANTIZAR que se
/// restauran aunque una asercion falle a mitad de la prueba.
/// </summary>
[TestFixture]
[NonParallelizable]
public class ComponentResilienceTests
{
    private static readonly TimeSpan RestartTimeout = TimeSpan.FromSeconds(40);
    private static readonly TimeSpan PollInterval = TimeSpan.FromSeconds(1);

    [Test]
    public async Task FarmametermsCaido_CheckAuthorizationYValidateConditions_FailClosed500()
    {
        await DockerCompose.StopServiceAsync("farmameterms");
        try
        {
            await Task.Delay(2000); // dar tiempo a que APISIX deje de poder conectar

            var tokenResult = await Http.PostFormAsync($"{TestConfig.BaseUrl}/verify/3.0/oauth",
                new Dictionary<string, string> { ["client_id"] = "fake", ["client_secret"] = "fake", ["concof_pharmacy"] = TestConfig.TestSoe });
            Assert.That(tokenResult.Status, Is.EqualTo(500), $"check-authorization deberia fallar cerrado (500) con farmameterms caido. HTTP {tokenResult.Status}: {tokenResult.Body}");

            var businessResult = await Http.GetAsync($"{TestConfig.BaseUrl}/stockfarma/algo?idFarmacia={TestConfig.TestSoe}");
            Assert.That(businessResult.Status, Is.EqualTo(500), $"validate-conditions deberia fallar cerrado (500) con farmameterms caido. HTTP {businessResult.Status}: {businessResult.Body}");
        }
        finally
        {
            await DockerCompose.StartServiceAsync("farmameterms");
            var recovered = await Polling.WaitUntilAsync(
                async () => (await Http.PostFormAsync($"{TestConfig.FarmaBase}/check-authorization",
                    new Dictionary<string, string> { ["client_id"] = "foo", ["client_secret"] = "bar" })).Status == 401,
                RestartTimeout, PollInterval);
            Assert.That(recovered, Is.True, "farmameterms deberia volver a responder tras reiniciarlo");

            // Lo anterior confirma que farmameterms responde en DIRECTO, pero
            // check-authorization.lua/validate-conditions.lua mantienen su propio pool de
            // conexiones keepalive (60s) hacia el farmameterms VIEJO. La primera peticion
            // que reutilice una de esas conexiones muertas fallaria con 500 "connection
            // refused" pese a que farmameterms ya esta arriba -- contaminando al siguiente
            // test que use estos plugins (real y reproducido: ExtractSoeTests fallando con
            // ese mismo 500 al correr justo despues de este test). Se fuerza a AMBOS
            // plugins a purgar su conexion muerta y abrir una nueva, A TRAVES de APISIX
            // (no en directo), antes de dar el test por terminado.
            var checkAuthPoolOk = await Polling.WaitUntilAsync(
                async () => (await Http.PostFormAsync($"{TestConfig.BaseUrl}/verify/3.0/oauth",
                    new Dictionary<string, string> { ["client_id"] = "fake", ["client_secret"] = "fake", ["concof_pharmacy"] = TestConfig.TestSoe })).Status != 500,
                TimeSpan.FromSeconds(15), PollInterval);
            Assert.That(checkAuthPoolOk, Is.True, "el pool de conexiones de check-authorization hacia farmameterms deberia recuperarse tras el reinicio");

            // Aqui NO se puede usar "Status != 500" a secas: el 500 que devuelve esta ruta
            // de negocio puede venir legitimamente del backend REAL de NodoFarma (fuera de
            // nuestro control) por motivos ajenos a la conexion con farmameterms. Se
            // comprueba en su lugar el mensaje EXACTO que emite validate-conditions.lua
            // cuando 'request_uri' falla -- esa es la firma especifica de la conexion muerta.
            var validateConditionsPoolOk = await Polling.WaitUntilAsync(
                async () => !(await Http.GetAsync($"{TestConfig.BaseUrl}/stockfarma/algo?idFarmacia={TestConfig.TestSoe}"))
                    .Body.Contains("Error llamando al servicio de validación"),
                TimeSpan.FromSeconds(15), PollInterval);
            Assert.That(validateConditionsPoolOk, Is.True,
                "el pool de conexiones de validate-conditions hacia farmameterms deberia recuperarse tras el reinicio (no deberia seguir devolviendo 'Error llamando al servicio de validacion')");
        }
    }

    [Test]
    public async Task KafkaCaido_ApisixSigueSirviendoYFluentBitBufferizaEnDisco_RecuperaSinPerdidas()
    {
        await DockerCompose.StopServiceAsync("kafka");
        try
        {
            await Task.Delay(3000);

            const int outageN = 5;
            var outagePrefix = $"outage-kafka-{TestConfig.RunId}";
            for (var i = 0; i < outageN; i++)
            {
                var r = await Http.GetAsync($"{TestConfig.BaseUrl}/verify/3.0/pingsingle?_test={outagePrefix}-{i}");
                Assert.That(r.Reached, Is.True, $"con Kafka caido, APISIX deberia seguir sirviendo la peticion {i}");
            }

            await Task.Delay(2000);
            var loggedCount = await ApisixLog.CountAsync("nfv-*.log*", outagePrefix);
            Assert.That(loggedCount, Is.EqualTo(outageN), "con Kafka caido, las peticiones deberian seguir logueandose en APISIX");

            var bufferListing = await DockerComposeVolume.ListFlbStorageAsync();
            Assert.That(bufferListing, Is.Not.Empty, "Fluent Bit deberia tener buffer en disco (storage.path) mientras Kafka esta caido");

            await DockerCompose.StartServiceAsync("kafka");
            var delivered = await KafkaHelper.CountMatchingAsync("logs-nfv", outagePrefix, TimeSpan.FromSeconds(30));
            Assert.That(delivered, Is.EqualTo(outageN), "tras recuperar Kafka, las peticiones bufferizadas deberian llegar sin perdidas");
        }
        finally
        {
            await DockerCompose.StartServiceAsync("kafka");
        }
    }

    [Test]
    public async Task FluentBitCaido_ApisixSigueLogueando_AlVolverEntregaSinPerdidas()
    {
        await DockerCompose.StopServiceAsync("fluent-bit");
        try
        {
            await Task.Delay(2000);

            const int outageN = 5;
            var outagePrefix = $"outage-fluentbit-{TestConfig.RunId}";
            for (var i = 0; i < outageN; i++)
            {
                var r = await Http.GetAsync($"{TestConfig.BaseUrl}/verify/3.0/pingsingle?_test={outagePrefix}-{i}");
                Assert.That(r.Reached, Is.True, $"con Fluent Bit caido, APISIX deberia seguir sirviendo la peticion {i}");
            }

            await Task.Delay(2000);
            var loggedCount = await ApisixLog.CountAsync("nfv-*.log*", outagePrefix);
            Assert.That(loggedCount, Is.EqualTo(outageN), "con Fluent Bit caido, las peticiones deberian seguir escribiendose en el log de APISIX");

            // Mientras Fluent Bit esta caido, nada nuevo deberia llegar a Kafka con este prefijo.
            var deliveredWhileDown = await KafkaHelper.CountMatchingAsync("logs-nfv", outagePrefix, TimeSpan.FromSeconds(8));
            Assert.That(deliveredWhileDown, Is.EqualTo(0), "con Fluent Bit caido, estas peticiones NO deberian haber llegado todavia a Kafka");

            await DockerCompose.StartServiceAsync("fluent-bit");
            var deliveredAfterRecovery = await KafkaHelper.CountMatchingAsync("logs-nfv", outagePrefix, TimeSpan.FromSeconds(30));
            Assert.That(deliveredAfterRecovery, Is.EqualTo(outageN), "al recuperar Fluent Bit, deberia ponerse al dia y entregar las peticiones pendientes sin perdidas");
        }
        finally
        {
            await DockerCompose.StartServiceAsync("fluent-bit");
        }
    }

    /// <summary>
    /// Regresion dirigida para 'Read_from_Head On' (fluent-bit.conf): antes de activarlo,
    /// un fichero que Fluent Bit no conocia todavia (inodo nuevo -- worker recien creado,
    /// o recreado tras una rotacion con 'nocreate') se leia desde el FINAL al arrancar en
    /// frio, perdiendo cualquier contenido ya escrito. Aqui se reproduce ese escenario de
    /// forma directa y determinista (sin depender de que una rotacion coincida por azar
    /// con una caida, como en el test de doble caida): fichero nunca visto + contenido
    /// escrito ANTES de que Fluent Bit arranque + reinicio en frio.
    /// </summary>
    [Test]
    public async Task FluentBitCaido_FicheroNuncaVistoConContenidoPrevio_SeLeeDesdeElPrincipioAlReiniciar()
    {
        // Id de worker que APISIX jamas usara: garantiza que sea un inodo desconocido
        // para Fluent Bit, sin tocar los ficheros de los workers reales.
        const string path = "/usr/local/apisix/logs/nfv-950.log";
        var nonce = $"cold-restart-readhead-{TestConfig.RunId}";

        await DockerCompose.StopServiceAsync("fluent-bit");
        try
        {
            await DockerCompose.ExecAsync("apisix", $"echo {nonce} > {path}");

            await DockerCompose.StartServiceAsync("fluent-bit");

            var delivered = await KafkaHelper.CountMatchingAsync("logs-nfv", nonce, TimeSpan.FromSeconds(20));
            Assert.That(delivered, Is.EqualTo(1),
                "un fichero nunca visto por Fluent Bit, con contenido ya escrito antes de que arrancara, deberia leerse desde el principio (Read_from_Head On) y no perderse");
        }
        finally
        {
            await DockerCompose.StartServiceAsync("fluent-bit");
            await DockerCompose.ExecAsync("apisix", $"rm -f {path}");
        }
    }

    [Test]
    public async Task LogRotatorCaido_NoBloqueaElTrafico()
    {
        await DockerCompose.StopServiceAsync("log-rotator");
        try
        {
            var r = await Http.GetAsync($"{TestConfig.BaseUrl}/verify/3.0/pingsingle?_test=logrotator-down-{TestConfig.RunId}");
            Assert.That(r.Reached, Is.True, "con log-rotator caido, el trafico normal no deberia verse afectado (es solo tareas de housekeeping)");
        }
        finally
        {
            await DockerCompose.StartServiceAsync("log-rotator");
        }
    }

    [Test]
    public async Task KafkaYFluentBitCaidosALaVez_RecuperanEnOrdenSinPerdidas()
    {
        await DockerCompose.StopServiceAsync("kafka");
        await DockerCompose.StopServiceAsync("fluent-bit");
        try
        {
            await Task.Delay(3000);

            const int outageN = 5;
            var outagePrefix = $"outage-doble-{TestConfig.RunId}";
            for (var i = 0; i < outageN; i++)
            {
                var r = await Http.GetAsync($"{TestConfig.BaseUrl}/verify/3.0/pingsingle?_test={outagePrefix}-{i}");
                Assert.That(r.Reached, Is.True, $"con Kafka y Fluent Bit caidos, APISIX deberia seguir sirviendo la peticion {i}");
            }

            await Task.Delay(2000);
            var loggedCount = await ApisixLog.CountAsync("nfv-*.log*", outagePrefix);
            Assert.That(loggedCount, Is.EqualTo(outageN), "las peticiones deberian seguir logueandose en APISIX pese a la doble caida");

            // Se levanta primero Fluent Bit (sin Kafka todavia) para comprobar que
            // simplemente empieza a bufferizar en disco en vez de fallar.
            await DockerCompose.StartServiceAsync("fluent-bit");
            await Task.Delay(3000);

            await DockerCompose.StartServiceAsync("kafka");
            var delivered = await KafkaHelper.CountMatchingAsync("logs-nfv", outagePrefix, TimeSpan.FromSeconds(35));
            Assert.That(delivered, Is.EqualTo(outageN), "tras recuperar ambos, las peticiones deberian llegar sin perdidas ni duplicados");
        }
        finally
        {
            await DockerCompose.StartServiceAsync("fluent-bit");
            await DockerCompose.StartServiceAsync("kafka");
        }
    }
}
