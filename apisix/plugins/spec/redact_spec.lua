-- Specs TDD para apisix/plugins/lib/redact.lua (nucleo PURO del enmascarado de
-- file-logger-pw.lua: sin ngx.req.*/ngx.var.*, solo ngx.re -- testeable con 'resty'
-- fuera de una peticion real, ver tests/lua-unit/).
local redact = require("apisix.plugins.lib.redact")

describe("redact.redact_headers", function()
    it("no hace nada si headers no es una tabla", function()
        assert.has_no.errors(function() redact.redact_headers(nil) end)
    end)

    it("enmascara Authorization", function()
        local headers = { authorization = "Bearer secreto" }
        redact.redact_headers(headers)
        assert.are.equal("[REDACTED]", headers.authorization)
    end)

    it("enmascara Proxy-Authorization, Cookie y Set-Cookie", function()
        local headers = {
            ["proxy-authorization"] = "x",
            ["cookie"] = "y",
            ["set-cookie"] = "z",
        }
        redact.redact_headers(headers)
        assert.are.equal("[REDACTED]", headers["proxy-authorization"])
        assert.are.equal("[REDACTED]", headers["cookie"])
        assert.are.equal("[REDACTED]", headers["set-cookie"])
    end)

    it("no toca cabeceras no sensibles", function()
        local headers = { ["content-type"] = "application/json" }
        redact.redact_headers(headers)
        assert.are.equal("application/json", headers["content-type"])
    end)

    it("no añade la cabecera si no estaba presente", function()
        local headers = { ["content-type"] = "application/json" }
        redact.redact_headers(headers)
        assert.is_nil(headers.authorization)
    end)
end)

describe("redact.redact_json", function()
    it("no hace nada si el valor no es una tabla", function()
        assert.has_no.errors(function() redact.redact_json("no-es-tabla") end)
    end)

    it("enmascara un campo sensible de nivel superior", function()
        local obj = { client_secret = "shhh", otro = "visible" }
        redact.redact_json(obj)
        assert.are.equal("[REDACTED]", obj.client_secret)
        assert.are.equal("visible", obj.otro)
    end)

    it("enmascara password, access_token y refresh_token", function()
        local obj = { password = "a", access_token = "b", refresh_token = "c" }
        redact.redact_json(obj)
        assert.are.equal("[REDACTED]", obj.password)
        assert.are.equal("[REDACTED]", obj.access_token)
        assert.are.equal("[REDACTED]", obj.refresh_token)
    end)

    it("la deteccion del nombre de campo es insensible a mayusculas/minusculas", function()
        local obj = { Client_Secret = "shhh" }
        redact.redact_json(obj)
        assert.are.equal("[REDACTED]", obj.Client_Secret)
    end)

    it("desciende en objetos anidados", function()
        local obj = { datos = { credenciales = { password = "shhh" } } }
        redact.redact_json(obj)
        assert.are.equal("[REDACTED]", obj.datos.credenciales.password)
    end)

    it("desciende en arrays (tablas indexadas numericamente)", function()
        local obj = { items = { { access_token = "shhh" }, { otro = "x" } } }
        redact.redact_json(obj)
        assert.are.equal("[REDACTED]", obj.items[1].access_token)
        assert.are.equal("x", obj.items[2].otro)
    end)
end)

describe("redact.redact_form_string", function()
    it("enmascara el valor de un campo sensible sin tocar el resto", function()
        local out = redact.redact_form_string("client_secret=shhh&otro=visible")
        assert.are.equal("client_secret=[REDACTED]&otro=visible", out)
    end)

    it("es insensible a mayusculas/minusculas en el nombre del campo", function()
        local out = redact.redact_form_string("Password=shhh")
        assert.are.equal("Password=[REDACTED]", out)
    end)

    it("funciona cuando el campo sensible es el ultimo (sin '&' final)", function()
        local out = redact.redact_form_string("otro=visible&access_token=shhh")
        assert.are.equal("otro=visible&access_token=[REDACTED]", out)
    end)

    it("deja intacta una cadena sin campos sensibles", function()
        local out = redact.redact_form_string("a=1&b=2")
        assert.are.equal("a=1&b=2", out)
    end)
end)

describe("redact.redact_body", function()
    it("enmascara recursivamente si el body es una tabla (JSON ya decodificado)", function()
        local tbl = { body = { password = "shhh" } }
        redact.redact_body(tbl, "body")
        assert.are.equal("[REDACTED]", tbl.body.password)
    end)

    it("enmascara con regex si el body es un string (form-urlencoded)", function()
        local tbl = { body = "password=shhh&x=1" }
        redact.redact_body(tbl, "body")
        assert.are.equal("password=[REDACTED]&x=1", tbl.body)
    end)

    it("no hace nada si la clave no existe", function()
        local tbl = {}
        assert.has_no.errors(function() redact.redact_body(tbl, "body") end)
    end)
end)

