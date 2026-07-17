<#
.SYNOPSIS
    Batería de pruebas end-to-end del stack apisix-local: APISIX + plugins propios
    (extract-soe, check-authorization, validate-conditions, *-token-rewrite,
    strip-json-fields, file-logger-pw) + farmameterms + logrotate + Fluent Bit + Kafka.

.DESCRIPTION
    Requiere el stack levantado: docker compose up -d
    Requiere: curl.exe (incluido en Windows 10/11), Docker Desktop, PowerShell 7+.

    DOS SOE DE PRUEBA, a propósito:
      - $TestSoe (290999): farmacia REAL de preproducción con las condiciones
        aceptadas en los 5 servicios. Se usa para las pruebas que deben demostrar
        que, con una farmacia autorizada, la petición SÍ llega al backend real
        (extract-soe + validate-conditions en verde). Ojo: esto significa que esas
        pruebas generan tráfico real contra preproducción de NodoFarma/RMEP con el
        SOE 290999 (sin credenciales de farmacia válidas, así que check-authorization
        y la falta de token siguen impidiendo cualquier mutación real -- ver sección 5).
      - $RejectedSoe (290123): mismo formato válido, pero NO dado de alta ->
        validate-conditions lo rechaza siempre con 403. Se usa para las pruebas que
        deben demostrar el fail-closed SIN tocar el backend real.

    TOKEN NFV REAL (sección 3b): si defines NFV_PHARMACY_CLIENT_ID, NFV_PHARMACY_CLIENT_SECRET,
    NFV_PHARMACY_SOE y NFV_PHARMACY_SCOPE en tu .env (plantilla en .env.example; NUNCA
    hardcodeados en este script), la batería pide un token NFV real con las credenciales
    de la farmacia y lo usa como 'Authorization: Bearer <token>' en los métodos que lo
    exigen (pingsingle/pingmixedbulk). Sin esas variables, la sección se omite (SKIP),
    no falla. El .env se carga automáticamente al arrancar el script.

    Las pruebas que requieren credenciales REALES de OTRO servicio (REP/RecetaPapel/
    PreciosNotificados) para obtener SU token, o un access_token real para mutar datos
    (registrarActividad), se documentan al final como pasos MANUALES.

.PARAMETER SkipKafkaOutageTest
    Omite la prueba de resiliencia que para y levanta el contenedor 'kafka' (sección 10).

.PARAMETER SkipRotationTest
    Omite la prueba de rotación de logs (sección 8), que fuerza un ciclo de logrotate.

.PARAMETER PharmacyClientId
    client_id de la farmacia de pruebas para pedir un token NFV real (sección 3b).
    Por defecto, $env:NFV_PHARMACY_CLIENT_ID (cargado desde .env si existe).

.PARAMETER PharmacyClientSecret
    client_secret de la farmacia de pruebas. Por defecto, $env:NFV_PHARMACY_CLIENT_SECRET.

.PARAMETER PharmacySoe
    SOE de la farmacia de pruebas (concof_pharmacy). Por defecto, $env:NFV_PHARMACY_SOE.

.PARAMETER PharmacyScope
    Scope OAuth de la farmacia de pruebas. Por defecto, $env:NFV_PHARMACY_SCOPE.

.EXAMPLE
    pwsh -File .\tests\test-battery.ps1

.EXAMPLE
    pwsh -File .\tests\test-battery.ps1 -SkipKafkaOutageTest
#>

param(
    [string]$BaseUrl     = "http://localhost:9080",
    [string]$FarmaBase   = "http://localhost:8001",
    [string]$KafkaUiBase = "http://localhost:8080",
    [switch]$SkipKafkaOutageTest,
    [switch]$SkipRotationTest,
    # Credenciales de la farmacia de pruebas para pedir un token NFV real (sección 3b).
    # Si se omiten, se leen de $env:NFV_PHARMACY_* (cargadas desde .env si existe) y,
    # si tampoco están ahí, la sección 3b se OMITE (no falla) con un aviso.
    [string]$PharmacyClientId     = "",
    [string]$PharmacyClientSecret = "",
    [string]$PharmacySoe          = "",
    [string]$PharmacyScope        = ""
)

$ErrorActionPreference = "Stop"
$Script:PassCount = 0
$Script:FailCount = 0
$Script:SkipCount = 0
$Script:FailDetails = @()

# Carga .env (si existe, junto a docker-compose.yml en la raiz del repo) en variables
# de entorno del proceso, sin pisar las que ya estuvieran definidas. Mismo fichero que
# usa docker compose -- asi el secreto de la farmacia de pruebas vive en un solo sitio
# (.env, en .gitignore) y nunca en este script.
function Import-DotEnv {
    param([string]$Path)
    if (-not (Test-Path $Path)) { return }
    Get-Content -Path $Path | ForEach-Object {
        $line = $_.Trim()
        if (-not $line -or $line.StartsWith("#")) { return }
        $idx = $line.IndexOf("=")
        if ($idx -lt 1) { return }
        $key = $line.Substring(0, $idx).Trim()
        $val = $line.Substring($idx + 1).Trim()
        if (-not [System.Environment]::GetEnvironmentVariable($key)) {
            [System.Environment]::SetEnvironmentVariable($key, $val)
        }
    }
}
Import-DotEnv -Path (Join-Path $PSScriptRoot "..\.env")

if (-not $PharmacyClientId)     { $PharmacyClientId     = $env:NFV_PHARMACY_CLIENT_ID }
if (-not $PharmacyClientSecret) { $PharmacyClientSecret = $env:NFV_PHARMACY_CLIENT_SECRET }
if (-not $PharmacySoe)          { $PharmacySoe          = $env:NFV_PHARMACY_SOE }
if (-not $PharmacyScope)        { $PharmacyScope         = $env:NFV_PHARMACY_SCOPE }
$HasPharmacyCreds = [bool]($PharmacyClientId -and $PharmacyClientSecret -and $PharmacySoe -and $PharmacyScope)

# SOE autorizado (farmacia real de preproducción con condiciones aceptadas en los 5
# servicios) -- usarlo para las pruebas que deben llegar de verdad al backend.
$TestSoe      = "290999"
# SOE con formato válido pero NO autorizado -- usarlo para probar el fail-closed
# (403) de validate-conditions sin tocar el backend real.
$RejectedSoe  = "290123"
$RunId        = Get-Date -Format "yyyyMMddHHmmssfff"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

function Write-Section {
    param([string]$Title)
    Write-Host ""
    Write-Host "==== $Title ====" -ForegroundColor Cyan
}

function Assert-Test {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][bool]$Condition,
        [string]$Detail = ""
    )
    if ($Condition) {
        Write-Host "  [PASS] $Name" -ForegroundColor Green
        $Script:PassCount++
    } else {
        Write-Host "  [FAIL] $Name -- $Detail" -ForegroundColor Red
        $Script:FailCount++
        $Script:FailDetails += "$Name -- $Detail"
    }
}

function Skip-Test {
    param([Parameter(Mandatory)][string]$Name, [string]$Reason = "")
    Write-Host "  [SKIP] $Name -- $Reason" -ForegroundColor DarkYellow
    $Script:SkipCount++
}

# Ejecuta curl.exe explícitamente (en PowerShell 'curl' es alias de Invoke-WebRequest).
function Invoke-Http {
    param(
        [string]$Method = "GET",
        [Parameter(Mandatory)][string]$Url,
        [string]$Body = $null,
        # Para bodies grandes (>32 KiB): se pasan por fichero, no por linea de comandos
        # (Windows limita la command line a ~32 KiB, y curl inline la superaria).
        [string]$BodyFile = $null,
        [string]$ContentType = $null,
        [string[]]$Headers = @()
    )
    $tmp = [System.IO.Path]::GetTempFileName()
    $curlArgs = @("-s", "-o", $tmp, "-w", "%{http_code}", "-X", $Method, $Url)
    foreach ($h in $Headers) { $curlArgs += @("-H", $h) }
    if ($ContentType) { $curlArgs += @("-H", "Content-Type: $ContentType") }
    if ($BodyFile) { $curlArgs += @("--data-binary", "@$BodyFile") }
    elseif ($null -ne $Body) { $curlArgs += @("--data-raw", $Body) }

    $status = & curl.exe @curlArgs
    $respBody = $null
    if (Test-Path $tmp) {
        $respBody = Get-Content -Raw -Path $tmp -ErrorAction SilentlyContinue
        Remove-Item $tmp -ErrorAction SilentlyContinue
    }
    return [pscustomobject]@{ Status = [int]$status; Body = $respBody }
}

