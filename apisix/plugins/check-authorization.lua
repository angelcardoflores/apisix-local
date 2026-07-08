local core = require("apisix.core")
local http = require("resty.http")

local plugin_name = "check-authorization"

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

    local res, err = request_authorization()
    if not res then
        -- Un fallo de conexión aquí suele ser una conexión keepalive muerta (farmameterms
        -- se reinició mientras estaba en el pool), no una caída real. Un connect() nuevo
        -- abre una conexión fresca; si el servicio SÍ está caído, este intento fallará
        -- igual y se sigue fallando cerrado, solo que con un timeout extra.
        core.log.warn("check-authorization: primer intento falló (", err or "desconocido",
            "), reintentando con una conexión nueva")
        res, err = request_authorization()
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
