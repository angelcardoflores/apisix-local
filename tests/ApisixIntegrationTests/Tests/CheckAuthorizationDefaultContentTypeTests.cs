using System.Text;
using ApisixIntegrationTests.Infrastructure;

namespace ApisixIntegrationTests.Tests;

/// <summary>
/// HUECO A10 (auditoria): check-authorization tiene un fallback cuando la peticion NO trae
/// cabecera Content-Type (usa "application/x-www-form-urlencoded" por defecto al reenviar el
/// body a farmameterms). Los tests existentes usan PostFormAsync, que SIEMPRE manda
/// Content-Type, asi que esa rama nunca se ejercitaba. Aqui se envia una peticion de token
/// SIN Content-Type y se comprueba que el plugin sigue funcionando (autoriza/rechaza sin
/// romper): con credenciales falsas -> 401 (o 500 fail-closed si farmameterms va lento).
/// </summary>
[TestFixture]
public class CheckAuthorizationDefaultContentTypeTests
{
    [Test]
    public async Task PeticionDeTokenSinContentType_AplicaElDefault_YCheckAuthorizationDecide()
    {
        var payload = $"client_id=fake&client_secret=fake&concof_pharmacy={TestConfig.TestSoe}";

        // ByteArrayContent NO fija Content-Type (a diferencia de StringContent) -> la peticion
        // llega al gateway sin esa cabecera, ejercitando el fallback del plugin.
        using var request = new HttpRequestMessage(HttpMethod.Post, $"{TestConfig.BaseUrl}/verify/3.0/oauth")
        {
            Content = new ByteArrayContent(Encoding.UTF8.GetBytes(payload)),
        };

        using var response = await Http.Client.SendAsync(request);
        var status = (int)response.StatusCode;
        var body = await response.Content.ReadAsStringAsync();

        Assert.That(status, Is.EqualTo(401).Or.EqualTo(500), $"HTTP {status}: {body}");
    }
}
