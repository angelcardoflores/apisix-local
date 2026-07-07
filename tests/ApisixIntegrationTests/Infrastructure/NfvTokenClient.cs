using System.Text.Json;

namespace ApisixIntegrationTests.Infrastructure;

public sealed record NfvTokenResult(int Status, string Body, string? AccessToken);

/// <summary>
/// Pide un token NFV real (client_credentials, credenciales de la FARMACIA, no del
/// colegio) via /verify/3.0/oauth. check-authorization valida esas credenciales contra
/// farmameterms y nfv-token-rewrite las sustituye por las del colegio (COF_*) antes de
/// proxiar a NodoFarma real -- por eso el body enviado usa las credenciales ORIGINALES
/// de la farmacia, no las del colegio.
/// </summary>
public static class NfvTokenClient
{
    public static async Task<NfvTokenResult> GetTokenAsync(
        string clientId, string clientSecret, string soe, string scope)
    {
        var form = new Dictionary<string, string>
        {
            ["client_id"] = clientId,
            ["client_secret"] = clientSecret,
            ["grant_type"] = "client_credentials",
            ["scope"] = scope,
            ["concof_pharmacy"] = soe,
        };

        var result = await Http.PostFormAsync($"{TestConfig.BaseUrl}/verify/3.0/oauth", form);

        string? accessToken = null;
        if (result.Status == 200 && !string.IsNullOrWhiteSpace(result.Body))
        {
            try
            {
                using var doc = JsonDocument.Parse(result.Body);
                if (doc.RootElement.TryGetProperty("access_token", out var tokenProp))
                {
                    accessToken = tokenProp.GetString();
                }
            }
            catch (JsonException)
            {
                // Se deja accessToken en null; el test correspondiente lo reportara como fallo.
            }
        }

        return new NfvTokenResult(result.Status, result.Body, accessToken);
    }
}
