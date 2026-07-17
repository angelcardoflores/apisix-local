# Para y elimina el entorno casi-prod (contenedores + volúmenes: logs, buffers de
# Fluent Bit y datos de Kafka; es un banco de pruebas, no guarda nada de valor).
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
docker compose -f (Join-Path $repoRoot 'docker-compose.casi-prod.yml') down -v
