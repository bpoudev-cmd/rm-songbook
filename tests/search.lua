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
print("Search checks passed")
