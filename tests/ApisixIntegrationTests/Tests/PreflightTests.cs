using ApisixIntegrationTests.Infrastructure;

namespace ApisixIntegrationTests.Tests;

/// <summary>Componentes base, alcanzables directamente sin pasar por APISIX.</summary>
[TestFixture]
public class PreflightTests
{
    [TestCaseSource(nameof(RequiredServices))]
    public async Task Container_EstaCorriendo(string service)
    {
        Assert.That(await DockerCompose.IsRunningAsync(service), Is.True, $"El contenedor '{service}' no esta en estado running");
    }

    public static IEnumerable<string> RequiredServices => GlobalSetup.RequiredServices;

    [Test]
    public async Task Farmameterms_CheckAuthorization_ConCredencialesFalsas_Devuelve401()
    {
        var result = await Http.PostFormAsync($"{TestConfig.FarmaBase}/check-authorization",
            new Dictionary<string, string> { ["client_id"] = "foo", ["client_secret"] = "bar" });

        Assert.That(result.Status, Is.EqualTo(401), result.Body);
    }

    [Test]
    public async Task Farmameterms_CheckCondiciones_ConSoeNoAutorizado_Devuelve403()
    {
        var result = await Http.GetAsync($"{TestConfig.FarmaBase}/check-condiciones",
            new Dictionary<string, string> { ["X-SOE"] = TestConfig.RejectedSoe, ["X-Service"] = "Verifica" });

        Assert.That(result.Status, Is.EqualTo(403), result.Body);
    }

    [Test]
    public async Task Farmameterms_CheckCondiciones_ConSoeAutorizado_Devuelve200()
    {
        var result = await Http.GetAsync($"{TestConfig.FarmaBase}/check-condiciones",
            new Dictionary<string, string> { ["X-SOE"] = TestConfig.TestSoe, ["X-Service"] = "Verifica" });

        Assert.That(result.Status, Is.EqualTo(200), result.Body);
    }

    [TestCase("logs-nfv")]
    [TestCase("logs-rmep")]
    [TestCase("logs-recetaPapel")]
    [TestCase("logs-notificames")]
    [TestCase("logs-preciosNotificados")]
    public async Task Kafka_Topic_Existe(string topic)
    {
        var topics = await KafkaHelper.ListTopicsAsync();
        Assert.That(topics, Does.Contain(topic), $"topics encontrados: {string.Join(", ", topics)}");
    }

    [Test]
    public async Task KafkaUi_Responde()
    {
        var result = await Http.GetAsync($"{TestConfig.KafkaUiBase}/");
        Assert.That(result.Status, Is.EqualTo(200));
    }
}
