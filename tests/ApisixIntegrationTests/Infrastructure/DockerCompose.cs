using System.Diagnostics;
using System.Text.Json;

namespace ApisixIntegrationTests.Infrastructure;

public sealed record ProcessResult(int ExitCode, string StdOut, string StdErr);

/// <summary>
/// Envoltorio fino sobre la CLI de 'docker compose', invocada como proceso externo desde
/// la raiz del repo. Se asume que el stack ya esta levantado ('docker compose up -d') --
/// no es Testcontainers porque el stack apunta a backends REALES de NodoFarma
/// preproduccion, no son contenedores efimeros de un solo test.
/// </summary>
public static class DockerCompose
{
    public static Task<ProcessResult> RunAsync(string arguments) =>
        RunProcessAsync("docker", "compose " + arguments, TestConfig.RepoRoot);

    public static async Task StopServiceAsync(string service) =>
        await RunAsync($"stop {service}");

    public static async Task StartServiceAsync(string service) =>
        await RunAsync($"start {service}");

    public static async Task<string> ExecAsync(string service, string shCommand)
    {
        // -T: sin pseudo-tty (evita ruido de control en la salida al invocarlo como proceso).
        var quoted = "\"" + shCommand.Replace("\"", "\\\"") + "\"";
        var result = await RunAsync($"exec -T {service} sh -c {quoted}");
        return (result.StdOut + result.StdErr).Trim();
    }

    public static async Task<bool> IsRunningAsync(string service)
    {
        var result = await RunAsync("ps --format json");
        foreach (var line in result.StdOut.Split('\n', StringSplitOptions.RemoveEmptyEntries))
        {
            try
            {
                using var doc = JsonDocument.Parse(line);
                var root = doc.RootElement;
                var svc = root.GetProperty("Service").GetString();
                var state = root.GetProperty("State").GetString();
                if (string.Equals(svc, service, StringComparison.OrdinalIgnoreCase))
                {
                    return string.Equals(state, "running", StringComparison.OrdinalIgnoreCase);
                }
            }
            catch (JsonException)
            {
                // 'docker compose ps --format json' puede devolver un array en vez de
                // NDJSON segun version; se reintenta el parseo como array mas abajo.
            }
        }

        try
        {
            using var arrayDoc = JsonDocument.Parse(result.StdOut);
            foreach (var entry in arrayDoc.RootElement.EnumerateArray())
            {
                var svc = entry.GetProperty("Service").GetString();
                var state = entry.GetProperty("State").GetString();
                if (string.Equals(svc, service, StringComparison.OrdinalIgnoreCase))
                {
                    return string.Equals(state, "running", StringComparison.OrdinalIgnoreCase);
                }
            }
        }
        catch (JsonException)
        {
            // Ninguno de los dos formatos parseo -> se considera no confirmable como 'running'.
        }

        return false;
    }

    public static async Task<ProcessResult> RunProcessAsync(string fileName, string arguments, string workingDirectory)
    {
        var psi = new ProcessStartInfo(fileName, arguments)
        {
            WorkingDirectory = workingDirectory,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            UseShellExecute = false,
        };

        using var process = Process.Start(psi) ?? throw new InvalidOperationException($"No se pudo iniciar el proceso '{fileName} {arguments}'");
        var stdOutTask = process.StandardOutput.ReadToEndAsync();
        var stdErrTask = process.StandardError.ReadToEndAsync();
        await process.WaitForExitAsync();
        return new ProcessResult(process.ExitCode, await stdOutTask, await stdErrTask);
    }
}
