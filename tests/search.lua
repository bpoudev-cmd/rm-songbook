-- Run from the repository root with lua tests/search.lua
package.path = "./songbook.koplugin/?.lua;" .. package.path
local Source = require("sb_source")
local raw = "/tab/björk/東京-chords-123"
local encoded = "https://tabs.ultimate-guitar.com/tab/bj%C3%B6rk/%E6%9D%B1%E4%BA%AC-chords-123"
local rows = Source.results({results={
    {song_name="東京", artist_name="Björk", type="Chords", tab_url=raw},
}})
assert(#rows == 1, "Unicode tab missing from search results")
assert(rows[1].title == "東京" and rows[1].artist == "Björk")
assert(rows[1].url == encoded and Source.tabURL(encoded) == encoded)
assert(Source.tabURL("https://tabs.ultimate-guitar.com"..raw.."?x=1") == encoded)
assert(not Source.tabURL("https://example.com"..raw))
assert(not Source.tabURL("/tab/a/b;bad-chords-123"))
assert(Source.searchURL("Björk", 1):find("value=Bj%C3%B6rk&page=1", 1, true))
local data = assert(Source.data('<a href="/tab/bj&ouml;rk/東京-chords-123">東京</a>', nil, true))
local linked = Source.results(data)
assert(#linked == 1 and linked[1].url == encoded and linked[1].artist == "björk")
-- Synthetic Ultimate Guitar results. The embedded JSON may still contain
-- HTML references after the outer data-content attribute has been decoded.
local title = "Kære linedanser"
assert(Source.searchURL(title, 1):find("value=K%C3%A6re%20linedanser&page=1", 1, true))
local path = "/tab/artist/k%sre-linedanser-chords-123"
for _, ae in ipairs({"æ", "%C3%A6", "&aelig;", "&#230;", "&#xE6;", "&amp;aelig;"}) do
    local result = Source.results({results={{
        type="Chords", tab_url=path:format(ae), song_name="K&aelig;re linedanser",
    }}})
    assert(#result == 1, "Missing result with " .. ae)
    assert(result[1].title == title)
    assert(result[1].url == "https://tabs.ultimate-guitar.com" .. path:format("%C3%A6"))
end

-- Recreate the reported "linedanser" search with a numeric-only middle link.
local link = "https://tabs.ultimate-guitar.com/tab/2372725"
local slug = "/tab/artist/kaere-linedanser-chords-2372725"
local matches = Source.results({results={
    {type="Chords", song_name="En linsedanser", tab_url="/tab/artist/en-linsedanser-chords-1"},
    {type="Chords", song_name=title, tab_url=link},
    {type="Tabs", song_name="Followed by 37 seconds of happiness - the linedancer",
        tab_url="/tab/artist/the-linedancer-tab-2"},
}})
assert(#matches == 3 and matches[2].title == title and matches[2].url == link,
    "Numeric link missing from linedanser results")
assert(Source.tabURL(link) == link)
local untyped = Source.results({results={{song_name=title, tab_url=link}}})
assert(#untyped == 1 and untyped[1].kind == "Text tab")
assert(Source.tabURL("/tab/2372725?ref=search") == link)
assert(not Source.tabURL("https://example.com/tab/2372725"))
assert(not Source.tabURL("/tab/2372725extra"))
assert(not Source.tabURL("/tab/2372725/other"))
local links = assert(Source.data('<a href="/tab/2372725">K&aelig;re linedanser</a>', nil, true))
local visible = Source.results(links)
assert(#visible == 1 and visible[1].title == title and visible[1].url == link)
local duplicates = Source.results({results={
    {type="Chords", song_name=title, tab_url=link},
    {type="Chords", song_name=title, tab_url=slug},
    {type="Pro", song_name=title, tab_url="/tab/99"},
}})
assert(#duplicates == 1)
local byId = Source.results({results={
    {type="Chords", song_name=title, id=2372725},
    {type="Chords", song_name=title, id="123/other"},
}})
assert(#byId == 1 and byId[1].url == link)
assert(not Source.song({tab_view={}}, visible[1]), "Non-text score accepted")

-- Only exercise the shelf's filename logic, without KOReader or disk writes.
package.loaded.rapidjson = {}
package.loaded["libs/libkoreader-lfs"] = {}
package.loaded["ffi/utf8proc"] = {lowercase=string.lower}
local Shelf = require("sb_shelf")
local song = assert(Source.song({tab_view={wiki_tab={content="C G"}}}, matches[2]))
assert(Shelf.fileFor(song) == "ug-2372725.json")
assert(Shelf.fileFor({url=Source.tabURL(slug)}) == Shelf.fileFor(song))
assert(Shelf.fileFor({url=link.."/"}) == Shelf.fileFor(song))
print("Search checks passed")