function Invoke-ComposeExec {
    param([Parameter(Mandatory)][string]$Service, [Parameter(Mandatory)][string]$ShCommand)
    return (docker compose exec -T $Service sh -c $ShCommand 2>&1) -join "`n"
}

# Cuenta cuántas veces aparece $Pattern en un topic de Kafka, leyendo desde el principio.
# El consumidor no tiene fin natural -> se acota con --timeout-ms y se tolera el error
# de timeout (es el mecanismo normal para "leer todo lo que haya y parar").
function Get-KafkaPatternCount {
    param([Parameter(Mandatory)][string]$Topic, [Parameter(Mandatory)][string]$Pattern, [int]$TimeoutMs = 15000)
    $out = docker compose exec -T kafka /opt/kafka/bin/kafka-console-consumer.sh `
        --bootstrap-server localhost:9092 --topic $Topic --from-beginning `
        --timeout-ms $TimeoutMs 2>$null
    if (-not $out) { return 0 }
    return ($out | Select-String -SimpleMatch $Pattern -AllMatches | Measure-Object).Count
}

function Get-ApisixLogPatternCount {
    param([Parameter(Mandatory)][string]$GlobPattern, [Parameter(Mandatory)][string]$Pattern)
    $cmd = "grep -h -c -- '$Pattern' /usr/local/apisix/logs/$GlobPattern 2>/dev/null | awk '{s+=`$1} END {print s+0}'"
    $out = Invoke-ComposeExec -Service apisix -ShCommand $cmd
    $n = 0
    [void][int]::TryParse(($out.Trim()), [ref]$n)
    return $n
}

# Pide un token NFV real (client_credentials, credenciales de la FARMACIA, no del
# colegio) via /verify/3.0/oauth. check-authorization valida esas credenciales contra
# farmameterms y nfv-token-rewrite las sustituye por las del colegio (COF_*) antes de
# proxiar a NodoFarma real -- por eso el body que se envia aqui usa las credenciales
# ORIGINALES de la farmacia, no las del colegio.
function Get-NfvToken {
    param(
        [Parameter(Mandatory)][string]$BaseUrl,
        [Parameter(Mandatory)][string]$ClientId,
        [Parameter(Mandatory)][string]$ClientSecret,
        [Parameter(Mandatory)][string]$Soe,
        [Parameter(Mandatory)][string]$Scope
    )
    $body = "client_id=$ClientId&client_secret=$ClientSecret&grant_type=client_credentials&scope=$Scope&concof_pharmacy=$Soe"
    $r = Invoke-Http -Method POST -Url "$BaseUrl/verify/3.0/oauth" -ContentType "application/x-www-form-urlencoded" -Body $body
    $accessToken = $null
    if ($r.Status -eq 200 -and $r.Body) {
        try { $accessToken = ($r.Body | ConvertFrom-Json).access_token } catch {}
    }
    return [pscustomobject]@{ Status = $r.Status; Body = $r.Body; AccessToken = $accessToken }
}

# Mensajes que SOLO emite nuestro pipeline de plugins (nunca un backend real). Sirven para
# distinguir "el gateway corto la peticion" de "el backend respondio algo" -- mismo criterio
# que GatewayErrors.cs en la suite .NET (comparar solo el status HTTP no basta).
$Script:GatewayMarkers = @(
    "No se ha podido extraer el SOE",
    "Credenciales no autorizadas",
    "Error interno verificando la autorizacion", "Error interno verificando la autorización",
    "SOE o servicio no encontrado",
    "Condiciones no aceptadas",
    "Error de configuracion interna", "Error de configuración interna",
    "Error llamando al servicio de validacion", "Error llamando al servicio de validación"
)
function Test-GatewayBlock {
    param([string]$Body)
    if (-not $Body) { return $false }
    foreach ($m in $Script:GatewayMarkers) { if ($Body -like "*$m*") { return $true } }
    return $false
}
# La peticion llego de verdad al backend real: hubo respuesta y no es un bloqueo de plugins.
function Test-ReachedBackend {
    param($Resp)
    return ($Resp.Status -gt 0) -and (-not (Test-GatewayBlock $Resp.Body))
}

# ---------------------------------------------------------------------------
# 0. Preflight: contenedores arriba
# ---------------------------------------------------------------------------
Write-Section "0. Preflight -- estado de docker compose"

$expectedServices = @("apisix", "farmameterms", "kafka", "kafka-ui", "fluent-bit", "log-rotator")
$psJson = docker compose ps --format json | ForEach-Object { $_ | ConvertFrom-Json }
foreach ($svc in $expectedServices) {
    $entry = $psJson | Where-Object { $_.Service -eq $svc }
    $up = $entry -and ($entry.State -eq "running")
    Assert-Test -Name "Contenedor '$svc' en estado running" -Condition $up -Detail ($entry.State ?? "no encontrado")
}

# ---------------------------------------------------------------------------
# 1. Componentes base (alcanzables directamente, sin pasar por APISIX)
# ---------------------------------------------------------------------------
Write-Section "1. Componentes base"

$farmaAuth = Invoke-Http -Method POST -Url "$FarmaBase/check-authorization" `
    -ContentType "application/x-www-form-urlencoded" -Body "client_id=foo&client_secret=bar"
Assert-Test -Name "farmameterms /check-authorization responde (401 esperado con credenciales falsas)" `
    -Condition ($farmaAuth.Status -eq 401) -Detail "HTTP $($farmaAuth.Status)"

$farmaCondRejected = Invoke-Http -Method GET -Url "$FarmaBase/check-condiciones" `
    -Headers @("X-SOE: $RejectedSoe", "X-Service: Verifica")
Assert-Test -Name "farmameterms /check-condiciones con SOE NO autorizado -> 403" `
    -Condition ($farmaCondRejected.Status -eq 403) -Detail "HTTP $($farmaCondRejected.Status)"

$farmaCondOk = Invoke-Http -Method GET -Url "$FarmaBase/check-condiciones" `
    -Headers @("X-SOE: $TestSoe", "X-Service: Verifica")
Assert-Test -Name "farmameterms /check-condiciones con SOE autorizado ($TestSoe) -> 200" `
    -Condition ($farmaCondOk.Status -eq 200) -Detail "HTTP $($farmaCondOk.Status)"

$topics = docker compose exec -T kafka /opt/kafka/bin/kafka-topics.sh --list --bootstrap-server localhost:9092 2>$null
$expectedTopics = @("logs-nfv", "logs-rmep", "logs-recetaPapel", "logs-notificames", "logs-preciosNotificados", "logs-recetaVeterinaria")
foreach ($t in $expectedTopics) {
    Assert-Test -Name "Topic de Kafka '$t' existe" -Condition ($topics -contains $t) -Detail "topics: $($topics -join ', ')"
}

$kafkaUi = Invoke-Http -Method GET -Url "$KafkaUiBase/"
Assert-Test -Name "Kafka UI responde" -Condition ($kafkaUi.Status -eq 200) -Detail "HTTP $($kafkaUi.Status)"

# ---------------------------------------------------------------------------
# 2. extract-soe -- todas las fuentes + errores de validación
# ---------------------------------------------------------------------------
Write-Section "2. Plugin extract-soe (fuentes del SOE + validación de formato)"
Write-Host "  (usa `$RejectedSoe=$RejectedSoe para no tocar el backend real; ver tambien el ultimo caso con `$TestSoe)"

