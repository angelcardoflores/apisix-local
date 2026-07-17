# Levanta el entorno casi-prod completo. Idempotente: se puede relanzar tras cambiar
# configuración (regenera el apisix.yaml derivado y recrea lo que haga falta).
#
#   .\casi-prod\up.ps1
#
# Requisitos: Docker Desktop arrancado y el .env del repo (mismo que usa dev).

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$compose = Join-Path $repoRoot 'docker-compose.casi-prod.yml'
$certsDir = Join-Path $PSScriptRoot 'certs'

# --- 1. Certificados autofirmados (solo si no existen) --------------------------------
# lb.*  : el TLS del borde (el cliente los verá; curl necesita -k).
# mock.*: el TLS del mock de NodoFarma (APISIX llega con verify: false).
function Find-OpenSsl {
    $cmd = Get-Command openssl -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    foreach ($p in @("$env:ProgramFiles\Git\usr\bin\openssl.exe", "$env:ProgramFiles\OpenSSL-Win64\bin\openssl.exe")) {
        if (Test-Path $p) { return $p }
    }
    throw 'No se encuentra openssl (viene con Git para Windows).'
}

if (-not (Test-Path (Join-Path $certsDir 'lb.key')) -or -not (Test-Path (Join-Path $certsDir 'mock.key'))) {
    $openssl = Find-OpenSsl
    if (-not (Test-Path $certsDir)) { New-Item -ItemType Directory -Path $certsDir | Out-Null }
    # El openssl de Git es MSYS: sin esto convierte "/CN=..." en una ruta de Windows.
    $env:MSYS_NO_PATHCONV = '1'
    # openssl escribe su progreso por stderr; en PowerShell 5.1 eso + EAP Stop aborta.
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    & $openssl req -x509 -newkey rsa:2048 -nodes -days 825 `
        -keyout (Join-Path $certsDir 'lb.key') -out (Join-Path $certsDir 'lb.crt') `
        -subj '/CN=localhost' -addext 'subjectAltName=DNS:localhost,DNS:lb' 2>$null
    & $openssl req -x509 -newkey rsa:2048 -nodes -days 825 `
        -keyout (Join-Path $certsDir 'mock.key') -out (Join-Path $certsDir 'mock.crt') `
        -subj '/CN=mock-nfv' -addext 'subjectAltName=DNS:mock-nfv,DNS:*.nodofarma.es' 2>$null
    $ErrorActionPreference = $prevEap
    if (-not (Test-Path (Join-Path $certsDir 'mock.crt')) -or -not (Test-Path (Join-Path $certsDir 'lb.crt'))) {
        throw 'Fallo generando los certificados.'
    }
    Write-Host 'Certificados autofirmados generados en casi-prod/certs/'
}

# --- 2. apisix.yaml derivado (SIEMPRE: recoge los cambios del original) ----------------
& (Join-Path $PSScriptRoot 'generate-apisix-yaml.ps1')

# --- 3. Levantar el stack ---------------------------------------------------------------
# Los rotadores comparten el PID namespace de su nodo APISIX: si el 'up' recrea los
# nodos con los rotadores vivos, docker no puede resolver el namespace viejo y la
# recreación se queda a medias (contenedores en 'Created'). Se eliminan ANTES y el
# propio 'up' los crea de cero cuando su nodo ya está arrancado.
docker compose -f $compose rm -sf log-rotator-1 log-rotator-2 | Out-Null
docker compose -f $compose up -d --build
if ($LASTEXITCODE -ne 0) { throw 'docker compose up ha fallado.' }

Write-Host ''
Write-Host '=== casi-prod levantado ==='
Write-Host '  Borde (TLS):     https://localhost:9443   (cert autofirmado: curl -k)'
Write-Host '  http->https:     http://localhost:9081'
Write-Host '  Kafka UI:        http://localhost:8082'
Write-Host '  Metricas nodo 1: http://localhost:9191/apisix/prometheus/metrics'
Write-Host '  Metricas nodo 2: http://localhost:9192/apisix/prometheus/metrics'
Write-Host ''
Write-Host 'Carga (k6):'
Write-Host '  docker compose -f docker-compose.casi-prod.yml --profile load run --rm k6 run /scripts/soak.js'
Write-Host '  docker compose -f docker-compose.casi-prod.yml --profile load run --rm k6 run /scripts/spike.js'
