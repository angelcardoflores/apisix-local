namespace ApisixIntegrationTests.Infrastructure;

/// <summary>
/// Carga variables desde el .env de la raiz del repo (el mismo que usa docker compose),
/// sin pisar variables ya definidas en el proceso. Asi los secretos (client_secret de
/// farmacia, etc.) nunca se hardcodean en el codigo de test -- viven solo en .env,
/// que esta en .gitignore.
/// </summary>
public static class DotEnv
{
    public static void Load(string path)
    {
        if (!File.Exists(path))
        {
            return;
        }

        foreach (var rawLine in File.ReadAllLines(path))
        {
            var line = rawLine.Trim();
            if (line.Length == 0 || line.StartsWith('#'))
            {
                continue;
            }

            var idx = line.IndexOf('=');
            if (idx < 1)
            {
                continue;
            }

            var key = line[..idx].Trim();
            var value = line[(idx + 1)..].Trim();

            if (Environment.GetEnvironmentVariable(key) is null)
            {
                Environment.SetEnvironmentVariable(key, value);
            }
        }
    }
}