$r = Invoke-Http -Method GET -Url "$BaseUrl/stockfarma/algo"
Assert-Test -Name "Sin SOE en ningun sitio -> 400" -Condition ($r.Status -eq 400) -Detail "HTTP $($r.Status): $($r.Body)"

$r = Invoke-Http -Method GET -Url "$BaseUrl/stockfarma/$RejectedSoe/algo"
Assert-Test -Name "SOE en el path -> pasa de extract-soe (403 de validate-conditions)" -Condition ($r.Status -eq 403) -Detail "HTTP $($r.Status)"

$r = Invoke-Http -Method GET -Url "$BaseUrl/stockfarma/algo?idFarmacia=$RejectedSoe"
Assert-Test -Name "SOE en query string -> pasa de extract-soe" -Condition ($r.Status -eq 403) -Detail "HTTP $($r.Status)"

$r = Invoke-Http -Method GET -Url "$BaseUrl/stockfarma/algo" -Headers @("idFarmacia: $RejectedSoe")
Assert-Test -Name "SOE en cabecera -> pasa de extract-soe" -Condition ($r.Status -eq 403) -Detail "HTTP $($r.Status)"

$r = Invoke-Http -Method POST -Url "$BaseUrl/stockfarma/algo" -ContentType "application/json" -Body "{`"soe`":`"$RejectedSoe`"}"
Assert-Test -Name "SOE en body JSON -> pasa de extract-soe" -Condition ($r.Status -eq 403) -Detail "HTTP $($r.Status)"

$r = Invoke-Http -Method POST -Url "$BaseUrl/stockfarma/algo" -ContentType "application/x-www-form-urlencoded" -Body "soe=$RejectedSoe"
Assert-Test -Name "SOE en body form-urlencoded -> pasa de extract-soe" -Condition ($r.Status -eq 403) -Detail "HTTP $($r.Status)"

$r = Invoke-Http -Method GET -Url "$BaseUrl/stockfarma/algo?idFarmacia=990123"
Assert-Test -Name "SOE con provincia inexistente (990123) -> 400 (formato invalido)" -Condition ($r.Status -eq 400) -Detail "HTTP $($r.Status)"

$r = Invoke-Http -Method GET -Url "$BaseUrl/stockfarma/algo?idFarmacia=280123"
Assert-Test -Name "SOE con provincia real pero NO andaluza (280123, Madrid) -> 400" -Condition ($r.Status -eq 400) -Detail "HTTP $($r.Status)"

$r = Invoke-Http -Method GET -Url "$BaseUrl/stockfarma/algo?idFarmacia=291234"
Assert-Test -Name "SOE con 3er digito != 0 (291234) -> 400 (formato invalido)" -Condition ($r.Status -eq 400) -Detail "HTTP $($r.Status)"

$r = Invoke-Http -Method GET -Url "$BaseUrl/stockfarma/algo?idFarmacia=2901234"
Assert-Test -Name "SOE de 7 digitos (no exacto) -> 400 (formato invalido)" -Condition ($r.Status -eq 400) -Detail "HTTP $($r.Status)"

# Falso positivo: '290531' casa el patron andaluz (podria ser una fecha), pero va bajo
# 'expDate', un nombre NO reconocido -> el escaneo por nombre no debe confundirlo -> 400.
$r = Invoke-Http -Method POST -Url "$BaseUrl/stockfarma/algo" -ContentType "application/json" -Body "{`"expDate`":`"290531`"}"
Assert-Test -Name "Valor tipo fecha (290531) bajo nombre no reconocido -> NO se extrae -> 400" -Condition ($r.Status -eq 400) -Detail "HTTP $($r.Status): $($r.Body)"

# Mismo valor-fecha + un 'soe' reconocido: debe coger el soe (no la fecha) -> no se corta.
$r = Invoke-Http -Method POST -Url "$BaseUrl/stockfarma/algo" -ContentType "application/json" -Body "{`"expDate`":`"290531`",`"soe`":`"$TestSoe`"}"
Assert-Test -Name "Con fecha Y soe reconocido -> coge el soe, no la fecha (no se corta en 400/403)" `
    -Condition (($r.Status -ne 400) -and ($r.Status -ne 403)) -Detail "HTTP $($r.Status): $($r.Body)"

# SOE incrustado en un numero mayor en el path -> el escaneo (lookbehind/ahead) no lo extrae.
$r = Invoke-Http -Method GET -Url "$BaseUrl/stockfarma/2024290999/algo"
Assert-Test -Name "SOE incrustado en un numero mayor del path (2024290999) -> 400" -Condition ($r.Status -eq 400) -Detail "HTTP $($r.Status)"

# Con SOE AUTORIZADO, validate-conditions da 200 y la peticion sigue hasta el backend
# real (ruta inventada -> el backend respondera lo que sea, pero eso ya no es cosa
# nuestra: lo importante es que el pipeline no la corta en 400/403).
$r = Invoke-Http -Method GET -Url "$BaseUrl/stockfarma/algo?idFarmacia=$TestSoe"
Assert-Test -Name "SOE autorizado ($TestSoe) por query -> NO se corta en extract-soe/validate-conditions (llega al backend real)" `
    -Condition (($r.Status -ne 400) -and ($r.Status -ne 403)) -Detail "HTTP $($r.Status): $($r.Body)"

# ---------------------------------------------------------------------------
# 3. check-authorization -- endpoints de token, credenciales falsas -> 401 fail-closed
# ---------------------------------------------------------------------------
Write-Section "3. Plugin check-authorization (rutas de token, credenciales falsas)"

$tokenRoutes = @(
    @{ Name = "nfv-token";  Url = "$BaseUrl/verify/3.0/oauth";           Body = "client_id=fake&client_secret=fake&concof_pharmacy=$TestSoe" },
    @{ Name = "rep-token";  Url = "$BaseUrl/rmep/api/oauth/token";       Body = "username=fake&password=fake&pharmacy=$TestSoe" },
    @{ Name = "recetaPapel-token"; Url = "$BaseUrl/recetaPapel/api/oauth/token"; Body = "username=fake&password=fake&pharmacy=$TestSoe" },
    @{ Name = "preno-token"; Url = "$BaseUrl/preno/api/oauth/token";     Body = "username=fake&password=fake&pharmacy=$TestSoe" },
    @{ Name = "recetaVeterinaria-token"; Url = "$BaseUrl/prescrivet/api/oauth/token"; Body = "username=fake&password=fake&pharmacy=$TestSoe" }
)
foreach ($t in $tokenRoutes) {
    $r = Invoke-Http -Method POST -Url $t.Url -ContentType "application/x-www-form-urlencoded" -Body $t.Body
    # 401 = farmameterms rechaza (caso normal). 500 = timeout puntual llamando a
    # farmameterms (fail-closed); si aparece de forma persistente, investigar farmameterms.
    $ok = ($r.Status -eq 401) -or ($r.Status -eq 500)
    Assert-Test -Name "$($t.Name): credenciales falsas -> 401 (o 500 fail-closed si timeout)" -Condition $ok -Detail "HTTP $($r.Status): $($r.Body)"
}

# ---------------------------------------------------------------------------
# 3b. Happy path con credenciales REALES de farmacia: pide un token NFV de verdad y
#     lo usa en los metodos que lo requieren (p.ej. pingsingle/pingmixedbulk exigen
#     Authorization: Bearer <token> -- sin el, NodoFarma responde 401
#     AuthorizationHeaderException antes de que este gateway pueda hacer nada mas).
# ---------------------------------------------------------------------------
Write-Section "3b. Token NFV real + metodos autenticados"

if (-not $HasPharmacyCreds) {
    Skip-Test -Name "Obtener token NFV real y probar metodos autenticados" `
        -Reason "faltan NFV_PHARMACY_CLIENT_ID/CLIENT_SECRET/SOE/SCOPE en el entorno o .env"
} else {
    $tokenResp = Get-NfvToken -BaseUrl $BaseUrl -ClientId $PharmacyClientId -ClientSecret $PharmacyClientSecret -Soe $PharmacySoe -Scope $PharmacyScope
    Assert-Test -Name "nfv-token con credenciales reales de farmacia -> 200" -Condition ($tokenResp.Status -eq 200) -Detail "HTTP $($tokenResp.Status): $($tokenResp.Body)"
    Assert-Test -Name "La respuesta trae un access_token" -Condition ([bool]$tokenResp.AccessToken) -Detail $tokenResp.Body

    if ($tokenResp.AccessToken) {
        $accessToken = $tokenResp.AccessToken

        $noAuth = Invoke-Http -Method GET -Url "$BaseUrl/verify/3.0/pingsingle"
        Assert-Test -Name "pingsingle SIN token -> bloqueado por falta de autenticacion (401)" `
            -Condition (($noAuth.Status -eq 401) -and ($noAuth.Body -match "AuthorizationHeaderException|NFV_SE_04")) -Detail "HTTP $($noAuth.Status): $($noAuth.Body)"

        $withAuth = Invoke-Http -Method GET -Url "$BaseUrl/verify/3.0/pingsingle" -Headers @("Authorization: Bearer $accessToken")
        Assert-Test -Name "pingsingle CON token real -> ya no lo bloquea la falta de autenticacion" `
            -Condition ($withAuth.Body -notmatch "AuthorizationHeaderException") -Detail "HTTP $($withAuth.Status): $($withAuth.Body)"

        $withAuthBulk = Invoke-Http -Method GET -Url "$BaseUrl/verify/3.0/pingmixedbulk" -Headers @("Authorization: Bearer $accessToken")
        Assert-Test -Name "pingmixedbulk CON token real -> ya no lo bloquea la falta de autenticacion" `
            -Condition ($withAuthBulk.Body -notmatch "AuthorizationHeaderException") -Detail "HTTP $($withAuthBulk.Status): $($withAuthBulk.Body)"

        # REP/RecetaPapel/PreciosNotificados usan password grant con las MISMAS credenciales
        # de farmacia; rep-token-rewrite las sustituye por las del colegio antes de proxiar,
        # asi que el backend real puede rechazarlas (no es fallo nuestro): lo que se prueba
        # es que el circuito completo se ejecuta y la peticion llega al intento de proxy.
        $otherTokenRoutes = @(
            @{ Name = "rep-token";         Url = "$BaseUrl/rmep/api/oauth/token" },
            @{ Name = "recetaPapel-token"; Url = "$BaseUrl/recetaPapel/api/oauth/token" },
            @{ Name = "preno-token";       Url = "$BaseUrl/preno/api/oauth/token" }
        )
        foreach ($ot in $otherTokenRoutes) {
            $ob = "username=$PharmacyClientId&password=$PharmacyClientSecret&grant_type=password&pharmacy=$PharmacySoe"
            $or = Invoke-Http -Method POST -Url $ot.Url -ContentType "application/x-www-form-urlencoded" -Body $ob
            Assert-Test -Name "$($ot.Name): credenciales reales -> llega al backend real (no se corta en el gateway)" `
                -Condition (Test-ReachedBackend $or) -Detail "HTTP $($or.Status): $($or.Body)"
        }
    }
}

