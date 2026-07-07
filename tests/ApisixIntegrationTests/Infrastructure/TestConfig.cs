namespace ApisixIntegrationTests.Infrastructure;

/// <summary>
/// Configuracion centralizada de la bateria. Se resuelve una vez al cargar el ensamblado
/// (ver <see cref="GlobalSetup"/>) y se comparte, de solo lectura, en todos los tests.
/// </summary>
public static class TestConfig
{
    public static string RepoRoot { get; } = FindRepoRoot();

    public static string BaseUrl => "http://localhost:9080";
    public static string FarmaBase => "http://localhost:8001";
    public static string KafkaUiBase => "http://localhost:8080";
    public static string KafkaBootstrapServers => "localhost:9092";

    /// <summary>
    /// SOE autorizado: farmacia REAL de preproduccion con las condiciones aceptadas en
    /// los 5 servicios (confirmado contra farmameterms). Usar para las pruebas que deben
    /// llegar de verdad al backend real.
    /// </summary>
    public const string TestSoe = "290999";

    /// <summary>
    /// SOE con formato valido pero NO autorizado -> validate-conditions lo rechaza
    /// siempre con 403. Usar para probar el fail-closed sin tocar el backend real.
    /// </summary>
    public const string RejectedSoe = "290123";

    // Credenciales de la farmacia de pruebas (mismas para NFV/REP/RecetaPapel/PreciosNotificados,
    // segun confirmacion del equipo). SECRETO: viven solo en .env, nunca hardcodeadas aqui.
    public static string? PharmacyClientId => Environment.GetEnvironmentVariable("NFV_PHARMACY_CLIENT_ID");
    public static string? PharmacyClientSecret => Environment.GetEnvironmentVariable("NFV_PHARMACY_CLIENT_SECRET");
    public static string? PharmacySoe => Environment.GetEnvironmentVariable("NFV_PHARMACY_SOE");
    public static string? PharmacyScope => Environment.GetEnvironmentVariable("NFV_PHARMACY_SCOPE");

    public static bool HasPharmacyCreds =>
        !string.IsNullOrWhiteSpace(PharmacyClientId) &&
        !string.IsNullOrWhiteSpace(PharmacyClientSecret) &&
        !string.IsNullOrWhiteSpace(PharmacySoe) &&
        !string.IsNullOrWhiteSpace(PharmacyScope);

    /// <summary>Identificador unico por ejecucion, para taggear peticiones (nonces) y no colisionar entre runs.</summary>
    public static string RunId { get; } = DateTime.UtcNow.ToString("yyyyMMddHHmmssfff");

    private static string FindRepoRoot()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !File.Exists(Path.Combine(dir.FullName, "docker-compose.yml")))
        {
            dir = dir.Parent;
        }

        return dir?.FullName
            ?? throw new InvalidOperationException("No se encontro docker-compose.yml subiendo desde " + AppContext.BaseDirectory);
    }
}
