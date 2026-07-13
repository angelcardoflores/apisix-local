-- Specs TDD para apisix/plugins/lib/soe_core.lua (nucleo PURO de extract-soe.lua: sin
-- ngx.req.*/ngx.var.* -- solo ngx.re, testeable con 'resty' fuera de una peticion real).
local soe_core = require("apisix.plugins.lib.soe_core")

describe("soe_core.is_valid_soe", function()
    -- Provincias andaluzas validas: Almeria(04) Cadiz(11) Cordoba(14) Granada(18)
    -- Huelva(21) Jaen(23) Malaga(29) Sevilla(41).
    local valid_soes = { "040123", "110123", "140123", "180123", "210123", "230123", "290123", "410123" }
    for _, soe in ipairs(valid_soes) do
        it("acepta un SOE valido de provincia andaluza: " .. soe, function()
            assert.is_true(soe_core.is_valid_soe(soe))
        end)
    end

    it("rechaza una provincia no andaluza (Madrid, 28)", function()
        assert.is_false(soe_core.is_valid_soe("280123"))
    end)

    it("rechaza una provincia que no existe", function()
        assert.is_false(soe_core.is_valid_soe("990123"))
    end)

    it("rechaza si el 3er digito no es 0", function()
        assert.is_false(soe_core.is_valid_soe("291123"))
    end)

    it("rechaza una longitud distinta de 6", function()
        assert.is_false(soe_core.is_valid_soe("2901234"))
        assert.is_false(soe_core.is_valid_soe("29012"))
    end)

    it("rechaza nil", function()
        assert.is_false(soe_core.is_valid_soe(nil))
    end)

    it("rechaza una cadena vacia", function()
        assert.is_false(soe_core.is_valid_soe(""))
    end)

    it("acepta un numero Lua (el body JSON puede decodificar el SOE como numero)", function()
        assert.is_true(soe_core.is_valid_soe(290123))
    end)
end)

describe("soe_core.find_by_names", function()
    it("devuelve nil si la tabla es nil", function()
        assert.is_nil(soe_core.find_by_names(nil, { "soe" }))
    end)

    it("devuelve nil si la tabla no es de tipo table", function()
        assert.is_nil(soe_core.find_by_names("no-es-tabla", { "soe" }))
    end)

    it("encuentra el valor por coincidencia EXACTA de nombre", function()
        local found = soe_core.find_by_names({ soe = "290123" }, { "soe" })
        assert.are.equal("290123", found)
    end)

    it("respeta el ORDEN de los nombres (el primero que aparezca en la lista gana)", function()
        local found = soe_core.find_by_names({ idFarmacia = "410123", soe = "290123" }, { "soe", "idFarmacia" })
        assert.are.equal("290123", found)
    end)

    it("hace fallback a coincidencia insensible a mayusculas/minusculas", function()
        local found = soe_core.find_by_names({ SOE = "290123" }, { "soe" })
        assert.are.equal("290123", found)
    end)

    it("ignora valores que no tienen formato de SOE valido", function()
        local found = soe_core.find_by_names({ soe = "no-es-un-soe" }, { "soe" })
        assert.is_nil(found)
    end)

    it("devuelve nil si ningun nombre reconocido esta presente", function()
        local found = soe_core.find_by_names({ otroCampo = "290123" }, { "soe", "idFarmacia" })
        assert.is_nil(found)
    end)
end)

describe("soe_core.scan_by_names", function()
    it("devuelve nil si el texto es nil", function()
        assert.is_nil(soe_core.scan_by_names(nil, { "soe" }))
    end)

    it("encuentra el SOE en sintaxis JSON (nombre entre comillas, separador ':')", function()
        local found = soe_core.scan_by_names('{"soe":"290123"}', { "soe" })
        assert.are.equal("290123", found)
    end)

    it("encuentra el SOE en sintaxis form-urlencoded (separador '=')", function()
        local found = soe_core.scan_by_names("soe=290123&otro=x", { "soe" })
        assert.are.equal("290123", found)
    end)

    it("la busqueda del nombre es insensible a mayusculas/minusculas", function()
        local found = soe_core.scan_by_names('{"SOE":"290123"}', { "soe" })
        assert.are.equal("290123", found)
    end)

    it("NO confunde un valor con formato SOE bajo un nombre NO reconocido (evita falso positivo)", function()
        -- '290531' casa el patron andaluz (podria ser una fecha de caducidad AAMMDD),
        -- pero va bajo 'expDate', que no es un nombre de SOE reconocido.
        local found = soe_core.scan_by_names('{"expDate":"290531"}', { "soe", "idFarmacia" })
        assert.is_nil(found)
    end)

    it("coge el SOE reconocido aunque tambien haya un valor-fecha bajo un nombre no reconocido", function()
        local found = soe_core.scan_by_names('{"expDate":"290531","soe":"290123"}', { "soe" })
        assert.are.equal("290123", found)
    end)

    it("respeta el ORDEN de los nombres", function()
        local found = soe_core.scan_by_names('{"idFarmacia":"410123","soe":"290123"}', { "soe", "idFarmacia" })
        assert.are.equal("290123", found)
    end)
end)

