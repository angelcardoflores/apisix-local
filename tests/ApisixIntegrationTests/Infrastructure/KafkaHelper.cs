namespace ApisixIntegrationTests.Infrastructure;

/// <summary>
/// Consulta Kafka SIEMPRE desde dentro del contenedor 'kafka' (docker compose exec),
/// nunca con un cliente Kafka nativo desde el host. Motivo comprobado en vivo: este
/// docker-compose.yml solo configura KAFKA_ADVERTISED_LISTENERS=PLAINTEXT://kafka:9092
/// (hostname interno de la red de Docker). Un cliente Kafka del host puede completar el
/// bootstrap inicial contra localhost:9092, pero en cuanto necesita hablar con el
/// group-coordinator/particiones reales, Kafka le devuelve 'kafka:9092' como direccion,
/// que el host no puede resolver -> fallos DNS constantes. Ejecutando kafka-topics.sh /
/// kafka-console-consumer.sh DENTRO del contenedor se evita el problema por completo
/// (ahi 'kafka:9092' si resuelve).
/// </summary>
public static class KafkaHelper
{
    public static async Task<int> CountMatchingAsync(string topic, string pattern, TimeSpan timeout)
    {
        var timeoutMs = (int)timeout.TotalMilliseconds;
        var escaped = pattern.Replace("'", "'\\''");
        var command =
            $"/opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 " +
            $"--topic {topic} --from-beginning --timeout-ms {timeoutMs} 2>/dev/null | grep -c -- '{escaped}'";

        var output = await DockerCompose.ExecAsync("kafka", command);
        var lastLine = output.Split('\n', StringSplitOptions.RemoveEmptyEntries).LastOrDefault() ?? "0";
        return int.TryParse(lastLine.Trim(), out var n) ? n : 0;
    }

    public static async Task<List<string>> ListTopicsAsync()
    {
        var output = await DockerCompose.ExecAsync("kafka",
            "/opt/kafka/bin/kafka-topics.sh --list --bootstrap-server localhost:9092");
        return output.Split('\n', StringSplitOptions.RemoveEmptyEntries).Select(l => l.Trim()).ToList();
    }
}
