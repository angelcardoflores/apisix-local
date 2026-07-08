using ApisixIntegrationTests.Infrastructure;

namespace ApisixIntegrationTests.Tests;

/// <summary>
/// Rotacion de logs (logrotate): fuerza un ciclo, comprueba que rota, que APISIX
/// reabre el fichero (SIGUSR1) y que NO se pierde ninguna linea a caballo de la rotacion.
/// </summary>
[TestFixture]
[NonParallelizable]
public class LogRotationTests
{
    [Test]
    public async Task LogrotateForzado_RotaReabreYNoPierdeDatos()
    {
        var preRotateNonce = $"pre-rotate-{TestConfig.RunId}";
        await Http.GetAsync($"{TestConfig.BaseUrl}/verify/3.0/pingsingle?_test={preRotateNonce}");
        await Task.Delay(1000);

        var rotateOutput = await DockerCompose.ExecAsync("log-rotator",
            "logrotate -f -s /var/lib/logrotate/status /etc/logrotate.d/apisix-logs 2>&1; echo EXIT=$?");
        Assert.That(rotateOutput, Does.Contain("EXIT=0").And.Not.Contains("error:"),
            $"logrotate -f deberia ejecutarse sin errores de parseo: {rotateOutput}");

        var rotatedFiles = await DockerCompose.ExecAsync("apisix",
            "ls /usr/local/apisix/logs/ 2>/dev/null | grep -E 'nfv-.*\\.log\\.1'");
        Assert.That(rotatedFiles, Is.Not.Empty, "deberian aparecer ficheros nfv-*.log.1 tras la rotacion");

        var postRotateNonce = $"post-rotate-{TestConfig.RunId}";
        await Http.GetAsync($"{TestConfig.BaseUrl}/verify/3.0/pingsingle?_test={postRotateNonce}");
        await Task.Delay(1000);

        var newFileHasIt = await DockerCompose.ExecAsync("apisix",
            $"grep -l -- '{postRotateNonce}' /usr/local/apisix/logs/nfv-*.log 2>/dev/null");
        Assert.That(newFileHasIt, Is.Not.Empty,
            "tras rotar, APISIX deberia reabrir y escribir en un fichero .log fresco sin perder la peticion");

        var oldDataIntact = await DockerCompose.ExecAsync("apisix",
            $"grep -l -- '{preRotateNonce}' /usr/local/apisix/logs/nfv-*.log.1 2>/dev/null");
        Assert.That(oldDataIntact, Is.Not.Empty,
            "la peticion anterior a la rotacion deberia seguir integra en el fichero .log.1");
    }

    /// <summary>
    /// El test de arriba fuerza la rotacion con 'logrotate -f', que SALTA la condicion
    /// 'size 100M' del apisix-logs.conf -- por si sola no prueba que el umbral este bien
    /// configurado. Aqui se comprueba la condicion real, sin generar 100 MB de trafico:
    /// 'truncate' crea un fichero "sparse" cuyo tamano logico (el que logrotate consulta
    /// via stat) es el pedido, pero no ocupa disco real.
    /// </summary>
    [Test]
    public async Task RotacionPorTamano_SoloRotaAlSuperarElUmbral()
    {
        // Garantiza que exista al menos un fichero nfv-<worker>.log real donde operar.
        await Http.GetAsync($"{TestConfig.BaseUrl}/verify/3.0/pingsingle?_test=size-trigger-{TestConfig.RunId}");
        await Task.Delay(1000);

        var listing = await DockerCompose.ExecAsync("apisix",
            "ls /usr/local/apisix/logs/ 2>/dev/null | grep -E '^nfv-[0-9]+\\.log$' | head -1");
        Assert.That(listing, Is.Not.Empty, "deberia existir al menos un nfv-<worker>.log para la prueba");
        var fileName = listing.Trim();
        var path = $"/usr/local/apisix/logs/{fileName}";

        try
        {
            // --- Por debajo del umbral: NO deberia rotar ---
            await DockerCompose.ExecAsync("log-rotator", $"truncate -s 99M {path}");

            var belowThresholdRun = await DockerCompose.ExecAsync("log-rotator",
                "logrotate -s /var/lib/logrotate/status /etc/logrotate.d/apisix-logs 2>&1; echo EXIT=$?");
            Assert.That(belowThresholdRun, Does.Contain("EXIT=0"),
                $"logrotate deberia ejecutarse sin errores: {belowThresholdRun}");

            var stillThere = await DockerCompose.ExecAsync("apisix", $"ls {path} 2>&1");
            Assert.That(stillThere, Does.Not.Contain("No such file"),
                $"con 99 MB (por debajo de 100M) NO deberia rotar, pero {fileName} desaparecio: {stillThere}");

            // --- Por encima del umbral: SI deberia rotar ---
            await DockerCompose.ExecAsync("log-rotator", $"truncate -s 101M {path}");

            var aboveThresholdRun = await DockerCompose.ExecAsync("log-rotator",
                "logrotate -s /var/lib/logrotate/status /etc/logrotate.d/apisix-logs 2>&1; echo EXIT=$?");
            Assert.That(aboveThresholdRun, Does.Contain("EXIT=0"),
                $"logrotate deberia ejecutarse sin errores: {aboveThresholdRun}");

            // nocreate: si rota, el path original desaparece (no se recrea hasta que
            // APISIX vuelva a escribir en el).
            var rotatedAway = await DockerCompose.ExecAsync("apisix", $"ls {path} 2>&1");
            Assert.That(rotatedAway, Does.Contain("No such file"),
                $"con 101 MB (por encima de 100M) SI deberia rotar ({fileName} no deberia seguir existiendo, por 'nocreate'): {rotatedAway}");

            var rotatedSize = await DockerCompose.ExecAsync("apisix", $"stat -c %s {path}.1 2>&1");
            Assert.That(long.TryParse(rotatedSize, out var bytes) && bytes >= 100L * 1024 * 1024,
                $"{fileName}.1 deberia conservar el tamano (>=100 MB) del fichero recien rotado, pero fue: {rotatedSize}");
        }
        finally
        {
            // El '.1' sintetico son solo huecos a cero (sin datos reales); se descarta para
            // no ocupar espacio de retencion real. NO se recrea el fichero original a mano
            // (touch/redirect desde este contenedor root dejaria el fichero como root:root
            // 644, y el worker de APISIX, que escribe como 'nobody', ya no podria escribir
            // en el). APISIX lo recrea solo -- via 'nocreate' -- en su siguiente escritura,
            // igual que tras una rotacion real por tamano.
            await DockerCompose.ExecAsync("apisix", $"rm -f {path}.1");
        }
    }

