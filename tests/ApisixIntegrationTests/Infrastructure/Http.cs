using System.Text;

namespace ApisixIntegrationTests.Infrastructure;

public sealed record HttpResult(int Status, string Body)
{
    public bool Reached => Status > 0;
}

/// <summary>
/// Cliente HTTP compartido para toda la bateria. Nunca lanza por fallos de red/timeout:
/// los traduce a Status=0, para que los tests puedan afirmar sobre "se alcanzo/no se
/// alcanzo el backend" sin try/catch repetido en cada caso.
/// </summary>
public static class Http
{
    public static readonly HttpClient Client = new() { Timeout = TimeSpan.FromSeconds(30) };

    // A diferencia de curl (que manda "curl/x.y" por defecto), HttpClient no envia
    // User-Agent si no se le pide. El backend REAL de NodoFarma lo exige (ver swagger
    // de Verifica.API, g110Verify): sin el, responde 400 UserAgentNotFoundException
    // ANTES de llegar a comprobar la autenticacion, enmascarando el resto del pipeline.
    private const string DefaultUserAgent = "ApisixIntegrationTests/1.0";

    public static Task<HttpResult> GetAsync(string url, IDictionary<string, string>? headers = null) =>
        SendAsync(new HttpRequestMessage(HttpMethod.Get, url), headers);

    public static Task<HttpResult> PostFormAsync(string url, IEnumerable<KeyValuePair<string, string>> form, IDictionary<string, string>? headers = null) =>
        SendAsync(new HttpRequestMessage(HttpMethod.Post, url) { Content = new FormUrlEncodedContent(form) }, headers);

    public static Task<HttpResult> PostJsonAsync(string url, string json, IDictionary<string, string>? headers = null) =>
        SendAsync(new HttpRequestMessage(HttpMethod.Post, url) { Content = new StringContent(json, Encoding.UTF8, "application/json") }, headers);

    public static Task<HttpResult> PutJsonAsync(string url, string json, IDictionary<string, string>? headers = null) =>
        SendAsync(new HttpRequestMessage(HttpMethod.Put, url) { Content = new StringContent(json, Encoding.UTF8, "application/json") }, headers);

    private static async Task<HttpResult> SendAsync(HttpRequestMessage request, IDictionary<string, string>? headers)
    {
        var hasCustomUserAgent = headers?.Keys.Any(k => string.Equals(k, "User-Agent", StringComparison.OrdinalIgnoreCase)) == true;
        if (!hasCustomUserAgent)
        {
            request.Headers.TryAddWithoutValidation("User-Agent", DefaultUserAgent);
        }

        if (headers is not null)
        {
            foreach (var (key, value) in headers)
            {
                request.Headers.TryAddWithoutValidation(key, value);
            }
        }

        try
        {
            using var response = await Client.SendAsync(request);
            var body = await response.Content.ReadAsStringAsync();
            return new HttpResult((int)response.StatusCode, body);
        }
        catch (Exception ex)
        {
            return new HttpResult(0, ex.Message);
        }
        finally
        {
            request.Dispose();
        }
    }
}
