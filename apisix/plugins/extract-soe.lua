local core = require("apisix.core")
local plugin = require("apisix.plugin")
local soe_core = require("apisix.plugins.lib.soe_core")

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

-- Fuente 3 (cabeceras): mismos nombres que query/body; algunos servicios mandan el SOE
-- en un header, p.ej. CHECKALERT en 'pharmacyCode'. core.request.header necesita 'ctx',
-- asi que esta busqueda por cabecera se queda aqui (no en soe_core, que es agnostico
-- de APISIX) y solo delega la DECISION (soe_core.find_by_names) a partir de una tabla
-- plana ya resuelta.
local function from_headers(ctx, names)
    local headers = {}
    for _, name in ipairs(names) do
        headers[name] = core.request.header(ctx, name)
    end
    return soe_core.find_by_names(headers, names)
end

-- Fuente 4 (body): igual que el original -- primero el atajo de form-urlencoded exacto
-- (necesita ngx.req.read_body/get_post_args, APIs de peticion en vivo) y, si no hay
-- suerte, delega en soe_core.resolve_body_text (JSON nivel 1 + escaneo de texto crudo).
-- core.request.get_body cubre tambien el caso de que nginx volcara el body a fichero.
local function from_body(names)
    local content_type = ngx.req.get_headers()["Content-Type"] or ""

    if string.find(content_type, "application/x-www-form-urlencoded", 1, true) then
        ngx.req.read_body()
        local post_args = ngx.req.get_post_args()
        local soe = post_args and soe_core.find_by_names(post_args, names)
        if soe then
            return soe
        end
    end

    return soe_core.resolve_body_text(content_type, core.request.get_body(), names)
end

function _M.rewrite(conf, ctx)
    local names = get_param_names(conf)
    -- Se busca el SOE en orden: path -> query -> headers -> body. El primero que aparezca
    -- gana. Cada fuente es una llamada PEREZOSA (evaluada por 'or' solo si la anterior
    -- fallo), igual que el original: evita, p.ej., leer el body si el SOE ya vino en el path.
    local soe_value = soe_core.extract_from_uri(ngx.var.uri)
        or soe_core.find_by_names(ngx.req.get_uri_args(), names)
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
