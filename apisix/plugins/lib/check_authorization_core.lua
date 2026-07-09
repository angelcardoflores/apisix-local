-- Nucleo PURO de check-authorization.lua: la politica de reintentos y la decision
-- de que responder, sin resty.http/core.log/core.response (testeable con busted
-- inyectando un request_fn falso, sin llamada HTTP real, ver tests/lua-unit/).
--
-- Desarrollado test-first (busted): ver apisix/plugins/spec/check_authorization_core_spec.lua.
local _M = {}

-- Llama a request_fn() hasta max_attempts veces, deteniendose en el primer exito
-- (request_fn devuelve un 'res' truthy). Si todos los intentos fallan, devuelve
-- nil y el error del ULTIMO intento. on_attempt_failed (opcional) se invoca tras
-- cada intento fallido con (numero_de_intento, error) -- pensado para que el
-- adaptador registre un log, sin que este modulo dependa de core.log.
function _M.with_retries(request_fn, max_attempts, on_attempt_failed)
    local res, err
    for attempt = 1, max_attempts do
        res, err = request_fn()
        if res then
            return res, nil
        end
        if on_attempt_failed then
            on_attempt_failed(attempt, err)
        end
    end
    return nil, err
end

-- Traduce el resultado de la llamada de autorizacion en que hacer: exit_status
-- nil significa "autorizado, continua el pipeline". log_message (solo presente
-- en el fallo de transporte) es para que el adaptador lo registre con core.log;
-- el 'message' de cara al cliente nunca expone detalle del backend.
function _M.resolve_outcome(res, err)
    if not res then
        return {
            exit_status = 500,
            message     = "Error interno verificando la autorización",
            log_message = "check-authorization: error llamando al servicio: " .. (err or "desconocido"),
        }
    end

    if res.status ~= 200 then
        return { exit_status = 401, message = "Credenciales no autorizadas" }
    end

    return { exit_status = nil }
end

return _M
