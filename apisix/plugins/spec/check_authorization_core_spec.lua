-- Specs TDD para apisix/plugins/lib/check_authorization_core.lua (nucleo PURO de
-- check-authorization.lua: nada de resty.http/core.log, solo control de flujo y
-- decision -- testeable con 'resty' sin peticion real, ver tests/lua-unit/).
local core = require("apisix.plugins.lib.check_authorization_core")

describe("core.with_retries", function()
    it("devuelve el resultado del primer intento si tiene exito", function()
        local calls = 0
        local function request_fn()
            calls = calls + 1
            return { status = 200 }, nil
        end

        local res, err = core.with_retries(request_fn, 3)

        assert.are.equal(200, res.status)
        assert.is_nil(err)
        assert.are.equal(1, calls)
    end)

    it("reintenta tras un fallo de transporte y devuelve el exito posterior", function()
        local calls = 0
        local function request_fn()
            calls = calls + 1
            if calls < 3 then
                return nil, "connection refused"
            end
            return { status = 200 }, nil
        end

        local res, err = core.with_retries(request_fn, 3)

        assert.are.equal(200, res.status)
        assert.is_nil(err)
        assert.are.equal(3, calls)
    end)

    it("no hace mas intentos que max_attempts", function()
        local calls = 0
        local function request_fn()
            calls = calls + 1
            return nil, "connection refused"
        end

        local res, err = core.with_retries(request_fn, 3)

        assert.is_nil(res)
        assert.are.equal("connection refused", err)
        assert.are.equal(3, calls)
    end)

    it("devuelve el ultimo error si se agotan los intentos con errores distintos", function()
        local calls = 0
        local errors = { "boom1", "boom2", "boom3" }
        local function request_fn()
            calls = calls + 1
            return nil, errors[calls]
        end

        local res, err = core.with_retries(request_fn, 3)

        assert.is_nil(res)
        assert.are.equal("boom3", err)
    end)

    it("invoca on_attempt_failed en cada intento fallido, con el numero de intento y el error", function()
        local log = {}
        local calls = 0
        local function request_fn()
            calls = calls + 1
            if calls < 2 then
                return nil, "boom"
            end
            return { status = 200 }, nil
        end

        core.with_retries(request_fn, 3, function(attempt, err)
            table.insert(log, { attempt = attempt, err = err })
        end)

        assert.are.equal(1, #log)
        assert.are.equal(1, log[1].attempt)
        assert.are.equal("boom", log[1].err)
    end)

    it("no invoca on_attempt_failed si el primer intento tiene exito", function()
        local invoked = false
        local function request_fn() return { status = 200 }, nil end

        core.with_retries(request_fn, 3, function() invoked = true end)

        assert.is_false(invoked)
    end)

    it("funciona sin on_attempt_failed (parametro opcional)", function()
        local function request_fn() return nil, "boom" end
        assert.has_no.errors(function() core.with_retries(request_fn, 2) end)
    end)
end)

describe("core.resolve_outcome", function()
    it("200 autoriza: exit_status nil (continua el pipeline)", function()
        local outcome = core.resolve_outcome({ status = 200 }, nil)
        assert.is_nil(outcome.exit_status)
    end)

    it("fallo de transporte (res nil): exit_status 500 con mensaje generico", function()
        local outcome = core.resolve_outcome(nil, "connection refused")
        assert.are.equal(500, outcome.exit_status)
        assert.are.equal("Error interno verificando la autorización", outcome.message)
    end)

    it("fallo de transporte sin detalle de error: log_message usa 'desconocido'", function()
        local outcome = core.resolve_outcome(nil, nil)
        assert.is_not_nil(string.find(outcome.log_message, "desconocido", 1, true))
    end)

    it("fallo de transporte con detalle: el log_message incluye el error", function()
        local outcome = core.resolve_outcome(nil, "connection refused")
        assert.is_not_nil(string.find(outcome.log_message, "connection refused", 1, true))
    end)

    it("401 del backend: exit_status 401, mensaje generico (no expone detalle del backend)", function()
        local outcome = core.resolve_outcome({ status = 401 }, nil)
        assert.are.equal(401, outcome.exit_status)
        assert.are.equal("Credenciales no autorizadas", outcome.message)
    end)

    it("403 del backend: tambien mapea a 401 (cualquier status != 200 rechaza)", function()
        local outcome = core.resolve_outcome({ status = 403 }, nil)
        assert.are.equal(401, outcome.exit_status)
    end)

    it("500 del backend: tambien mapea a 401 (no se distingue de un simple rechazo)", function()
        local outcome = core.resolve_outcome({ status = 500 }, nil)
        assert.are.equal(401, outcome.exit_status)
    end)

    it("fallo de transporte no lleva log_message en el caso 200/401 (solo en el 500)", function()
        local outcome = core.resolve_outcome({ status = 401 }, nil)
        assert.is_nil(outcome.log_message)
    end)
end)

-- === Cobertura anadida tras la auditoria de huecos (clase A) ===
describe("core.with_retries (callback en el ULTIMO intento fallido)", function()
    it("invoca on_attempt_failed en CADA intento cuando fallan TODOS, incluido el ultimo", function()
        -- El spec previo solo probaba el callback con exito posterior (1 invocacion). Aqui
        -- se fija que, al agotar los intentos, el ultimo fallo tambien se notifica (N warns).
        local log = {}
        local function request_fn() return nil, "boom" end

        core.with_retries(request_fn, 3, function(attempt, err)
            table.insert(log, { attempt = attempt, err = err })
        end)

        assert.are.equal(3, #log)
        assert.are.equal(3, log[3].attempt)
        assert.are.equal("boom", log[3].err)
    end)
end)
