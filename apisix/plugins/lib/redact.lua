-- Nucleo PURO del enmascarado de file-logger-pw.lua: nada de ngx.req.*/ngx.var.*
-- (solo ngx.re, que SI funciona fuera de una peticion real, ver tests/lua-unit/).
-- Esto permite hacer TDD con busted sin levantar nginx/APISIX: file-logger-pw.lua
-- se queda como un adaptador fino que arma la entrada del log y delega aqui el
-- enmascarado y el nombrado del fichero por worker.
--
-- Desarrollado test-first (busted): ver apisix/plugins/spec/redact_spec.lua.
local cjson = require("cjson.safe")

local _M = {}

local REDACTED = "[REDACTED]"
_M.REDACTED = REDACTED

-- Cabeceras a ocultar (en minuscula, como las guarda APISIX).
local SENSITIVE_HEADERS = {
    ["authorization"]       = true,
    ["proxy-authorization"] = true,
    ["cookie"]              = true,
    ["set-cookie"]          = true,
}

-- Campos a ocultar dentro de los bodies (en minuscula).
local SENSITIVE_FIELDS = {
    ["client_secret"] = true,
    ["password"]      = true,
    ["access_token"]  = true,
    ["refresh_token"] = true,
}

function _M.redact_headers(headers)
    if type(headers) ~= "table" then
        return
    end
    for name in pairs(SENSITIVE_HEADERS) do
        if headers[name] ~= nil then
            headers[name] = REDACTED
        end
    end
end

-- Oculta los campos sensibles de un objeto JSON (recursivo; cubre tambien arrays).
function _M.redact_json(obj)
    if type(obj) ~= "table" then
        return
    end
    for k, v in pairs(obj) do
        if type(k) == "string" and SENSITIVE_FIELDS[string.lower(k)] then
            obj[k] = REDACTED
        elseif type(v) == "table" then
            _M.redact_json(v)
        end
    end
end

-- Oculta el valor de los campos sensibles en un body form-urlencoded (string).
function _M.redact_form_string(s)
    for field in pairs(SENSITIVE_FIELDS) do
        local new = ngx.re.gsub(s, "(" .. field .. "=)[^&]*", "${1}" .. REDACTED, "ijo")
        if new then
            s = new
        end
    end
    return s
end

-- Aplica el enmascarado adecuado segun el body sea objeto JSON o string (form).
function _M.redact_body(tbl, key)
    local b = tbl and tbl[key]
    if type(b) == "table" then
        _M.redact_json(b)
    elseif type(b) == "string" then
        tbl[key] = _M.redact_form_string(b)
    end
end

-- APISIX captura los bodies como STRING en crudo. Si el body es JSON valido, lo
-- convertimos a objeto anidado: al serializar el log sale minificado y sin doble-escapado.
-- Si no es JSON (XML, texto, form...), se deja tal cual.
function _M.maybe_decode_json(tbl, key)
    local s = tbl and tbl[key]
    if type(s) ~= "string" or #s == 0 then
        return
    end
    local decoded = cjson.decode(s)
    if decoded ~= nil then
        tbl[key] = decoded
    end
end

-- Recorta un body al tope de bytes indicado (usado por snapshot_original_body para no
-- guardar en ctx bodies arbitrariamente grandes). Sin tope, devuelve el body intacto.
function _M.truncate_body(body, max_bytes)
    if body and max_bytes and #body > max_bytes then
        return string.sub(body, 1, max_bytes)
    end
    return body
end

-- Inserta el id de worker antes de la ULTIMA extension del path (o al final si no
-- tiene extension), para que cada worker de nginx escriba a su propio fichero.
--   /usr/local/apisix/logs/nfv.log  ->  /usr/local/apisix/logs/nfv-<id>.log
function _M.per_worker_path(path, worker_id)
    local p, n = path:gsub("(%.[^./\\]*)$", "-" .. worker_id .. "%1")
    if n == 0 then
        p = path .. "-" .. worker_id
    end
    return p
end

return _M
