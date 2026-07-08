-- Logica PURA de extraccion/validacion del SOE (codigo de farmacia andaluz).
-- Sin dependencias de APISIX: solo ngx.re (PCRE) y operaciones de string/tabla, para
-- poder testearla en aislamiento con `resty`. El plugin extract-soe.lua la consume y le
-- pone la fontaneria de ngx.req (query / cabeceras / body / path).
local M = {}

-- Provincia andaluza(2) + "0" + 3 digitos. Almeria(04) Cadiz(11) Cordoba(14)
-- Granada(18) Huelva(21) Jaen(23) Malaga(29) Sevilla(41).
local SOE_CORE  = "(?:04|11|14|18|21|23|29|41)0\\d{3}"
local SOE_EXACT = "^" .. SOE_CORE .. "$"
-- Escaneo en texto: el SOE no debe estar incrustado en un numero mayor.
local SOE_SCAN  = "(?<!\\d)(" .. SOE_CORE .. ")(?!\\d)"

function M.is_valid_soe(value)
    if value == nil then return false end
    local s = tostring(value)
    if #s ~= 6 then return false end
    return ngx.re.match(s, SOE_EXACT, "jo") ~= nil
end

-- Busqueda por clave (query args / body JSON de nivel 1): nombre exacto y, si no,
-- insensible a mayusculas.
function M.find_by_names(tbl, names)
    if type(tbl) ~= "table" then return nil end
    for _, name in ipairs(names) do
        if M.is_valid_soe(tbl[name]) then
            return tostring(tbl[name])
        end
    end
    for k, v in pairs(tbl) do
        local lk = string.lower(k)
        for _, name in ipairs(names) do
            if lk == string.lower(name) and M.is_valid_soe(v) then
                return tostring(v)
            end
        end
    end
    return nil
end

-- Escaneo por NOMBRE en el texto crudo: solo acepta un valor-SOE que vaya JUNTO a un
-- nombre conocido (<nombre>["]?[:=]["]?<soe>). Asi no confunde fechas u otros numeros de
-- 6 digitos con el SOE, y cubre JSON anidado y form-urlencoded.
function M.find_in_text(text, names)
    if not text then return nil end
    for _, name in ipairs(names) do
        local pattern = "(?<![A-Za-z0-9_])" .. name
            .. "\"?\\s*[:=]\\s*\"?(" .. SOE_CORE .. ")(?!\\d)"
        local m = ngx.re.match(text, pattern, "ijo")
        if m then
            return m[1]
        end
    end
    return nil
end

-- Extraccion desde el path (anclada por no-digito).
function M.find_in_path(uri)
    if not uri then return nil end
    local m = ngx.re.match(uri, SOE_SCAN, "jo")
    if m then return m[1] end
    return nil
end

return M
