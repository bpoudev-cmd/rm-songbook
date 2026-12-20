local named = require("sb_named_entities")
local Html = {}

-- HTML interprets these numeric references as Windows-1252 characters.
local c1 = {
    [128]=0x20AC, [130]=0x201A, [131]=0x0192, [132]=0x201E, [133]=0x2026,
    [134]=0x2020, [135]=0x2021, [136]=0x02C6, [137]=0x2030, [138]=0x0160,
    [139]=0x2039, [140]=0x0152, [142]=0x017D, [145]=0x2018, [146]=0x2019,
    [147]=0x201C, [148]=0x201D, [149]=0x2022, [150]=0x2013, [151]=0x2014,
    [152]=0x02DC, [153]=0x2122, [154]=0x0161, [155]=0x203A, [156]=0x0153,
    [158]=0x017E, [159]=0x0178,
}

local function utf8(n)
    if not n or n < 1 or n > 0x10FFFF or (n >= 0xD800 and n <= 0xDFFF) then return "�" end
    n = c1[n] or n
    local function tail(value) return 128 + math.floor(value) % 64 end
    if n < 128 then return string.char(n) end
    if n < 2048 then return string.char(192 + math.floor(n/64), tail(n)) end
    if n < 65536 then return string.char(224 + math.floor(n/4096), tail(n/64), tail(n)) end
    return string.char(240 + math.floor(n/262144), tail(n/4096), tail(n/64), tail(n))
end

local function resolve(ref)
    if named[ref] then return named[ref] end
    if ref:match("^#%d+$") then return utf8(tonumber(ref:sub(2), 10)) end
    if ref:match("^#[xX]%x+$") then return utf8(tonumber(ref:sub(3), 16)) end
    -- nil leaves an unknown reference untouched in gsub.
end

-- Decode exactly one layer when reading a serialized HTML attribute.
function Html.decode(s)
    if not s:find("&", 1, true) then return s end
    return (s:gsub("&([#%w]+);", resolve))
end

-- A plain-text score can also contain copied references to non-ASCII characters.
-- Preserve literal ASCII examples such as &lt; in a user-supplied text file.
local function nonAscii(ref)
    local value = resolve(ref)
    if value and value:find("[\128-\255]") then return value end
end

function Html.repairCharacters(s)
    if s:find("&", 1, true) then
        s = s:gsub("&amp;([#%w]+);", nonAscii):gsub("&([#%w]+);", nonAscii)
    end
    return (s:gsub(" ", " ")) -- Treat a nonbreaking space as one chord-alignment cell.
end

function Html.text(s)
    return Html.repairCharacters(Html.decode(s))
end

return Html
