local core = require("apisix.core")
local http = require("resty.http")

local plugin_name = "check-authorization"

-- Nº máximo de intentos ante fallo de TRANSPORTE (no de status HTTP). >1 para poder
-- DRENAR conexiones keepalive muertas del pool tras un reinicio de farmameterms:
-- un worker puede tener varias, y cada intento fallido descarta una.
local MAX_ATTEMPTS = 3

local schema = {
    type = "object",
    properties = {
        authorization_uri = {
            type    = "string",
            default = "http://farmameterms:8001/check-authorization"
        },
        timeout = {
            type    = "integer",
            minimum = 100,
            default = 1500 -- ms (connect/send/read)
        }
    },
    additionalProperties = false
}

local _M = {
    version  = 0.1,
    -- Prioridad ALTA: se ejecuta antes que extract-soe (2010) y que el
    -- *-token-rewrite (2000), para validar las credenciales REALES de la farmacia
    -- (en el body original) antes de que el rewrite las sustituya por las del colegio.
    priority = 2020,
    name     = plugin_name,
    schema   = schema,
}

function _M.check_schema(conf)
    return core.schema.check(schema, conf)
end

function _M.rewrite(conf, ctx)
    -- check-authorization recibe el BODY ORIGINAL (con las credenciales de la
    -- farmacia) y decide si están en el sistema, activas y correctas.
    local body = core.request.get_body()
    local content_type = core.request.header(ctx, "Content-Type")
        or "application/x-www-form-urlencoded"

    local function request_authorization()
        local httpc = http.new()
        -- El timeout DEBE fijarse aquí: request_uri no admite opción 'timeout'.
        httpc:set_timeout(conf.timeout)

        return httpc:request_uri(conf.authorization_uri, {
            method  = "POST",
            body    = body,
            headers = {
                ["Content-Type"] = content_type,
                ["Connection"]   = "keep-alive",
            },
            keepalive_timeout = 60000,
            keepalive_pool    = 256,
        })
    end

    -- Un fallo de transporte aquí suele ser una conexión keepalive MUERTA (farmameterms
    -- se reinició mientras estaba en el pool), no una caída real. Cada intento fallido
    -- descarta esa conexión; reintentamos en bucle para DRENAR el pool del worker (puede
    -- tener varias muertas). Si el servicio SÍ está caído, todos fallan igual y se sigue
    -- fallando cerrado (a costa de algo más de latencia).
    local res, err
    for attempt = 1, MAX_ATTEMPTS do
        res, err = request_authorization()
        if res then
            break
        end
        core.log.warn("check-authorization: intento ", attempt, "/", MAX_ATTEMPTS,
            " falló (", err or "desconocido", ")")
    end

    -- Fail-closed: si no se puede contactar con el servicio de autorización, se bloquea.
    if not res then
        core.log.error("check-authorization: error llamando al servicio: ", err or "desconocido")
        return core.response.exit(500, { message = "Error interno verificando la autorización" })
    end

    -- Solo 200 autoriza; cualquier otra respuesta rechaza la petición con 401.
    if res.status ~= 200 then
        return core.response.exit(401, { message = "Credenciales no autorizadas" })
    end

    -- 200: autorizado → continúa el resto del pipeline (extract-soe, validate-conditions,
    -- y finalmente el *-token-rewrite).
end

return _M