describe("soe_core.extract_from_uri", function()
    it("encuentra el SOE cuando aparece solo en la URI", function()
        assert.are.equal("290123", soe_core.extract_from_uri("/stockfarma/290123/algo"))
    end)

    it("devuelve nil si no hay ningun SOE en la URI", function()
        assert.is_nil(soe_core.extract_from_uri("/stockfarma/algo"))
    end)

    it("NO extrae un SOE incrustado en un numero mayor (evita falso positivo)", function()
        -- 2024290123 contiene 290123, pero incrustado -- no debe extraerse.
        assert.is_nil(soe_core.extract_from_uri("/stockfarma/2024290123/algo"))
    end)

    it("devuelve nil si la URI es nil", function()
        assert.is_nil(soe_core.extract_from_uri(nil))
    end)
end)

describe("soe_core.resolve_body_text", function()
    it("devuelve nil si no hay body", function()
        assert.is_nil(soe_core.resolve_body_text("application/json", nil, { "soe" }))
    end)

    it("decodifica JSON y encuentra el SOE por nombre reconocido (nivel 1)", function()
        local found = soe_core.resolve_body_text("application/json", '{"soe":"290123"}', { "soe" })
        assert.are.equal("290123", found)
    end)

    it("con Content-Type form-urlencoded, encuentra el SOE via escaneo del texto", function()
        local found = soe_core.resolve_body_text("application/x-www-form-urlencoded", "soe=290123&x=1", { "soe" })
        assert.are.equal("290123", found)
    end)

    it("JSON anidado (find_by_names de nivel 1 no lo ve): cae al escaneo de texto crudo", function()
        local found = soe_core.resolve_body_text("application/json", '{"datos":{"soe":"290123"}}', { "soe" })
        assert.are.equal("290123", found)
    end)

    it("JSON invalido no rompe: cae al escaneo de texto crudo igualmente", function()
        local found = soe_core.resolve_body_text("application/json", 'no es json pero soe=290123', { "soe" })
        assert.are.equal("290123", found)
    end)

    it("devuelve nil si no hay SOE en ningun lado del body", function()
        local found = soe_core.resolve_body_text("application/json", '{"otro":"x"}', { "soe" })
        assert.is_nil(found)
    end)
end)

describe("soe_core.resolve (orden de prioridad: path > query > headers > body)", function()
    local function materials(overrides)
        local base = { uri = "/algo", query_args = {}, headers = {}, content_type = "", raw_body = nil }
        for k, v in pairs(overrides or {}) do
            base[k] = v
        end
        return base
    end

    it("usa el SOE de la URI aunque los demas tambien tengan uno distinto", function()
        local found = soe_core.resolve(materials({
            uri = "/algo/290123/x",
            query_args = { soe = "410123" },
            headers = { soe = "410123" },
            content_type = "application/json",
            raw_body = '{"soe":"410123"}',
        }), { "soe" })
        assert.are.equal("290123", found)
    end)

    it("sin SOE en la URI, usa el de la query aunque headers/body tengan uno distinto", function()
        local found = soe_core.resolve(materials({
            query_args = { soe = "290123" },
            headers = { soe = "410123" },
            content_type = "application/json",
            raw_body = '{"soe":"410123"}',
        }), { "soe" })
        assert.are.equal("290123", found)
    end)

    it("sin URI ni query, usa el de las cabeceras aunque el body tenga uno distinto", function()
        local found = soe_core.resolve(materials({
            headers = { soe = "290123" },
            content_type = "application/json",
            raw_body = '{"soe":"410123"}',
        }), { "soe" })
        assert.are.equal("290123", found)
    end)

    it("como ultimo recurso, usa el del body", function()
        local found = soe_core.resolve(materials({
            content_type = "application/json",
            raw_body = '{"soe":"290123"}',
        }), { "soe" })
        assert.are.equal("290123", found)
    end)

    it("devuelve nil si el SOE no esta en ningun sitio", function()
        assert.is_nil(soe_core.resolve(materials(), { "soe" }))
    end)
end)

-- === Cobertura anadida tras la auditoria de huecos (clase A) ===
describe("soe_core.resolve_body_text (SOE numerico en JSON)", function()
    it("acepta el SOE decodificado como NUMERO en el body JSON (sin comillas)", function()
        -- '{"soe":290123}' decodifica 'soe' como number; find_by_names debe forzar tostring.
        local found = soe_core.resolve_body_text("application/json", '{"soe":290123}', { "soe" })
        assert.are.equal("290123", found)
    end)
end)
