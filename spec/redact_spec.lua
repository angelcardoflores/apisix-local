-- Spec (test-first) del enmascarado PURO de file-logger-pw: cabeceras sensibles, campos
-- sensibles en JSON (anidado/arrays) y en form-urlencoded. Es logica pura (ngx.re +
-- tablas), asi que se testea en aislamiento con `resty`.
local t = require("spec.support.tap")
local redact = require("apisix.plugins.lib.redact")

local R = redact.REDACTED

t.describe("redact.headers: cabeceras sensibles -> [REDACTED]", function()
    t.it("oculta authorization y cookie, deja el resto", function()
        local h = { authorization = "Bearer secreto", cookie = "s=abc", accept = "application/json" }
        redact.headers(h)
        t.eq(h.authorization, R)
        t.eq(h.cookie, R)
        t.eq(h.accept, "application/json")
    end)
    t.it("oculta proxy-authorization y set-cookie", function()
        local h = { ["proxy-authorization"] = "x", ["set-cookie"] = "y" }
        redact.headers(h)
        t.eq(h["proxy-authorization"], R)
        t.eq(h["set-cookie"], R)
    end)
    t.it("no revienta si no es tabla", function()
        redact.headers(nil)
        redact.headers("no soy tabla")
    end)
end)

t.describe("redact.json: campos sensibles (recursivo) -> [REDACTED]", function()
    t.it("oculta client_secret/password/access_token/refresh_token de nivel 1", function()
        local o = { client_secret = "a", password = "b", access_token = "c", refresh_token = "d", user = "bob" }
        redact.json(o)
        t.eq(o.client_secret, R); t.eq(o.password, R); t.eq(o.access_token, R); t.eq(o.refresh_token, R)
        t.eq(o.user, "bob")
    end)
    t.it("oculta en objetos ANIDADOS", function()
        local o = { a = { b = { password = "x" } } }
        redact.json(o)
        t.eq(o.a.b.password, R)
    end)
    t.it("oculta dentro de ARRAYS de objetos", function()
        local o = { items = { { access_token = "t1" }, { access_token = "t2" } } }
        redact.json(o)
        t.eq(o.items[1].access_token, R)
        t.eq(o.items[2].access_token, R)
    end)
    t.it("es insensible a mayusculas en la clave", function()
        local o = { PASSWORD = "x", Client_Secret = "y" }
        redact.json(o)
        t.eq(o.PASSWORD, R); t.eq(o.Client_Secret, R)
    end)
end)

t.describe("redact.form_string: form-urlencoded", function()
    t.it("oculta el valor de un campo sensible, deja el resto", function()
        t.eq(redact.form_string("password=secreto&otro=visible"), "password=" .. R .. "&otro=visible")
    end)
    t.it("oculta varios campos sensibles a la vez", function()
        local out = redact.form_string("password=a&client_secret=b")
        t.eq(out, "password=" .. R .. "&client_secret=" .. R)
    end)
    t.it("oculta un campo sensible que va al FINAL (sin & detras)", function()
        t.eq(redact.form_string("otro=1&refresh_token=zzz"), "otro=1&refresh_token=" .. R)
    end)
    t.it("es insensible a mayusculas", function()
        t.eq(redact.form_string("Password=zzz"), "Password=" .. R)
    end)
    t.it("deja intacto un body sin campos sensibles", function()
        t.eq(redact.form_string("grant_type=password_grant&x=1"), "grant_type=password_grant&x=1")
    end)
end)

t.describe("redact.body: despacha segun tipo", function()
    t.it("body tabla -> se trata como JSON", function()
        local entry = { body = { password = "x", ok = "1" } }
        redact.body(entry, "body")
        t.eq(entry.body.password, R); t.eq(entry.body.ok, "1")
    end)
    t.it("body string -> se trata como form", function()
        local entry = { body = "password=x&ok=1" }
        redact.body(entry, "body")
        t.eq(entry.body, "password=" .. R .. "&ok=1")
    end)
end)

t.summary()
