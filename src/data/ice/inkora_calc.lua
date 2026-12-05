-- Inkora Lua 5.3+ compatibility for the unchanged, pinned Ice calculator.
-- Use a private math table/environment; never patch the shared Lua globals.
local compat = {}
for key, value in pairs(math) do compat[key] = value end
compat.sinh = compat.sinh or function(x)
    if math.abs(x) < 0.00001 then return x * (1 + x*x/6 + x*x*x*x/120) end
    return (math.exp(x) - math.exp(-x)) / 2
end
compat.cosh = compat.cosh or function(x)
    return (math.exp(x) + math.exp(-x)) / 2
end
compat.tanh = compat.tanh or function(x)
    if math.abs(x) < 0.00001 then return x * (1 - x*x/3 + 2*x*x*x*x/15) end
    local e = math.exp(-2 * math.abs(x))
    local value = (1 - e) / (1 + e)
    return x < 0 and -value or value
end
compat.atan2 = compat.atan2 or function(y, x) return math.atan(y, x) end
compat.log10 = compat.log10 or function(x) return math.log(x, 10) end
local environment = setmetatable({ math = compat }, { __index = _G })
local path = rime_api.get_shared_data_dir() .. '/lua/calc_translator.lua'
local loader = assert(loadfile(path, 't', environment), 'InkoraCalcSourceUnavailable')
return loader()
