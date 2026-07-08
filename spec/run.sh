#!/usr/bin/env bash
# Ejecuta los unit tests de la LOGICA PURA de los plugins Lua con `resty` dentro de la
# imagen de APISIX. No requiere Lua/busted/luarocks en el host: solo Docker.
#   Uso:  ./spec/run.sh
set -euo pipefail

REPO="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
export MSYS_NO_PATHCONV=1   # Git Bash en Windows: no convertir la ruta /work

docker run --rm -v "$REPO:/work" -w /work apache/apisix:3.16.0-debian \
  sh -c 'ok=1; for f in spec/*_spec.lua; do echo "== $f =="; resty -I /work "$f" || ok=0; done; [ "$ok" = 1 ]'
