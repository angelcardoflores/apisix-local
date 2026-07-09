-- Nucleo PURO de extract-soe.lua: toda la logica de reconocimiento/validacion del SOE
-- que NO necesita una peticion HTTP en curso (nada de ngx.req.*/ngx.var.*, solo ngx.re
-- -- que SI funciona fuera de una peticion real, ver tests/lua-unit/). Esto es lo que
-- permite hacer TDD con busted sin levantar nginx/APISIX: extract-soe.lua (el plugin)
-- se queda como un adaptador fino que reune los "materiales" (uri, query args, headers,
-- body) desde ngx/apisix.core y delega aqui la decision.
--
-- Desarrollado test-first (busted): ver apisix/plugins/spec/soe_core_spec.lua.
local cjson = require("cjson.safe")

local _M = {}

-- Nucleo del patron SOE (codigo de farmacia): formato provincia(2) + "0" + 3 digitos.
-- Provincia restringida a las 8 ANDALUZAS: Almeria (04), Cadiz (11), Cordoba (14),
-- Granada (18), Huelva (21), Jaen (23), Malaga (29), Sevilla (41). Ej.: 290123.
local SOE_CORE = "(?:04|11|14|18|21|23|29|41)0\\d{3}"
-- Validacion EXACTA de un valor (anclado de inicio a fin)
local SOE_EXACT = "^" .. SOE_CORE .. "$"
-- Escaneo dentro de un texto: exige que el SOE NO este incrustado en un numero mayor
-- (p.ej. evita sacar 140123 de 2024140123). El SOE queda en el grupo 1.
local SOE_SCAN = "(?<!\\d)(" .. SOE_CORE .. ")(?!\\d)"

_M.SOE_CORE = SOE_CORE
_M.SOE_EXACT = SOE_EXACT
_M.SOE_SCAN = SOE_SCAN

function _M.is_valid_soe(value)
    if value == nil then
        return false
    end
    -- Forzamos a string por si el JSON parseo el valor como numero.
    local str_val = tostring(value)
    if #str_val ~= 6 then
        return false
    end
    return ngx.re.match(str_val, SOE_EXACT, "jo") ~= nil
end

-- Optimizacion: evita alojar tablas nuevas en memoria (Garbage Collector Friendly).
function _M.find_by_names(tbl, names)
    if not tbl or type(tbl) ~= "table" then
        return nil
    end

    -- 1. Intento rapido: coincidencia exacta (caso feliz, O(1) por nombre).
    for _, name in ipairs(names) do
        local val = tbl[name]
        if _M.is_valid_soe(val) then
            return tostring(val)
        end
    end

    -- 2. Caida: coincidencia insensitiva mapeando nombres en minusculas.
    local lowered_names = {}
    for i, name in ipairs(names) do
        lowered_names[i] = string.lower(name)
    end

    for k, v in pairs(tbl) do
        local lower_k = string.lower(k)
        for _, lname in ipairs(lowered_names) do
            if lower_k == lname and _M.is_valid_soe(v) then
                return tostring(v)
            end
        end
    end

    return nil
end

-- Busca en texto crudo un valor-SOE que vaya JUNTO a un nombre conocido (p.ej.
-- "idFarmacia":"290123" o idFarmacia=290123, a cualquier profundidad), para NO
-- confundir otros valores de 6 digitos (fechas de caducidad, ids...) con el SOE.
function _M.scan_by_names(text, names)
    if not text then
        return nil
    end
    for _, name in ipairs(names) do
        -- <nombre> ["]? [:=] ["]? <valor-SOE>   (cubre JSON y form)
        local pattern = "(?<![A-Za-z0-9_])" .. name
            .. "\"?\\s*[:=]\\s*\"?(" .. SOE_CORE .. ")(?!\\d)"
        local m = ngx.re.match(text, pattern, "ijo")
        if m then
            return m[1]
        end
    end
    return nil
end

-- Fuente "path": el SOE en la URI (anclado para no capturar digitos incrustados).
function _M.extract_from_uri(uri)
    if not uri then
        return nil
    end
    local m = ngx.re.match(uri, SOE_SCAN, "jo")
    if m then
        return m[1]
    end
    return nil
end

-- Fuente "body": primero por nombre de campo (si es JSON, decodificando el nivel 1) y,
-- como ultimo recurso, escaneando el texto crudo -- eso cubre tambien form-urlencoded,
-- JSON invalido, y JSON anidado (que la decodificacion de nivel 1 no ve).
function _M.resolve_body_text(content_type, raw_body, names)
    if not raw_body then
        return nil
    end

    content_type = content_type or ""
    if string.find(content_type, "application/json", 1, true) then
        local body_json = cjson.decode(raw_body)
        if body_json then
            local soe = _M.find_by_names(body_json, names)
            if soe then
                return soe
            end
        end
    end

    return _M.scan_by_names(raw_body, names)
end

-- Orquestador PURO: recibe los "materiales" ya extraidos por el adaptador (extract-soe.lua)
-- desde ngx/apisix.core, y aplica el orden de prioridad path -> query -> headers -> body.
function _M.resolve(materials, names)
    return _M.extract_from_uri(materials.uri)
        or _M.find_by_names(materials.query_args, names)
        or _M.find_by_names(materials.headers, names)
        or _M.resolve_body_text(materials.content_type, materials.raw_body, names)
end

return _M
