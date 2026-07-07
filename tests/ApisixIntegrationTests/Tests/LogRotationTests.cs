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
}