# ---------------------------------------------------------------------------
# 4. validate-conditions -- rutas "resto" de cada servicio, SOE de pruebas -> 403 fail-closed
# ---------------------------------------------------------------------------
Write-Section "4. Plugin validate-conditions (rutas de negocio)"

$businessRoutes = @(
    # El catch-all NFV esta ACOTADO a los prefijos reales (/verify, /nodofarmaverificacion*):
    # un path fuera de ellos ya no enruta (404 sin log ni farmameterms, a proposito).
    @{ Name = "nfv-all (catch-all acotado)"; Url = "$BaseUrl/nodofarmaverificacion/3.0/cualquierCosa" },
    @{ Name = "rep-all (/rmep/*)";          Url = "$BaseUrl/rmep/algo" },
    @{ Name = "recetaPapel-all";            Url = "$BaseUrl/recetaPapel/algo" },
    @{ Name = "notificames-all";            Url = "$BaseUrl/stockfarma/algo" },
    @{ Name = "preciosNotificados-all";     Url = "$BaseUrl/preno/algo" }
)

Write-Host "  -- fail-closed con SOE NO autorizado ($RejectedSoe) --"
foreach ($b in $businessRoutes) {
    $r = Invoke-Http -Method GET -Url "$($b.Url)?idFarmacia=$RejectedSoe"
    Assert-Test -Name "$($b.Name): SOE no aceptado -> 403" -Condition ($r.Status -eq 403) -Detail "HTTP $($r.Status): $($r.Body)"
}

