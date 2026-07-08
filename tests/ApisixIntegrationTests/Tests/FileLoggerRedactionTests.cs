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
            new Dictionary<string, string>
            {
                ["password"] = "miPasswordSecreto",
                ["client_secret"] = "miSecretoDeCliente",
                ["refresh_token"] = "miRefreshSecreto",
                ["otro"] = $"visible-{TestConfig.RunId}",
            },
            new Dictionary<string, string>
            {
                ["Authorization"] = $"Bearer super-secreto-{TestConfig.RunId}",
                ["Cookie"] = $"session=galleta-{TestConfig.RunId}",
            });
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
    public void CampoRefreshTokenDelBodyEnmascarado()
    {
        Assert.That(_logLine, Does.Contain("refresh_token=[REDACTED]"), _logLine);
    }

    [Test]
    public void CabeceraCookieEnmascarada()
    {
        Assert.That(_logLine, Does.Contain("\"cookie\":\"[REDACTED]\""), _logLine);
    }

    [Test]
    public void CampoNoSensibleNoEnmascarado()
    {
        Assert.That(_logLine, Does.Contain($"otro=visible-{TestConfig.RunId}"), _logLine);
    }

    [Test]
    public void NingunValorSecretoApareceEnClaro()
    {
        // La comprobacion mas importante: que NINGUN secreto se cuele sin enmascarar.
        Assert.That(_logLine, Is.Not.Null);
        Assert.That(_logLine, Does.Not.Contain("miPasswordSecreto"), "el password no deberia aparecer en claro");
        Assert.That(_logLine, Does.Not.Contain("miSecretoDeCliente"), "el client_secret no deberia aparecer en claro");
        Assert.That(_logLine, Does.Not.Contain("miRefreshSecreto"), "el refresh_token no deberia aparecer en claro");
        Assert.That(_logLine, Does.Not.Contain($"galleta-{TestConfig.RunId}"), "la cookie no deberia aparecer en claro");
        Assert.That(_logLine, Does.Not.Contain($"super-secreto-{TestConfig.RunId}"), "el token Authorization no deberia aparecer en claro");
    }
}
