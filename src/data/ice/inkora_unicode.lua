-- Inkora Unicode translator: scalar values only, including every preview.
-- NUL cannot survive librime's public NUL-terminated text ABI.
local function scalar(code)
    return code > 0 and code <= 0x10ffff and not (code >= 0xd800 and code <= 0xdfff)
end

return function(input, seg, env)
    if not seg:has_tag('unicode') or input == '' then return end
    if not env.inkora_unicode_prefix then
        local pattern = env.engine.schema.config:get_string('recognizer/patterns/unicode') or '^U'
        env.inkora_unicode_prefix = pattern:sub(2, 2)
    end
    local digits = input:match(env.inkora_unicode_prefix .. '(%x+)')
    if not digits or #digits < 2 then return end
    local code = tonumber(digits, 16)
    if not code then return end
    if code > 0x10ffff then
        yield(Candidate('unicode', seg.start, seg._end, '数值超限！', ''))
        return
    end
    if not scalar(code) then
        yield(Candidate('unicode', seg.start, seg._end, '无效码点', ''))
        return
    end
    yield(Candidate('unicode', seg.start, seg._end, utf8.char(code), string.format('U%x', code)))
    if code < 0x10000 then
        for offset = 0, 15 do
            local preview = code * 16 + offset
            if scalar(preview) then
                yield(Candidate('unicode', seg.start, seg._end, utf8.char(preview), string.format('U%x~%x', code, offset)))
            end
        end
    end
end
