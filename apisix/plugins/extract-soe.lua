local core   = require("apisix.core")
local cjson  = require("cjson.safe")
local plugin = require("apisix.plugin")
-- Logica pura (validacion/escaneo del SOE) extraida a un modulo testeable en aislamiento
-- con `resty` (ver spec/soe_spec.lua). Aqui solo queda la fontaneria de ngx.req.
local soe    = require("apisix.plugins.lib.soe")

local plugin_name = "extract-soe"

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

-- Fuente 1: el SOE en el path (anclado para no capturar dígitos incrustados).
local function from_path()
    return soe.find_in_path(ngx.var.uri)
end

-- Fuente 2: parámetros con nombre de la query string.
local function from_query(names)
    return soe.find_by_names(ngx.req.get_uri_args(), names)
end

-- Fuente 3: cabeceras (mismos nombres que query/body; algunos servicios mandan
-- el SOE en un header, p.ej. CHECKALERT en 'pharmacyCode').
local function from_headers(ctx, names)
    if not names then
        return nil
    end
    for _, name in ipairs(names) do
        local v = core.request.header(ctx, name)
        if soe.is_valid_soe(v) then
            return tostring(v)
        end
    end
    return nil
end

-- Fuente 4: el body. Primero por nombre de parámetro (form-urlencoded o JSON) y,
-- como último recurso, escaneando el body en crudo. core.request.get_body cubre
-- también el caso de que nginx haya volcado el cuerpo a un fichero temporal.
local function from_body(names)
    local content_type = ngx.req.get_headers()["Content-Type"] or ""

    -- 4a. Form-urlencoded (API nativa de OpenResty)
    if string.find(content_type, "application/x-www-form-urlencoded", 1, true) then
        ngx.req.read_body()
        local post_args = ngx.req.get_post_args()
        if post_args then
            local v = soe.find_by_names(post_args, names)
            if v then return v end
        end
    end

    local body_data = core.request.get_body()
    if not body_data then return nil end

    -- 4b. JSON: buscar por nombre de campo (nivel 1)
    if string.find(content_type, "application/json", 1, true) then
        local body_json = cjson.decode(body_data)
        if body_json then
            local v = soe.find_by_names(body_json, names)
            if v then return v end
        end
    end

    -- 4c. Último recurso: escaneo por nombre en el body crudo (cubre JSON anidado y
    -- evita confundir fechas/otros números de 6 dígitos con el SOE).
    return soe.find_in_text(body_data, names)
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
