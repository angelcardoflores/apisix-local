-- Nucleo PURO de extract-soe.lua: toda la logica de reconocimiento/validacion del SOE
-- que NO necesita una peticion HTTP en curso (nada de ngx.req.*/ngx.var.*, solo ngx.re
-- -- que SI funciona fuera de una peticion real, ver tests/lua-unit/). Esto es lo que
-- permite hacer TDD con busted sin levantar nginx/APISIX: extract-soe.lua (el plugin)
-- se queda como un adaptador fino que reune los "materiales" (uri, query args, headers,
-- body) desde ngx/apisix.core y delega aqui la decision.
--
-- Desarrollado test-first (busted): ver apisix/plugins/spec/soe_core_spec.lua.
local _M = {}

-- Nucleo del patron SOE (codigo de farmacia): formato provincia(2) + "0" + 3 digitos.
-- Provincia restringida a las 8 ANDALUZAS: Almeria (04), Cadiz (11), Cordoba (14),
-- Granada (18), Huelva (21), Jaen (23), Malaga (29), Sevilla (41). Ej.: 290123.
local SOE_CORE = "(?:04|11|14|18|21|23|29|41)0\\d{3}"
-- Validacion EXACTA de un valor (anclado de inicio a fin)
local SOE_EXACT = "^" .. SOE_CORE .. "$"

_M.SOE_CORE = SOE_CORE
_M.SOE_EXACT = SOE_EXACT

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

return _M
