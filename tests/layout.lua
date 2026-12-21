-- Run from the repository root with lua tests/layout.lua
package.path = "./songbook.koplugin/?.lua;" .. package.path
local Layout = require("sb_layout")
local spacing = {normal=12, pair=8, blank=6}

local function check(body, width, height, shift)
    local pages = Layout.pages(body, width, height, spacing, shift)
    for _,page in ipairs(pages) do
        for _,col in ipairs(page) do
            local used = 0
            for i,row in ipairs(col) do
                local nextKind = col[i+1] and col[i+1].kind
                local tight = (row.kind=="chord" and nextKind=="lyric")
                    or (row.kind=="lyric" and nextKind=="chord")
                local expected = tight and spacing.pair or (row.kind=="gap" and spacing.blank or spacing.normal)
                assert(row.advance == expected, row.kind.." to "..tostring(nextKind))
                used = used + row.advance
            end
            assert(used <= height and used == (col.height or 0))
        end
    end
    return pages
end

-- Two pairs fit exactly per column only when both transitions are tight.
local verse = "G\nFirst line\nEm\nSecond line\nC\nThird line\nD\nFourth line"
local pages = check(verse, 30, 36)
assert(#pages == 1 and #pages[1][1] == 4 and #pages[1][2] == 4)
assert(#check(verse, 30, 35) == 2)
check("First line\nSecond line\nG\nC\nAnother line\n\n[Intro]\nG\ne|--0-\nB|--1-", 30, 100)
for _,width in ipairs({10, 25, 50}) do
    for _,height in ipairs({36, 64, 120, 500}) do
        check(require("sb_sample").body, width, height, 2)
    end
end
local tall = Layout.pages("Gmaj7\nÅret går", 30, 50, {normal=12, pair=8, tallPair=10, blank=6})
assert(tall[1][1][1].advance == 10 and tall[1][1].height == 22)
print("Layout checks passed")