describe("redact.maybe_decode_json", function()
    it("decodifica un string JSON valido en su clave", function()
        local tbl = { body = '{"a":1}' }
        redact.maybe_decode_json(tbl, "body")
        assert.are.equal(1, tbl.body.a)
    end)

    it("deja el valor tal cual si no es JSON valido", function()
        local tbl = { body = "no es json" }
        redact.maybe_decode_json(tbl, "body")
        assert.are.equal("no es json", tbl.body)
    end)

    it("no hace nada si el valor no es un string", function()
        local tbl = { body = 123 }
        assert.has_no.errors(function() redact.maybe_decode_json(tbl, "body") end)
        assert.are.equal(123, tbl.body)
    end)

    it("no hace nada si el string esta vacio", function()
        local tbl = { body = "" }
        redact.maybe_decode_json(tbl, "body")
        assert.are.equal("", tbl.body)
    end)
end)

describe("redact.per_worker_path", function()
    it("inserta el id de worker antes de la extension", function()
        assert.are.equal("/logs/nfv-0.log", redact.per_worker_path("/logs/nfv.log", 0))
    end)

    it("funciona con ids de worker distintos de 0", function()
        assert.are.equal("/logs/nfv-3.log", redact.per_worker_path("/logs/nfv.log", 3))
    end)

    it("añade el sufijo al final si el path no tiene extension", function()
        assert.are.equal("/logs/nfv-0", redact.per_worker_path("/logs/nfv", 0))
    end)

    it("solo afecta a la ULTIMA extension (respeta nombres con varios puntos)", function()
        assert.are.equal("/logs/nfv.access-0.log", redact.per_worker_path("/logs/nfv.access.log", 0))
    end)
end)

describe("redact.truncate_body", function()
    it("devuelve nil si el body es nil", function()
        assert.is_nil(redact.truncate_body(nil, 10))
    end)

    it("devuelve el body tal cual si no excede el tope", function()
        assert.are.equal("hola", redact.truncate_body("hola", 10))
    end)

    it("devuelve el body tal cual si mide EXACTAMENTE el tope", function()
        assert.are.equal("12345", redact.truncate_body("12345", 5))
    end)

    it("recorta el body a max_bytes si lo excede", function()
        assert.are.equal("12345", redact.truncate_body("1234567890", 5))
    end)

    it("sin max_bytes (nil), devuelve el body sin recortar", function()
        assert.are.equal("1234567890", redact.truncate_body("1234567890", nil))
    end)
end)

-- === Cobertura anadida tras la auditoria de huecos (clase A) ===
describe("redact.redact_json (campo sensible cuyo valor es una tabla)", function()
    it("colapsa el subarbol entero a [REDACTED] sin descender (rama elseif)", function()
        -- Si la clave es sensible y su valor es un objeto, NO se desciende: se reemplaza
        -- el subarbol completo. Determinista, pero fragil si alguien reordena el if/elseif.
        local obj = { access_token = { jwt = "x", exp = 1 } }
        redact.redact_json(obj)
        assert.are.equal("[REDACTED]", obj.access_token)
    end)
end)

describe("redact.redact_form_string (casos limite adicionales)", function()
    -- CARACTERIZACION del comportamiento ACTUAL (sobre-redaccion): el regex de form no
    -- ancla el inicio del nombre, asi que un campo NO sensible cuyo nombre TERMINA en uno
    -- sensible tambien se enmascara. Es seguro (no filtra) pero incorrecto.
    -- Ver docs/decisiones-pendientes.md (D2): si se adopta "match exacto de nombre de
    -- campo", este test debe pasar a esperar "xpassword=secreto".
    it("[caracterizacion] sobre-redacta un prefijo: xpassword=... -> xpassword=[REDACTED]", function()
        assert.are.equal("xpassword=[REDACTED]", redact.redact_form_string("xpassword=secreto"))
    end)

    it("enmascara TODAS las apariciones de un campo sensible repetido (gsub global)", function()
        assert.are.equal("password=[REDACTED]&password=[REDACTED]",
            redact.redact_form_string("password=a&password=b"))
    end)
end)

describe("redact.maybe_decode_json (literal JSON 'false')", function()
    -- El guard es 'decoded ~= nil' (no truthiness): por eso el literal 'false' se asigna.
    -- Si alguien lo cambiara a 'if decoded then', 'false' dejaria de decodificarse. Fijado.
    it("decodifica el literal 'false' a booleano false", function()
        local tbl = { body = "false" }
        redact.maybe_decode_json(tbl, "body")
        assert.are.equal(false, tbl.body)
    end)
end)
