local Chords = {}
local pitches = { C=0, D=2, E=4, F=5, G=7, A=9, B=11 }
local sharps = {"C","C#","D","D#","E","F","F#","G","G#","A","A#","B"}
local flats = {"C","Db","D","Eb","E","F","Gb","G","Ab","A","Bb","B"}
local accidentals = {"#", "b", "♯", "♭"}
local qualities = {"maj","min","dim","aug","sus","add","omit","alt","dom","no","m"}

local function width(text)
    local _, n = text:gsub("[^\128-\191]", "")
    return n
end

local function note(text, shift)
    local root, rest = text:match("^([A-G])(.*)$")
    if not root then return end
    local pitch = pitches[root]
    for _, accidental in ipairs(accidentals) do
        if rest:sub(1, #accidental) == accidental then
            local flat = accidental == "b" or accidental == "♭"
            pitch = pitch + (flat and -1 or 1)
            rest = rest:sub(#accidental + 1)
            break
        end
    end
    local names = shift < 0 and flats or sharps
    return names[(pitch + shift) % 12 + 1], rest
end

local function chord(text, shift)
    local root, suffix = note(text, shift)
    if not root then return end
    local extension, bass = suffix:match("^(.-)/([A-G].*)$")
    local tail = ""
    if bass then
        local name, rest = note(bass, shift)
        if rest ~= "" then return end
        suffix, tail = extension, "/" .. name
    end
    -- Validate qualities separately so letter names inside lyrics are never rewritten.
    local check = suffix:lower()
    check = check:gsub("^o", "")
    for _, quality in ipairs(qualities) do check = check:gsub(quality, "") end
    check = check:gsub("♭","b"):gsub("♯","#"):gsub("°",""):gsub("ø",""):gsub("Δ","")
    check = check:gsub("[b#](%d+)", "%1")
    if not check:match("^[%d+%-%(%)%,/]*$") then return end
    return shift == 0 and text or root .. suffix .. tail
end

local function token(text, shift)
    if text == "N.C." or text == "NC" or text:match("^%(?x%d+%)?$") or text:match("^%d+x$")
            or text:match("^[|:/%%%-]+$") then return text end
    local core = text:match("^%((.+)%)$") or text:match("^%[(.+)%]$")
    local changed = chord(core or text, shift)
    if changed and core then return text:sub(1,1) .. changed .. text:sub(-1) end
    return changed
end

-- Keep chord starts in the same monospace cells as the source, taking up
-- adjacent padding when a name grows. Bar separators may touch chord names.
function Chords.line(text, shift)
    local out, sourceCol, destCol, pos = {}, 0, 0, 1
    while pos <= #text do
        local space, stop = text:match("^(%s+)()", pos)
        if space then
            sourceCol, pos = sourceCol + #space, stop
        else
            local part, finish = text:match("^(|+)()", pos)
            if not part then part, finish = text:match("^([^%s|]+)()", pos) end
            local changed = token(part, shift)
            if not changed then return end
            local gap = math.max(0, sourceCol - destCol)
            if pos > 1 and text:sub(pos-1,pos-1) == " " then gap = math.max(1, gap) end
            out[#out+1] = string.rep(" ", gap) .. changed
            destCol = destCol + gap + width(changed)
            sourceCol, pos = sourceCol + width(part), finish
        end
    end
    return table.concat(out)
end

function Chords.inline(text, shift)
    local function tagged(symbol) return chord(symbol, shift) or symbol end
    local function bracketed(symbol) return "[" .. tagged(symbol) .. "]" end
    return (text:gsub("%[ch%](.-)%[/ch%]", tagged):gsub("%[([^%[%]]+)%]", bracketed))
end

-- Read symbols before wrapping. Inline [G] and [ch]G[/ch] tags may share a
-- line with lyrics, while an untagged line must pass the normal chord parser.
function Chords.names(body,shift)
    local names,seen={},{}
    local function collect(symbol)
        local changed=chord(symbol,shift or 0)
        if not changed then return end
        local key=changed:gsub("♭","b"):gsub("♯","#")
        if not seen[key] then
            seen[key]=true
            names[#names+1]=key
        end
    end
    for source in body:gsub("%[/?tab%]",""):gmatch("[^\r\n]+") do
        local plain=source:gsub("%[/?ch%]","")
        if Chords.line(plain,0) then
            for symbol in plain:gmatch("[^%s|]+") do
                collect(symbol:match("^%((.+)%)$") or symbol:match("^%[(.+)%]$") or symbol)
            end
        else
            local marked=source:gsub("%[ch%](.-)%[/ch%]","[%1]")
            for symbol in marked:gmatch("%[([^%[%]]+)%]") do collect(symbol) end
        end
    end
    return names
end

return Chords
