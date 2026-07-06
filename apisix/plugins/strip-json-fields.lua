-- Elimina campos JSON de nivel superior del body ANTES de reenviarlo al upstream.
-- Pensado para campos que nuestra API añade pero que Nodofarma no espera (p.ej.
-- precio, identificadoresProducto, hojaHCP en /rmep/registrarActividad).
--
-- Se ejecuta en la fase 'before_proxy' (no 'rewrite') a propósito: before_proxy corre
-- al FINAL de la fase access, después de que file-logger-pw haya capturado el body
-- ORIGINAL para el log/Kafka. Así el log conserva los campos propios de nuestra API
-- y Nodofarma nunca los llega a ver.
local core = require("apisix.core")

local plugin_name = "strip-json-fields"

local schema = {
    type = "object",
    properties = {
        fields = {
            type = "array",
            items = { type = "string", minLength = 1 },
            minItems = 1
        }
    },
    required = { "fields" },
    additionalProperties = false
}

local _M = {
    version  = 0.1,
    priority = 1000,
    name     = plugin_name,
    schema   = schema,
}

function _M.check_schema(conf)
    return core.schema.check(schema, conf)
end

function _M.before_proxy(conf, ctx)
    local content_type = ngx.req.get_headers()["Content-Type"] or ""
    if not string.find(content_type, "application/json", 1, true) then
        return
    end

    local body = core.request.get_body()
    if not body then
        return
    end

    local body_json = core.json.decode(body)
    if type(body_json) ~= "table" then
        return
    end

    local changed = false
    for _, field in ipairs(conf.fields) do
        if body_json[field] ~= nil then
            body_json[field] = nil
            changed = true
        end
    end

    if not changed then
        return
    end

    local encoded, err = core.json.encode(body_json)
    if not encoded then
        core.log.error("strip-json-fields: fallo al recodificar el body: ", err)
        return
    end

    ngx.req.set_body_data(encoded)
end

return _M
