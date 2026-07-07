namespace ApisixIntegrationTests.Infrastructure;

/// <summary>
/// Mensajes que SOLO puede emitir nuestro propio pipeline de plugins (nunca un backend
/// real de NodoFarma/RMEP). Sirven para distinguir "el gateway corto la peticion" de
/// "el backend real respondio algo" -- ambos pueden dar el mismo codigo HTTP (p.ej. 400),
/// asi que comparar solo el status no basta quimicamente para saber si el circuito
/// llego de verdad al backend.
/// </summary>
public static class GatewayErrors
{
    public static readonly string[] Markers =
    [
        "No se ha podido extraer el SOE",
        "Credenciales no autorizadas",
        "Error interno verificando la autorizacion",
        "Error interno verificando la autorización",
        "SOE o servicio no encontrado",
        "Condiciones no aceptadas",
        "Error de configuracion interna",
        "Error de configuración interna",
        "Error llamando al servicio de validacion",
        "Error llamando al servicio de validación",
    ];

    public static bool IsGatewayBlock(string? body) =>
        !string.IsNullOrEmpty(body) && Markers.Any(m => body.Contains(m, StringComparison.OrdinalIgnoreCase));

    /// <summary>La peticion llego de verdad al backend real: hubo respuesta y no es un bloqueo de nuestros propios plugins.</summary>
    public static bool ReachedRealBackend(HttpResult result) => result.Reached && !IsGatewayBlock(result.Body);

    /// <summary>
    /// openresty (no un backend real) devolviendo 502/504, o directamente sin respuesta:
    /// la RED hacia el backend real de preproduccion ha fallado (connect() refused,
    /// timeout...), algo fuera del control de este gateway. Sirve para marcar esos casos
    /// como inconclusive en vez de como fallo de nuestro pipeline.
    /// </summary>
    public static bool IsBackendConnectivityFailure(HttpResult result) =>
        !result.Reached ||
        ((result.Status is 502 or 504) && result.Body.Contains("Powered by", StringComparison.OrdinalIgnoreCase) && result.Body.Contains("APISIX", StringComparison.OrdinalIgnoreCase));
}
