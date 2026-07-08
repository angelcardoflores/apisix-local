-- Mini-framework de test (estilo describe/it) para correr con `resty`, sin dependencias
-- externas (la imagen de APISIX no trae busted/luarocks). Cuenta ok/fallos y sale con
-- codigo != 0 si algo falla, para poder usarlo en CI.
local M = { passed = 0, failed = 0 }

function M.describe(name, fn)
    print("• " .. name)
    fn()
end

function M.it(name, fn)
    local ok, err = pcall(fn)
    if ok then
        M.passed = M.passed + 1
        print("    [ok]   " .. name)
    else
        M.failed = M.failed + 1
        print("    [FAIL] " .. name .. "  ->  " .. tostring(err))
    end
end

local function fmt(v)
    if v == nil then return "nil" end
    return "<" .. tostring(v) .. ">"
end

function M.eq(actual, expected, msg)
    if actual ~= expected then
        error((msg or "eq") .. ": esperado " .. fmt(expected) .. " pero fue " .. fmt(actual), 2)
    end
end

function M.is_nil(actual, msg)
    if actual ~= nil then
        error((msg or "is_nil") .. ": esperado nil pero fue " .. fmt(actual), 2)
    end
end

function M.truthy(actual, msg)
    if not actual then
        error((msg or "truthy") .. ": esperado un valor verdadero pero fue " .. fmt(actual), 2)
    end
end

function M.falsy(actual, msg)
    if actual then
        error((msg or "falsy") .. ": esperado falso/nil pero fue " .. fmt(actual), 2)
    end
end

function M.summary()
    print(string.format("\n=== %d ok, %d fallos ===", M.passed, M.failed))
    if M.failed > 0 then
        os.exit(1)
    end
end

return M