    /// <summary>
    /// Comprueba la retencion ('rotate 3' + 'compress' + 'delaycompress'): tras varios
    /// ciclos de rotacion solo deben sobrevivir 3 rotados (.1 crudo -- delaycompress lo deja
    /// un ciclo sin comprimir para que Fluent Bit lo termine de leer -- y .2.gz/.3.gz
    /// comprimidos), sin que se acumule un .4. Opera sobre un worker id sintetico
    /// ('nfv-999') que ningun proceso real de APISIX usara jamas, asi el test es dueno
    /// completo de su ciclo de vida y no hay que preocuparse por permisos ni por que
    /// APISIX vuelva a escribir ahi.
    /// </summary>
    [Test]
    public async Task RotacionMultiple_ConservaSolo3RotadosYComprimeLosAntiguos()
    {
        const string path = "/usr/local/apisix/logs/nfv-999.log";

        try
        {
            for (var ciclo = 1; ciclo <= 5; ciclo++)
            {
                // truncate crea el fichero si no existe (tras rotar, 'nocreate' lo deja
                // sin recrear), asi que esto simula que el worker lo volvio a llenar.
                await DockerCompose.ExecAsync("log-rotator", $"truncate -s 101M {path}");

                var rotateOutput = await DockerCompose.ExecAsync("log-rotator",
                    "logrotate -s /var/lib/logrotate/status /etc/logrotate.d/apisix-logs 2>&1; echo EXIT=$?");
                Assert.That(rotateOutput, Does.Contain("EXIT=0"),
                    $"logrotate deberia ejecutarse sin errores en el ciclo {ciclo}: {rotateOutput}");
            }

            var listing = await DockerCompose.ExecAsync("apisix",
                "ls /usr/local/apisix/logs/ 2>/dev/null | grep -E '^nfv-999\\.log' | sort");
            var files = listing.Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);

            Assert.That(files, Is.EquivalentTo(new[] { "nfv-999.log.1", "nfv-999.log.2.gz", "nfv-999.log.3.gz" }),
                $"tras 5 rotaciones solo deberian sobrevivir 3 rotados (.1 crudo + .2.gz + .3.gz), sin .4: {listing}");

            // '.1' aun no comprimido (delaycompress) -> se queda con el tamano completo.
            var uncompressedSize = await DockerCompose.ExecAsync("apisix", $"stat -c %s {path}.1 2>&1");
            Assert.That(long.TryParse(uncompressedSize, out var rawBytes) && rawBytes >= 100L * 1024 * 1024,
                $"{path}.1 no deberia estar comprimido todavia (delaycompress), pero su tamano fue: {uncompressedSize}");

            // '.2.gz' y '.3.gz' si estan comprimidos -> muchisimo mas pequenos que 100 MB.
            foreach (var compressed in new[] { $"{path}.2.gz", $"{path}.3.gz" })
            {
                var compressedSize = await DockerCompose.ExecAsync("apisix", $"stat -c %s {compressed} 2>&1");
                Assert.That(long.TryParse(compressedSize, out var gzBytes) && gzBytes < 10L * 1024 * 1024,
                    $"{compressed} deberia estar comprimido (mucho menor que el original de 101 MB), pero su tamano fue: {compressedSize}");
            }
        }
        finally
        {
            await DockerCompose.ExecAsync("apisix", $"rm -f {path}*");
        }
    }
}
