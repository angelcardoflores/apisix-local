# Genera casi-prod/generated/apisix.yaml a partir de apisix/apisix.yaml (la config REAL).
#
# Único cambio: dentro del bloque `upstreams:` (todo lo anterior a `plugin_metadata:`),
# los nodos pasan a apuntar al mock (mock-nfv:8443) y `verify: true` pasa a false
# (el mock usa certificado autofirmado). TODO LO DEMÁS queda byte a byte igual:
# mismas rutas, mismos plugins, mismos upstream_host (así se ejercita el pass_host:
# rewrite y el SNI reales). Regenerar tras cada cambio en apisix/apisix.yaml
# (casi-prod/up.ps1 lo hace siempre).

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$src = Join-Path $repoRoot 'apisix\apisix.yaml'
$outDir = Join-Path $PSScriptRoot 'generated'
$dst = Join-Path $outDir 'apisix.yaml'

if (-not (Test-Path $outDir)) { New-Item -ItemType Directory -Path $outDir | Out-Null }

$out = New-Object System.Collections.Generic.List[string]
$out.Add('# GENERADO por casi-prod/generate-apisix-yaml.ps1 a partir de apisix/apisix.yaml.')
$out.Add('# NO EDITAR A MANO: cualquier cambio va en apisix/apisix.yaml y se regenera.')
$out.Add('# Diferencia con el original: los upstreams apuntan al mock (mock-nfv:8443,')
$out.Add('# cert autofirmado -> verify: false). Rutas y plugins, identicos.')
$out.Add('')

$inUpstreams = $true
foreach ($line in (Get-Content $src -Encoding UTF8)) {
    if ($line -match '^plugin_metadata:') { $inUpstreams = $false }
    if ($inUpstreams) {
        $line = $line -replace '^(\s*)"[^"]+:\d+": 1\s*$', '$1"mock-nfv:8443": 1'
        $line = $line -replace '^(\s*)verify: true\s*$', '$1verify: false # mock local autofirmado (el original usa true)'
    }
    $out.Add($line)
}

# APISIX standalone exige que el fichero termine en #END; el original ya lo trae y se
# copia tal cual — esto es solo una red de seguridad.
if (-not ($out[$out.Count - 1] -match '#END')) {
    throw "apisix/apisix.yaml no termina en #END; revisa el fichero fuente."
}

[System.IO.File]::WriteAllLines($dst, $out, (New-Object System.Text.UTF8Encoding($false)))
Write-Host "Generado $dst ($($out.Count) lineas)"
