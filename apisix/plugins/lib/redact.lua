-- Enmascarado PURO de datos sensibles (credenciales/tokens) para el log. Sin dependencias
-- de APISIX: solo ngx.re + operaciones de string/tabla -> testeable en aislamiento con
-- `resty` (ver spec/redact_spec.lua). Lo consume file-logger-pw ANTES de escribir, para
-- que el secreto no toque ni el fichero ni Kafka.
local M = {}

M.REDACTED = "[REDACTED]"

-- Cabeceras a ocultar (en minúscula, como las guarda APISIX).
M.SENSITIVE_HEADERS = {
    ["authorization"]       = true,
    ["proxy-authorization"] = true,
    ["cookie"]              = true,
    ["set-cookie"]          = true,
}

-- Campos a ocultar dentro de los bodies (en minúscula).
M.SENSITIVE_FIELDS = {
    ["client_secret"] = true,
    ["password"]      = true,
    ["access_token"]  = true,
    ["refresh_token"] = true,
}

function M.headers(headers)
    if type(headers) ~= "table" then
        return
    end
    for name in pairs(M.SENSITIVE_HEADERS) do
        if headers[name] ~= nil then
            headers[name] = M.REDACTED
        end
    end
end

-- Oculta los campos sensibles de un objeto JSON (recursivo; cubre también arrays).
function M.json(obj)
    if type(obj) ~= "table" then
        return
    end
    for k, v in pairs(obj) do
        if type(k) == "string" and M.SENSITIVE_FIELDS[string.lower(k)] then
            obj[k] = M.REDACTED
        elseif type(v) == "table" then
            M.json(v)
        end
    end
end

-- Oculta el valor de los campos sensibles en un body form-urlencoded (string).
function M.form_string(s)
    for field in pairs(M.SENSITIVE_FIELDS) do
        local new = ngx.re.gsub(s, "(" .. field .. "=)[^&]*", "${1}" .. M.REDACTED, "ijo")
        if new then
            s = new
        end
    end
    return s
end

-- Aplica el enmascarado adecuado según el body sea objeto JSON o string (form).
function M.body(tbl, key)
    local b = tbl and tbl[key]
    if type(b) == "table" then
        M.json(b)
    elseif type(b) == "string" then
        tbl[key] = M.form_string(b)
    end
end

return M
