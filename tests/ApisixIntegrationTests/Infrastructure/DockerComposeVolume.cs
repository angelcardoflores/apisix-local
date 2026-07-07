namespace ApisixIntegrationTests.Infrastructure;

/// <summary>
/// La imagen de fluent-bit no tiene shell (no se puede 'docker compose exec' en ella),
/// asi que para inspeccionar su volumen de buffer en disco se monta desde un contenedor
/// auxiliar (busybox) de usar y tirar -- mismo truco que test-battery.ps1.
/// </summary>
public static class DockerComposeVolume
{
    public static async Task<string> ListFlbStorageAsync()
    {
        var volumeName = await ResolveVolumeNameAsync("flb-storage");
        var result = await DockerCompose.RunProcessAsync(
            "docker", $"run --rm -v {volumeName}:/data busybox sh -c \"ls -la /data/tail.* 2>/dev/null\"", TestConfig.RepoRoot);
        return (result.StdOut + result.StdErr).Trim();
    }

    private static async Task<string> ResolveVolumeNameAsync(string volumeKey)
    {
        var result = await DockerCompose.RunAsync("config --format json");
        try
        {
            using var doc = System.Text.Json.JsonDocument.Parse(result.StdOut);
            if (doc.RootElement.TryGetProperty("volumes", out var volumes) &&
                volumes.TryGetProperty(volumeKey, out var vol) &&
                vol.TryGetProperty("name", out var name))
            {
                return name.GetString() ?? FallbackName(volumeKey);
            }
        }
        catch (System.Text.Json.JsonException)
        {
            // se usa el nombre por defecto de docker compose (proyecto_volumeKey)
        }

        return FallbackName(volumeKey);
    }

    private static string FallbackName(string volumeKey) =>
        Path.GetFileName(TestConfig.RepoRoot).ToLowerInvariant() + "_" + volumeKey;
}