Write-Host "  -- alcance real con SOE autorizado ($TestSoe) --"
foreach ($b in $businessRoutes) {
    $r = Invoke-Http -Method GET -Url "$($b.Url)?idFarmacia=$TestSoe"
    # Rutas inventadas -> cada backend real responde lo que le parezca (400/401/403/404/500...).
    # Lo que probamos aqui es que NUESTRO gateway no la corta el mismo (network error / sin respuesta).
    Assert-Test -Name "$($b.Name): SOE autorizado -> llega al backend real (no se pierde en el gateway)" `
        -Condition ($r.Status -gt 0) -Detail "HTTP $($r.Status): $($r.Body)"
}

Write-Host "  -- superficie de ataque: paths fuera de todo prefijo NO enrutan --"
# El gateway se expone a internet: un path desconocido debe recibir el 404 de APISIX
# SIN ejecutar plugins (ni linea en el log de negocio/Kafka, ni llamada a farmameterms),
# aunque el atacante incluya un valor con forma de SOE valido. Si esto devolviera
# 400/403/200 es que volvio a enrutar por un catch-all total: regresion de seguridad.
$r = Invoke-Http -Method GET -Url "$BaseUrl/cualquierCosa?idFarmacia=$TestSoe"
Assert-Test -Name "path desconocido con SOE valido -> 404 sin enrutar (no toca farmameterms ni Kafka)" `
    -Condition ($r.Status -eq 404 -and $r.Body -match 'Route Not Found') -Detail "HTTP $($r.Status): $($r.Body)"

# ---------------------------------------------------------------------------
# 5. strip-json-fields -- /rmep/registrarActividad con SOE AUTORIZADO ($TestSoe):
#    validate-conditions da 200, asi que la peticion SI llega a before_proxy (donde
#    strip-json-fields recorta precio/identificadoresProducto/hojaHCP) y al RMEP real.
#    NOTA DE SEGURIDAD: sin un access_token real (Authorization: Bearer ...) el RMEP
#    real rechaza con 400 "Token no valido" ANTES de registrar nada -- comprobado en
#    preproduccion. Es decir, esta prueba SIEMPRE es de solo lectura/pipeline: no crea
#    actividad real mientras no se le añada un token de farmacia valido.
# ---------------------------------------------------------------------------
Write-Section "5. Plugin strip-json-fields (/rmep/registrarActividad, SOE autorizado)"

$stripNonce = "strip-$RunId"
$body = '{"soe":"' + $TestSoe + '","precio":9.99,"identificadoresProducto":["123"],"hojaHCP":"x","_nonce":"' + $stripNonce + '"}'
$r = Invoke-Http -Method POST -Url "$BaseUrl/rmep/registrarActividad" -ContentType "application/json" -Body $body
Assert-Test -Name "registrarActividad con SOE autorizado -> llega al RMEP real (before_proxy se ejecuta)" `
    -Condition ($r.Status -gt 0) -Detail "HTTP $($r.Status): $($r.Body)"

Start-Sleep -Seconds 2
$stripLogLine = Invoke-ComposeExec -Service apisix -ShCommand "grep -h -- '$stripNonce' /usr/local/apisix/logs/rmep-*.log 2>/dev/null"
Assert-Test -Name "La peticion aparece en el log de APISIX (rmep-*.log)" -Condition ([bool]$stripLogLine) -Detail "no se encontro la linea con nonce $stripNonce"

if ($stripLogLine) {
    Assert-Test -Name "snapshot_original_body: el log conserva 'precio' pese al recorte de strip-json-fields" -Condition ($stripLogLine -match '"precio":9\.99') -Detail $stripLogLine
    Assert-Test -Name "snapshot_original_body: el log conserva 'identificadoresProducto'" -Condition ($stripLogLine -match 'identificadoresProducto') -Detail $stripLogLine
    Assert-Test -Name "snapshot_original_body: el log conserva 'hojaHCP'" -Condition ($stripLogLine -match 'hojaHCP') -Detail $stripLogLine
}

# Variante con body GRANDE (>16k): nginx lo vuelca a un fichero temporal y
# ngx.req.get_body_data() devuelve nil -> el snapshot robusto (capture_req_body) debe
# leerlo del fichero y conservar el original igualmente.
$stripBigNonce = "strip-big-$RunId"
$stripBigBody = '{"soe":"' + $TestSoe + '","precio":9.99,"identificadoresProducto":["123"],"hojaHCP":"x","_nonce":"' + $stripBigNonce + '","filler":"' + ("A" * 20000) + '"}'
$r = Invoke-Http -Method POST -Url "$BaseUrl/rmep/registrarActividad" -ContentType "application/json" -Body $stripBigBody
Assert-Test -Name "registrarActividad con body >16k -> llega al RMEP real" -Condition ($r.Status -gt 0) -Detail "HTTP $($r.Status)"

Start-Sleep -Seconds 2
$stripBigLine = Invoke-ComposeExec -Service apisix -ShCommand "grep -h -- '$stripBigNonce' /usr/local/apisix/logs/rmep-*.log 2>/dev/null"
Assert-Test -Name "Body grande volcado a fichero: aparece en el log" -Condition ([bool]$stripBigLine) -Detail "no se encontro $stripBigNonce"
if ($stripBigLine) {
    Assert-Test -Name "Body grande: el snapshot conserva 'precio' (leido del fichero temporal)" -Condition ($stripBigLine -match '"precio":9\.99') -Detail "len=$($stripBigLine.Length)"
}

# ---------------------------------------------------------------------------
# 6. Rutas de refresh -- passthrough puro a backend real (sin extract-soe ni
#    validate-conditions), seguro: un refresh_token falso no muta nada.
#    NOTA: el backend real de NodoFarma responde 200 con {"error":...} en el body
#    en vez de un 4xx -- es una particularidad de ese backend, no de este gateway.
# ---------------------------------------------------------------------------
Write-Section "6. Rutas de refresh (passthrough a backend real)"

$refreshRoutes = @(
    @{ Name = "rep-refresh";             Url = "$BaseUrl/rmep/api/oauth/refresh" },
    @{ Name = "recetaPapel-refresh";     Url = "$BaseUrl/recetaPapel/api/oauth/refresh" },
    @{ Name = "preciosNotificados-ref";  Url = "$BaseUrl/preno/api/oauth/refresh" }
)
foreach ($rr in $refreshRoutes) {
    $r = Invoke-Http -Method POST -Url $rr.Url -ContentType "application/x-www-form-urlencoded" -Body "grant_type=refresh_token&refresh_token=fake-$RunId"
    $reachedBackend = ($r.Status -gt 0)
    Assert-Test -Name "$($rr.Name): llega al backend real y responde" -Condition $reachedBackend -Detail "HTTP $($r.Status): $($r.Body)"
}

# ---------------------------------------------------------------------------
# 7. file-logger-pw -- creación de fichero, JSON válido y enmascarado de datos
#    sensibles. Se usa la ruta de ping NFV: no requiere SOE ni credenciales válidas
#    y siempre se loguea, así que es un vehículo seguro y repetible.
# ---------------------------------------------------------------------------
Write-Section "7. Plugin file-logger-pw (log a fichero + enmascarado de datos sensibles)"

$nonce = "redact-$RunId"
$r = Invoke-Http -Method POST -Url "$BaseUrl/verify/3.0/pingsingle?_test=$nonce" `
    -Headers @("Authorization: Bearer super-secreto-$RunId", "Cookie: session=galleta-$RunId") `
    -ContentType "application/x-www-form-urlencoded" `
    -Body "password=miPasswordSecreto&client_secret=miSecretoDeCliente&refresh_token=miRefreshSecreto&otro=visible-$RunId"
Assert-Test -Name "Peticion de ping (para prueba de log) llega al backend real" -Condition ($r.Status -gt 0) -Detail "HTTP $($r.Status)"

Start-Sleep -Seconds 2
$logLine = Invoke-ComposeExec -Service apisix -ShCommand "grep -h -- '$nonce' /usr/local/apisix/logs/nfv-*.log 2>/dev/null"
Assert-Test -Name "La peticion aparece en el log de APISIX (nfv-*.log)" -Condition ([bool]$logLine) -Detail "no se encontro la linea con nonce $nonce"

if ($logLine) {
    $isValidJson = $true
    try { $null = $logLine | ConvertFrom-Json } catch { $isValidJson = $false }
    Assert-Test -Name "La linea de log es JSON valido" -Condition $isValidJson -Detail $logLine

    Assert-Test -Name "Cabecera Authorization enmascarada como [REDACTED]" -Condition ($logLine -match '"authorization":"\[REDACTED\]"') -Detail $logLine
    Assert-Test -Name "Cabecera Cookie enmascarada como [REDACTED]" -Condition ($logLine -match '"cookie":"\[REDACTED\]"') -Detail $logLine
    Assert-Test -Name "Campo 'password' del body enmascarado" -Condition ($logLine -match 'password=\[REDACTED\]') -Detail $logLine
    Assert-Test -Name "Campo 'client_secret' del body enmascarado" -Condition ($logLine -match 'client_secret=\[REDACTED\]') -Detail $logLine
    Assert-Test -Name "Campo 'refresh_token' del body enmascarado" -Condition ($logLine -match 'refresh_token=\[REDACTED\]') -Detail $logLine
    Assert-Test -Name "Campo no sensible ('otro') NO enmascarado" -Condition ($logLine -match "otro=visible-$RunId") -Detail $logLine

    # La comprobacion mas importante: que NINGUN secreto se cuele sin enmascarar.
    $noLeak = ($logLine -notmatch "miPasswordSecreto") -and ($logLine -notmatch "miSecretoDeCliente") `
        -and ($logLine -notmatch "miRefreshSecreto") -and ($logLine -notmatch "galleta-$RunId") `
        -and ($logLine -notmatch "super-secreto-$RunId")
    Assert-Test -Name "Ningun valor secreto aparece en claro en el log" -Condition $noLeak -Detail $logLine
}

# ---------------------------------------------------------------------------
# 7b. request-id (global_rules): cada peticion recibe un X-Request-Id UNICO que queda
#     en el log -- es la clave de deduplicacion aguas abajo (pipeline at-least-once).
# ---------------------------------------------------------------------------
Write-Section "7b. request-id (X-Request-Id unico por peticion)"

$reqidA = "reqid-a-$RunId"
$reqidB = "reqid-b-$RunId"
Invoke-Http -Method GET -Url "$BaseUrl/verify/3.0/pingsingle?_test=$reqidA" | Out-Null
Invoke-Http -Method GET -Url "$BaseUrl/verify/3.0/pingsingle?_test=$reqidB" | Out-Null
Start-Sleep -Seconds 2

$reqLineA = Invoke-ComposeExec -Service apisix -ShCommand "grep -h -- '$reqidA' /usr/local/apisix/logs/nfv-*.log 2>/dev/null | head -1"
$reqLineB = Invoke-ComposeExec -Service apisix -ShCommand "grep -h -- '$reqidB' /usr/local/apisix/logs/nfv-*.log 2>/dev/null | head -1"

$idA = $null; $idB = $null
if ($reqLineA -match '"x-request-id":"([^"]+)"') { $idA = $Matches[1] }
if ($reqLineB -match '"x-request-id":"([^"]+)"') { $idB = $Matches[1] }

Assert-Test -Name "Cada linea de log lleva x-request-id (clave de dedup)" -Condition ([bool]$idA -and [bool]$idB) -Detail "A=$idA B=$idB"
Assert-Test -Name "El x-request-id es UNICO por peticion" -Condition ([bool]$idA -and [bool]$idB -and ($idA -ne $idB)) -Detail "A=$idA B=$idB"

# ---------------------------------------------------------------------------
# 8. Rotación de logs (logrotate) -- fuerza un ciclo, comprueba que rota, que
#    APISIX reabre el fichero (SIGUSR1) y que NO se pierde ninguna línea.
# ---------------------------------------------------------------------------
if (-not $SkipRotationTest) {
    Write-Section "8. Rotacion de logs (logrotate + reapertura de APISIX)"

    $preRotateNonce = "pre-rotate-$RunId"
    Invoke-Http -Method GET -Url "$BaseUrl/verify/3.0/pingsingle?_test=$preRotateNonce" | Out-Null
    Start-Sleep -Seconds 1

    $rotateOut = Invoke-ComposeExec -Service log-rotator -ShCommand "logrotate -f -s /var/lib/logrotate/status /etc/logrotate.d/apisix-logs 2>&1; echo EXIT=`$?"
    $rotateOk = $rotateOut -match "EXIT=0" -and $rotateOut -notmatch "error:"
    Assert-Test -Name "logrotate -f se ejecuta sin errores de parseo" -Condition $rotateOk -Detail $rotateOut

    $rotatedFiles = Invoke-ComposeExec -Service apisix -ShCommand "ls /usr/local/apisix/logs/ 2>/dev/null | grep -E 'nfv-.*\.log\.1'"
    Assert-Test -Name "Aparecen ficheros nfv-*.log.1 tras la rotacion" -Condition ([bool]$rotatedFiles) -Detail $rotatedFiles

    $postRotateNonce = "post-rotate-$RunId"
    Invoke-Http -Method GET -Url "$BaseUrl/verify/3.0/pingsingle?_test=$postRotateNonce" | Out-Null
    Start-Sleep -Seconds 1

    $newFileHasIt = Invoke-ComposeExec -Service apisix -ShCommand "grep -l -- '$postRotateNonce' /usr/local/apisix/logs/nfv-*.log 2>/dev/null"
    Assert-Test -Name "Tras rotar, APISIX reabre y escribe en un fichero .log fresco (sin perder la peticion)" -Condition ([bool]$newFileHasIt) -Detail "no se encontro $postRotateNonce en ningun nfv-*.log"

    $oldDataIntact = Invoke-ComposeExec -Service apisix -ShCommand "grep -l -- '$preRotateNonce' /usr/local/apisix/logs/nfv-*.log.1 2>/dev/null"
    Assert-Test -Name "La peticion anterior a la rotacion sigue integra en el fichero .log.1" -Condition ([bool]$oldDataIntact) -Detail "no se encontro $preRotateNonce en ningun .log.1"
} else {
    Write-Section "8. Rotacion de logs -- OMITIDA (-SkipRotationTest)"
}

# ---------------------------------------------------------------------------
# 9. Fluent Bit -> Kafka: entrega sin perdidas (reconciliacion por nonce)
# ---------------------------------------------------------------------------
Write-Section "9. Fluent Bit -> Kafka (entrega sin perdidas)"

$batchN = 8
$batchPrefix = "fbkafka-$RunId"
for ($i = 0; $i -lt $batchN; $i++) {
    Invoke-Http -Method GET -Url "$BaseUrl/verify/3.0/pingsingle?_test=$batchPrefix-$i" | Out-Null
}
Write-Host "  Enviadas $batchN peticiones marcadas con prefijo '$batchPrefix'. Esperando flush de Fluent Bit..."
Start-Sleep -Seconds 8

$countInLog = Get-ApisixLogPatternCount -GlobPattern "nfv-*.log*" -Pattern $batchPrefix
Assert-Test -Name "Las $batchN peticiones aparecen en los ficheros de log de APISIX" -Condition ($countInLog -eq $batchN) -Detail "encontradas en log: $countInLog / $batchN"

$countInKafka = Get-KafkaPatternCount -Topic "logs-nfv" -Pattern $batchPrefix -TimeoutMs 20000
Assert-Test -Name "Las $batchN peticiones llegan al topic Kafka 'logs-nfv' (ninguna se pierde)" -Condition ($countInKafka -eq $batchN) -Detail "encontradas en Kafka: $countInKafka / $batchN"

# ---------------------------------------------------------------------------
# 9b. Body grande (>32k) -> Kafka: regresion del buffer del tail de Fluent Bit. Con el
#     buffer por defecto (32k) el tail descartaba el fichero entero y no llegaba nada.
# ---------------------------------------------------------------------------
Write-Section "9b. Linea de log grande (>32k) llega a Kafka (regresion del buffer)"

$bulkNonce = "bulk-$RunId"
$bulkFile = [System.IO.Path]::GetTempFileName()
('{"soe":"' + $TestSoe + '","_nonce":"' + $bulkNonce + '","filler":"' + ("A" * 60000) + '"}') | Set-Content -Path $bulkFile -NoNewline -Encoding ascii
$r = Invoke-Http -Method POST -Url "$BaseUrl/stockfarma/algo" -ContentType "application/json" -BodyFile $bulkFile
Remove-Item $bulkFile -ErrorAction SilentlyContinue
Assert-Test -Name "La peticion con body grande no la corta el gateway (extract-soe/validate-conditions)" -Condition (-not (Test-GatewayBlock $r.Body)) -Detail "HTTP $($r.Status)"

Start-Sleep -Seconds 2
$bulkLine = Invoke-ComposeExec -Service apisix -ShCommand "grep -h -- '$bulkNonce' /usr/local/apisix/logs/notificames-*.log 2>/dev/null | head -1"
$bulkLen = if ($bulkLine) { $bulkLine.Length } else { 0 }
Assert-Test -Name "La linea de log grande se escribe y supera el buffer por defecto (32k)" -Condition ($bulkLen -gt 32768) -Detail "len=$bulkLen"

$bulkInKafka = Get-KafkaPatternCount -Topic "logs-notificames" -Pattern $bulkNonce -TimeoutMs 20000
Assert-Test -Name "La linea grande llega a logs-notificames (buffer del tail ampliado)" -Condition ($bulkInKafka -ge 1) -Detail "encontradas: $bulkInKafka"

# ---------------------------------------------------------------------------
# 9c. Trazabilidad completa (request -> log -> Kafka) para las formas de pipeline que
#     no cubre la §9 (ping): ruta de negocio (extract-soe+validate-conditions) y
#     registrarActividad (con strip-json-fields). Exactly-once: cada nonce llega 1 vez.
# ---------------------------------------------------------------------------
Write-Section "9c. Trazabilidad extremo a extremo (log -> Kafka, exactly-once)"

# Forma 1: ruta de negocio de NotificaMES (SOE autorizado en el path).
$traceBiz = "trace-biz-$RunId"
$r = Invoke-Http -Method GET -Url "$BaseUrl/stockfarma/farmacia/ping/idFarmacia/${TestSoe}?swGestion=TestSW1.0&_test=$traceBiz"
Assert-Test -Name "Negocio: extract-soe/validate-conditions no bloquean (SOE autorizado)" -Condition (-not (Test-GatewayBlock $r.Body)) -Detail "HTTP $($r.Status): $($r.Body)"
Start-Sleep -Seconds 2
$traceBizKafka = Get-KafkaPatternCount -Topic "logs-notificames" -Pattern $traceBiz -TimeoutMs 20000
Assert-Test -Name "Negocio: la peticion llega EXACTAMENTE una vez a logs-notificames" -Condition ($traceBizKafka -eq 1) -Detail "encontradas: $traceBizKafka"

# Forma 2: registrarActividad (extract-soe + validate-conditions + strip-json-fields).
$traceStrip = "trace-strip-$RunId"
$traceBody = '{"soe":"' + $TestSoe + '","precio":9.99,"identificadoresProducto":["123"],"hojaHCP":"x","_nonce":"' + $traceStrip + '"}'
$r = Invoke-Http -Method POST -Url "$BaseUrl/rmep/registrarActividad" -ContentType "application/json" -Body $traceBody
Assert-Test -Name "registrarActividad: no se bloquea en el gateway (SOE autorizado)" -Condition (-not (Test-GatewayBlock $r.Body)) -Detail "HTTP $($r.Status)"
Start-Sleep -Seconds 2
$traceStripKafka = Get-KafkaPatternCount -Topic "logs-rmep" -Pattern $traceStrip -TimeoutMs 20000
Assert-Test -Name "registrarActividad: la peticion llega EXACTAMENTE una vez a logs-rmep" -Condition ($traceStripKafka -eq 1) -Detail "encontradas: $traceStripKafka"

# ---------------------------------------------------------------------------
# 10. Resiliencia: caida de Kafka -> Fluent Bit bufferiza en disco -> al volver
#     Kafka, entrega todo sin perdidas.
# ---------------------------------------------------------------------------
if (-not $SkipKafkaOutageTest) {
    Write-Section "10. Resiliencia ante caida de Kafka (bufferizado en disco)"

    Write-Host "  Parando el contenedor kafka..." -ForegroundColor Yellow
    docker compose stop kafka | Out-Null
    Start-Sleep -Seconds 3

    $outageN = 5
    $outagePrefix = "outage-$RunId"
    for ($i = 0; $i -lt $outageN; $i++) {
        # Con Kafka caido, APISIX y el fichero de log no se ven afectados (Fluent Bit
        # es quien bufferiza); solo comprobamos que la peticion se sigue sirviendo y logueando.
        Invoke-Http -Method GET -Url "$BaseUrl/verify/3.0/pingsingle?_test=$outagePrefix-$i" | Out-Null
    }
    Start-Sleep -Seconds 2

    $countInLogDuringOutage = Get-ApisixLogPatternCount -GlobPattern "nfv-*.log*" -Pattern $outagePrefix
    Assert-Test -Name "Con Kafka caido, las peticiones se siguen sirviendo y logueando en APISIX" -Condition ($countInLogDuringOutage -eq $outageN) -Detail "encontradas en log: $countInLogDuringOutage / $outageN"

    $flbVolume = (docker compose config --format json | ConvertFrom-Json).volumes.'flb-storage'.name
    if (-not $flbVolume) { $flbVolume = "apisix-local_flb-storage" }
    $bufferListing = (docker run --rm -v "${flbVolume}:/data" busybox sh -c "ls -la /data/tail.* 2>/dev/null") -join "`n"
    Assert-Test -Name "Fluent Bit tiene buffer en disco (storage.path) mientras Kafka esta caido" -Condition ([bool]$bufferListing) -Detail $bufferListing

    Write-Host "  Levantando el contenedor kafka de nuevo..." -ForegroundColor Yellow
    docker compose start kafka | Out-Null
    Start-Sleep -Seconds 15

    $countInKafkaAfterRecovery = Get-KafkaPatternCount -Topic "logs-nfv" -Pattern $outagePrefix -TimeoutMs 25000
    Assert-Test -Name "Tras recuperar Kafka, las $outageN peticiones bufferizadas llegan sin perdidas" -Condition ($countInKafkaAfterRecovery -eq $outageN) -Detail "encontradas en Kafka: $countInKafkaAfterRecovery / $outageN"

    # ----- 10b. farmameterms caido: fail-closed (500) + recuperacion del pool -----
    Write-Section "10b. Resiliencia ante caida de farmameterms (fail-closed + drenado del pool)"
    try {
        docker compose stop farmameterms | Out-Null
        Start-Sleep -Seconds 2

        $tk = Invoke-Http -Method POST -Url "$BaseUrl/verify/3.0/oauth" -ContentType "application/x-www-form-urlencoded" -Body "client_id=fake&client_secret=fake&concof_pharmacy=$TestSoe"
        Assert-Test -Name "farmameterms caido: check-authorization falla cerrado (500)" -Condition ($tk.Status -eq 500) -Detail "HTTP $($tk.Status): $($tk.Body)"

        $bz = Invoke-Http -Method GET -Url "$BaseUrl/stockfarma/algo?idFarmacia=$TestSoe"
        Assert-Test -Name "farmameterms caido: validate-conditions falla cerrado (500)" -Condition ($bz.Status -eq 500) -Detail "HTTP $($bz.Status): $($bz.Body)"
    } finally {
        docker compose start farmameterms | Out-Null
    }

    # farmameterms responde EN DIRECTO de nuevo
    $recovered = $false
    for ($i = 0; $i -lt 40; $i++) {
        $d = Invoke-Http -Method POST -Url "$FarmaBase/check-authorization" -ContentType "application/x-www-form-urlencoded" -Body "client_id=foo&client_secret=bar"
        if ($d.Status -eq 401) { $recovered = $true; break }
        Start-Sleep -Seconds 1
    }
    Assert-Test -Name "farmameterms responde de nuevo tras reiniciarlo" -Condition $recovered -Detail "no recupero en 40s"

    # Pequeno asentamiento: da margen a que la red del contenedor recien arrancado este
    # lista para APISIX (no solo el puerto host que comprueba $recovered).
    Start-Sleep -Seconds 3

    # El retry en bucle de los plugins DRENA las conexiones keepalive muertas: a traves de
    # APISIX, check-authorization deja de dar 500 y validate-conditions deja de emitir su error.
    $poolAuthOk = $false
    for ($i = 0; $i -lt 40; $i++) {
        $a = Invoke-Http -Method POST -Url "$BaseUrl/verify/3.0/oauth" -ContentType "application/x-www-form-urlencoded" -Body "client_id=fake&client_secret=fake&concof_pharmacy=$TestSoe"
        if ($a.Status -ne 500) { $poolAuthOk = $true; break }
        Start-Sleep -Seconds 1
    }
    Assert-Test -Name "El pool de check-authorization se recupera (drena conexiones muertas)" -Condition $poolAuthOk -Detail "sigue devolviendo 500"

    $poolValOk = $false
    for ($i = 0; $i -lt 40; $i++) {
        $v = Invoke-Http -Method GET -Url "$BaseUrl/stockfarma/algo?idFarmacia=$TestSoe"
        if ($v.Body -notmatch "Error llamando al servicio de validaci") { $poolValOk = $true; break }
        Start-Sleep -Seconds 1
    }
    Assert-Test -Name "El pool de validate-conditions se recupera" -Condition $poolValOk -Detail "sigue emitiendo error de validacion"

    # ----- 10c. Fluent Bit caido: APISIX sigue logueando; al volver, entrega sin perdidas -----
    Write-Section "10c. Resiliencia ante caida de Fluent Bit"
    $fbPrefix = "outage-fb-$RunId"
    try {
        docker compose stop fluent-bit | Out-Null
        Start-Sleep -Seconds 2
        for ($i = 0; $i -lt 5; $i++) { Invoke-Http -Method GET -Url "$BaseUrl/verify/3.0/pingsingle?_test=$fbPrefix-$i" | Out-Null }
        Start-Sleep -Seconds 2
        $fbLog = Get-ApisixLogPatternCount -GlobPattern "nfv-*.log*" -Pattern $fbPrefix
        Assert-Test -Name "Fluent Bit caido: APISIX sigue sirviendo y logueando (5/5)" -Condition ($fbLog -eq 5) -Detail "en log: $fbLog / 5"
        $fbKafkaDown = Get-KafkaPatternCount -Topic "logs-nfv" -Pattern $fbPrefix -TimeoutMs 8000
        Assert-Test -Name "Fluent Bit caido: nada nuevo llega a Kafka todavia" -Condition ($fbKafkaDown -eq 0) -Detail "en Kafka: $fbKafkaDown"
    } finally {
        docker compose start fluent-bit | Out-Null
    }
    Start-Sleep -Seconds 3
    $fbKafkaUp = Get-KafkaPatternCount -Topic "logs-nfv" -Pattern $fbPrefix -TimeoutMs 30000
    Assert-Test -Name "Al volver Fluent Bit, entrega las 5 pendientes sin perdidas" -Condition ($fbKafkaUp -eq 5) -Detail "en Kafka: $fbKafkaUp / 5"

    # ----- 10d. log-rotator caido: no afecta al trafico (es solo housekeeping) -----
    Write-Section "10d. Resiliencia ante caida de log-rotator"
    try {
        docker compose stop log-rotator | Out-Null
        $lr = Invoke-Http -Method GET -Url "$BaseUrl/verify/3.0/pingsingle?_test=logrot-$RunId"
        Assert-Test -Name "log-rotator caido: el trafico normal no se ve afectado" -Condition ($lr.Status -gt 0) -Detail "HTTP $($lr.Status)"
    } finally {
        docker compose start log-rotator | Out-Null
    }

    # ----- 10e. Kafka + Fluent Bit caidos a la vez: recuperan en orden sin perdidas -----
    Write-Section "10e. Resiliencia ante caida simultanea de Kafka y Fluent Bit"
    $dblPrefix = "outage-dbl-$RunId"
    try {
        docker compose stop kafka | Out-Null
        docker compose stop fluent-bit | Out-Null
        Start-Sleep -Seconds 3
        for ($i = 0; $i -lt 5; $i++) { Invoke-Http -Method GET -Url "$BaseUrl/verify/3.0/pingsingle?_test=$dblPrefix-$i" | Out-Null }
        Start-Sleep -Seconds 2
        $dblLog = Get-ApisixLogPatternCount -GlobPattern "nfv-*.log*" -Pattern $dblPrefix
        Assert-Test -Name "Doble caida: APISIX sigue logueando (5/5)" -Condition ($dblLog -eq 5) -Detail "en log: $dblLog / 5"

        docker compose start fluent-bit | Out-Null
        Start-Sleep -Seconds 3
        docker compose start kafka | Out-Null
        Start-Sleep -Seconds 15
        $dblKafka = Get-KafkaPatternCount -Topic "logs-nfv" -Pattern $dblPrefix -TimeoutMs 30000
        Assert-Test -Name "Tras recuperar ambos, las 5 peticiones llegan sin perdidas" -Condition ($dblKafka -eq 5) -Detail "en Kafka: $dblKafka / 5"
    } finally {
        docker compose start fluent-bit | Out-Null
        docker compose start kafka | Out-Null
    }
} else {
    Write-Section "10. Resiliencia (Kafka/farmameterms/Fluent Bit/log-rotator) -- OMITIDA (-SkipKafkaOutageTest)"
}

# ---------------------------------------------------------------------------
# 11. Servicio RecetaVeterinaria (Nodofarma Veterinaria / Prescrivet, /prescrivet/*)
# ---------------------------------------------------------------------------
Write-Section "11. Servicio RecetaVeterinaria (/prescrivet/*)"
Write-Host "  (mismo pipeline que REP: extract-soe + validate-conditions con Service=RecetaVeterinaria)"

$r = Invoke-Http -Method GET -Url "$BaseUrl/prescrivet/prescription?prescriptioncode=X"
Assert-Test -Name "prescription sin pharmacyid -> 400 (extract-soe)" -Condition ($r.Status -eq 400) -Detail "HTTP $($r.Status): $($r.Body)"

$r = Invoke-Http -Method GET -Url "$BaseUrl/prescrivet/prescription?prescriptioncode=X&pharmacyid=$RejectedSoe"
Assert-Test -Name "prescription con SOE rechazado en query -> 403 (Service=RecetaVeterinaria)" -Condition ($r.Status -eq 403) -Detail "HTTP $($r.Status): $($r.Body)"

$r = Invoke-Http -Method GET -Url "$BaseUrl/prescrivet/newcode?prescriptioncode=X&pharmacyid=$RejectedSoe"
Assert-Test -Name "newcode con SOE rechazado en query -> 403" -Condition ($r.Status -eq 403) -Detail "HTTP $($r.Status)"

$r = Invoke-Http -Method POST -Url "$BaseUrl/prescrivet/dispense/$RejectedSoe"
Assert-Test -Name "dispense con SOE en el PATH rechazado -> 403" -Condition ($r.Status -eq 403) -Detail "HTTP $($r.Status)"

$r = Invoke-Http -Method POST -Url "$BaseUrl/prescrivet/modify/$RejectedSoe"
Assert-Test -Name "modify con SOE en el PATH rechazado -> 403" -Condition ($r.Status -eq 403) -Detail "HTTP $($r.Status)"

# El servicio veterinario es NACIONAL, pero extract-soe solo reconoce provincias andaluzas.
# Para este colegio (solo Andalucia) es correcto; se documenta el limite.
$r = Invoke-Http -Method GET -Url "$BaseUrl/prescrivet/prescription?prescriptioncode=X&pharmacyid=280123"
Assert-Test -Name "pharmacyid de provincia NO andaluza (280123, Madrid) -> 400 (limite andaluz)" -Condition ($r.Status -eq 400) -Detail "HTTP $($r.Status)"

# ---------------------------------------------------------------------------
# Resumen
# ---------------------------------------------------------------------------
Write-Section "RESUMEN"
Write-Host "  Total: $($Script:PassCount + $Script:FailCount)  |  PASS: $($Script:PassCount)  |  FAIL: $($Script:FailCount)  |  SKIP: $($Script:SkipCount)"
if (-not $HasPharmacyCreds) {
    Write-Host "  (SKIP en 3b: define NFV_PHARMACY_CLIENT_ID/CLIENT_SECRET/SOE/SCOPE en .env para el token NFV real)" -ForegroundColor DarkYellow
}
if ($Script:FailCount -gt 0) {
    Write-Host ""
    Write-Host "  Fallos:" -ForegroundColor Red
    $Script:FailDetails | ForEach-Object { Write-Host "   - $_" -ForegroundColor Red }
    exit 1
} else {
    Write-Host "  Todo OK." -ForegroundColor Green
    exit 0
}

<#
=====================================================================================
 PRUEBAS MANUALES (requieren CREDENCIALES REALES de OTRO servicio, o mutan datos
 reales; no se automatizan aqui):

 A) Happy path de token NFV con credenciales reales de farmacia -- YA AUTOMATIZADO
    en la sección 3b (Get-NfvToken) si defines NFV_PHARMACY_CLIENT_ID/CLIENT_SECRET/
    SOE/SCOPE en tu .env. Equivalente manual:
      curl.exe -X POST http://localhost:9080/verify/3.0/oauth `
        -H "Content-Type: application/x-www-form-urlencoded" `
        --data "client_id=<id_real>&client_secret=<secret_real>&grant_type=client_credentials&scope=<scope_real>&concof_pharmacy=<SOE_real>"
    Comprobar: HTTP 200, y en nfv-*.log el request.body ya reescrito
    (client_id/scope del COLEGIO, no los originales de la farmacia).

 B) registrarActividad CON un access_token real de REP (obtenido con credenciales
    REP, vía /rmep/api/oauth/token -- no automatizado porque no tenemos esas
    credenciales) en la cabecera Authorization -- esta variante SI puede registrar
    actividad real en el RMEP:
      curl.exe -X POST http://localhost:9080/rmep/registrarActividad `
        -H "Content-Type: application/json" `
        -H "Authorization: Bearer <access_token_real>" `
        -d "{\"soe\":\"290999\",\"precio\":9.99,\"identificadoresProducto\":[\"123\"],\"hojaHCP\":\"x\"}"
    Comprobar: Nodofarma NO devuelve error por campos desconocidos (strip-json-fields
    los quita antes de proxiar) y el log rmep-*.log SI conserva esos campos.

 ATENCION: (A) y (B) generan actividad real contra preproduccion de NodoFarma con
 credenciales de farmacia. No lanzar contra una farmacia de produccion ni en bucle.
=====================================================================================
#>
