local core = require("apisix.core")
local cjson = require("cjson.safe")
local plugin = require("apisix.plugin")

local plugin_name = "extract-soe"
-- Núcleo del patrón SOE (código de farmacia): formato provincia(2) + "0" + 3 dígitos.
-- Provincia restringida a las 8 ANDALUZAS: Almería (04), Cádiz (11), Córdoba (14),
-- Granada (18), Huelva (21), Jaén (23), Málaga (29), Sevilla (41). Ej.: 290123.
local SOE_CORE  = "(?:04|11|14|18|21|23|29|41)0\\d{3}"
-- Validación EXACTA de un valor (anclado de inicio a fin)
local SOE_EXACT = "^" .. SOE_CORE .. "$"
-- Escaneo dentro de un texto: exige que el SOE NO esté incrustado en un número
-- mayor (p.ej. evita sacar 140123 de 2024140123). El SOE queda en el grupo 1.
local SOE_SCAN  = "(?<!\\d)(" .. SOE_CORE .. ")(?!\\d)"

-- Nombres bajo los que puede venir el SOE (query/cabeceras/body). Se define UNA vez
-- en plugin_metadata (ver apisix.yaml). Esto es SOLO un fallback por si no hubiera
-- metadata, para no romper la extracción por nombre.
local DEFAULT_PARAM_NAMES = { "concof_pharmacy", "soe", "idFarmacia", "pharmacy", "pharmacyId", "farmacia", "pharmacyCode" }

local schema = {
    type = "object",
    properties = {
        -- Override OPCIONAL por ruta/servicio. Si no se pone, se usa el plugin_metadata
        -- global (y como último recurso, DEFAULT_PARAM_NAMES).
        param_names = {
            type = "array",
            items = { type = "string" }
        },
        -- Nombre fijo del servicio. Se inyecta en el contexto y lo usa
        -- validate-conditions (cabecera X-Service).
        service = {
            type = "string",
            minLength = 1
        }
    },
    required = { "service" },
    additionalProperties = false
}

-- Metadata global del plugin: aquí, UNA sola vez, se define param_names.
local metadata_schema = {
    type = "object",
    properties = {
        param_names = {
            type = "array",
            items = { type = "string" }
        }
    }
}

local _M = {
    version         = 0.1,
    priority        = 2010,
    name            = plugin_name,
    schema          = schema,
    metadata_schema = metadata_schema,
}

function _M.check_schema(conf, schema_type)
    if schema_type == core.schema.TYPE_METADATA then
        return core.schema.check(metadata_schema, conf)
    end
    return core.schema.check(schema, conf)
end

-- Resuelve la lista de nombres: override por conf → plugin_metadata → default de código.
local function get_param_names(conf)
    if conf.param_names then
        return conf.param_names
    end
    local metadata = plugin.plugin_metadata(plugin_name)
    if metadata and metadata.value and metadata.value.param_names then
        return metadata.value.param_names
    end
    return DEFAULT_PARAM_NAMES
end

local function is_valid_soe(value)
    if not value then return false end
    -- Forzamos a string por si el JSON parseó el valor como número
    local str_val = tostring(value)
    if #str_val ~= 6 then return false end
    return ngx.re.match(str_val, SOE_EXACT, "jo") ~= nil
end

-- Optimización: Evita alojar tablas nuevas en memoria (Garbage Collector Friendly)
local function find_by_names(tbl, names)
    if not tbl or type(tbl) ~= "table" then return nil end

    -- 1. Intento rápido: Coincidencia exacta (Caso feliz, O(1) por nombre)
    for _, name in ipairs(names) do
        local val = tbl[name]
        if is_valid_soe(val) then return tostring(val) end
    end

    -- 2. Caída: Coincidencia insensitiva mapeando nombres en minúsculas
    local lowered_names = {}
    for i, name in ipairs(names) do
        lowered_names[i] = string.lower(name)
    end

    for k, v in pairs(tbl) do
        local lower_k = string.lower(k)
        for _, lname in ipairs(lowered_names) do
            if lower_k == lname and is_valid_soe(v) then
                return tostring(v)
            end
        end
    end
    return nil
end

-- Busca en texto crudo un valor-SOE que vaya JUNTO a un nombre conocido
-- (p.ej. "idFarmacia":"290123" o idFarmacia=290123, a cualquier profundidad),
-- para NO confundir otros valores de 6 dígitos (fechas de caducidad, ids...) con el SOE.
local function scan_by_names(text, names)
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

-- Fuente 1: el SOE en el path (anclado para no capturar dígitos incrustados).
local function from_path()
    local m = ngx.re.match(ngx.var.uri, SOE_SCAN, "jo")
    if m then return m[1] end
    return nil
end

-- Fuente 2: parámetros con nombre de la query string.
local function from_query(param_names)
    return find_by_names(ngx.req.get_uri_args(), param_names)
end

-- Fuente 3: cabeceras (mismos nombres que query/body; algunos servicios mandan
-- el SOE en un header, p.ej. CHECKALERT en 'pharmacyCode').
local function from_headers(ctx, names)
    if not names then
        return nil
    end
    for _, name in ipairs(names) do
        local v = core.request.header(ctx, name)
        if is_valid_soe(v) then
            return tostring(v)
        end
    end
    return nil
end

-- Fuente 4: el body. Primero por nombre de parámetro (form-urlencoded o JSON) y,
-- como último recurso, escaneando el body en crudo. core.request.get_body cubre
-- también el caso de que nginx haya volcado el cuerpo a un fichero temporal.
local function from_body(param_names)
    local content_type = ngx.req.get_headers()["Content-Type"] or ""

    -- 3a. Form-urlencoded (API nativa de OpenResty)
    if string.find(content_type, "application/x-www-form-urlencoded", 1, true) then
        ngx.req.read_body()
        local post_args = ngx.req.get_post_args()
        if post_args then
            local soe = find_by_names(post_args, param_names)
            if soe then return soe end
        end
    end

    local body_data = core.request.get_body()
    if not body_data then return nil end

    -- 3b. JSON: buscar por nombre de campo
    if string.find(content_type, "application/json", 1, true) then
        local body_json = cjson.decode(body_data)
        if body_json then
            local soe = find_by_names(body_json, param_names)
            if soe then return soe end
        end
    end

    -- 3c. Último recurso: buscar en el body en crudo, pero SOLO un valor-SOE que
    -- acompañe a un nombre conocido (evita confundir p.ej. una fecha de caducidad
    -- con el SOE; cubre además JSON anidado que 3b no ve por mirar solo el nivel 1).
    return scan_by_names(body_data, param_names)
end

function _M.rewrite(conf, ctx)
    local names = get_param_names(conf)
    -- Se busca el SOE en orden: path -> query -> headers -> body. El primero que aparezca gana.
    local soe_value = from_path()
        or from_query(names)
        or from_headers(ctx, names)
        or from_body(names)

    if not soe_value then
        return core.response.exit(400, { message = "No se ha podido extraer el SOE de la petición" })
    end

    -- Inyección limpia en el contexto (service es fijo desde la config del plugin).
    ctx.soe_value     = soe_value
    ctx.service_value = conf.service
end

return _M
