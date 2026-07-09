#!/usr/bin/env bash
# Construye (si hace falta) y ejecuta los specs de busted para los plugins de APISIX.
# Uso: tests/lua-unit/run-tests.sh [ruta-de-specs]
set -euo pipefail
cd "$(dirname "$0")/../.."

docker build -q -t apisix-local-lua-unit -f tests/lua-unit/Dockerfile . > /dev/null
# Ruta ABSOLUTA: 'resty' no resuelve rutas relativas de forma fiable al invocar el CLI
# de busted como script (su cwd interno no coincide siempre con la del shell).
docker run --rm -v "$(pwd):/work" apisix-local-lua-unit "/work/${1:-apisix/plugins/spec}"
