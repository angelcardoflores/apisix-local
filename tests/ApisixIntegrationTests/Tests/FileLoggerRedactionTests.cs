using ApisixIntegrationTests.Infrastructure;

namespace ApisixIntegrationTests.Tests;

/// <summary>
/// Plugin file-logger-pw: creacion de fichero, JSON valido y enmascarado de datos
/// sensibles. Usa la ruta de ping NFV: no requiere SOE ni credenciales validas y
/// siempre se loguea (incluso rechazada), asi que es un vehiculo seguro y repetible.
/// El header Authorization aqui es deliberadamente FALSO -- el objetivo es probar el
/// enmascarado del log, no la autenticacion real (eso ya lo cubre TokenHappyPathTests).
/// </summary>
[TestFixture]
public class FileLoggerRedactionTests
{
    private string? _logLine;
    private string _nonce = "";

    [OneTimeSetUp]
    public async Task EnviarPeticionYLocalizarLog()
    {
        _nonce = $"redact-{TestConfig.RunId}";
        var result = await Http.PostFormAsync($"{TestConfig.BaseUrl}/verify/3.0/pingsingle?_test={_nonce}",
            new Dictionary<string, string> { ["password"] = "miPasswordSecreto", ["client_secret"] = "miSecretoDeCliente", ["otro"] = $"visible-{TestConfig.RunId}" },
            new Dictionary<string, string> { ["Authorization"] = $"Bearer super-secreto-{TestConfig.RunId}" });
        Assert.That(result.Reached, Is.True, "la peticion de ping deberia llegar al backend real");

        await Task.Delay(2000);
        _logLine = await ApisixLog.FindLineAsync("nfv-*.log*", _nonce);
    }

    [Test]
    public void LaPeticionApareceEnElLogDeApisix()
    {
        Assert.That(_logLine, Is.Not.Null, $"no se encontro la linea con nonce {_nonce}");
    }

    [Test]
    public void LaLineaDeLogEsJsonValido()
    {
        Assert.That(_logLine, Is.Not.Null);
        Assert.DoesNotThrow(() => System.Text.Json.JsonDocument.Parse(_logLine!));
    }

    [Test]
    public void CabeceraAuthorizationEnmascarada()
    {
        Assert.That(_logLine, Does.Contain("\"authorization\":\"[REDACTED]\""), _logLine);
    }

    [Test]
    public void CampoPasswordDelBodyEnmascarado()
    {
        Assert.That(_logLine, Does.Contain("password=[REDACTED]"), _logLine);
    }

    [Test]
    public void CampoClientSecretDelBodyEnmascarado()
    {
        Assert.That(_logLine, Does.Contain("client_secret=[REDACTED]"), _logLine);
    }

    [Test]
    public void CampoNoSensibleNoEnmascarado()
    {
        Assert.That(_logLine, Does.Contain($"otro=visible-{TestConfig.RunId}"), _logLine);
    }
}
