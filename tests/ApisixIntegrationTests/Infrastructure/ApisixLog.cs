namespace ApisixIntegrationTests.Infrastructure;

/// <summary>Helpers para inspeccionar los ficheros de log que escribe file-logger-pw dentro del contenedor apisix.</summary>
public static class ApisixLog
{
    /// <summary>Devuelve la primera linea que contenga 'pattern' en los ficheros que casan con globPattern (p.ej. "nfv-*.log").</summary>
    public static async Task<string?> FindLineAsync(string globPattern, string pattern)
    {
        var output = await DockerCompose.ExecAsync("apisix",
            $"grep -h -- '{Escape(pattern)}' /usr/local/apisix/logs/{globPattern} 2>/dev/null | head -1");
        return string.IsNullOrWhiteSpace(output) ? null : output;
    }

    /// <summary>Cuenta cuantas lineas (sumando todos los ficheros que casen el glob) contienen 'pattern'.</summary>
    public static async Task<int> CountAsync(string globPattern, string pattern)
    {
        var output = await DockerCompose.ExecAsync("apisix",
            $"grep -h -c -- '{Escape(pattern)}' /usr/local/apisix/logs/{globPattern} 2>/dev/null | awk '{{s+=$1}} END {{print s+0}}'");
        return int.TryParse(output.Trim(), out var n) ? n : 0;
    }

    public static async Task<string> ListFilesAsync(string globPattern)
    {
        return await DockerCompose.ExecAsync("apisix", $"ls /usr/local/apisix/logs/{globPattern} 2>/dev/null");
    }

    private static string Escape(string value) => value.Replace("'", "'\\''");
}
