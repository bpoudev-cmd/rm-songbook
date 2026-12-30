-- Run with LuaFileSystem and a JSON codec (lua-cjson or rxi/json.lua).
-- Use a new directory so these tests never touch an installed library.
package.path = "./songbook.koplugin/?.lua;" .. package.path
local lfs = require("lfs")
local ok,json = pcall(require,"cjson")
if not ok then json=require("json") end
package.loaded.rapidjson=json
package.loaded["libs/libkoreader-lfs"]=lfs
package.loaded["ffi/utf8proc"]={lowercase=unicode and unicode.utf8.lower or string.lower}

-- Run the real menu callbacks with lightweight KOReader widgets.
local shown
local widget={new=function(_,obj) return obj end, extend=function(_,obj) return obj end}
for _,module in ipairs({"ui/widget/container/widgetcontainer","ui/widget/button","ui/widget/confirmbox",
        "ui/widget/infomessage","ui/widget/inputdialog","sb_reader","dispatcher","logger"}) do
    package.loaded[module]=widget
end
package.loaded["ui/widget/inputdialog"]={new=widget.new,onShowKeyboard=function() end}
package.loaded["ui/widget/menu"]={new=function(_,obj)
    function obj:switchItemTable(title,items) self.title,self.item_table=title,items end
    return obj
end}
package.loaded["ui/uimanager"]={show=function(_,obj) shown=obj end,close=function() end}
package.loaded["device"]={screen={getWidth=function() return 1404 end,getHeight=function() return 1872 end}}
package.loaded["ui/trapper"]={
    wrap=function(_,fn) fn() end, dismissableRunInSubprocess=function(_,fn) return true,fn() end,
}
local Shelf=require("sb_shelf")
local Source=require("sb_source")
local App=require("main")
local tmp=os.tmpname()
assert(os.remove(tmp))
assert(lfs.mkdir(tmp))
Shelf.dir=tmp
local function write(file,content)
    local f=assert(io.open(tmp.."/"..file,"wb"))
    assert(f:write(content))
    assert(f:close())
end
local function record(id,version,artist)
    return {title="Test Song",artist=artist,kind="Chords",version=version,
        url="https://tabs.ultimate-guitar.com/tab/"..id,body="C G",credit="Writer"}
end
local a,b,c="ug-101.json","ug-102.json","ug-103.json"
local first=record(101,1,"Artist")
first.title="Test  Song"
write(a,json.encode(first))
write(b,json.encode(record(102,2,"ARTIST")))
assert(lfs.touch(tmp.."/"..a,100,100))
assert(lfs.touch(tmp.."/"..b,200,200))
write("ug-104.json",json.encode(record(104,1,"Other artist")))
write("ug-105.json",json.encode(record(105,1,nil)))
write("ug-106.json",json.encode(record(106,2,"")))
write("Test Song.txt","C D")
write(".songbooks.json",json.encode({version=1,offsets={[a]=-2,[b]=3},books={Set={[a]=1,[b]=2}}}))

local function groups()
    return Shelf.groups(Shelf.entries(),Shelf.catalog())
end
local function current()
    local _,map=groups()
    return map["artist\ntest song"].current.file
end
assert(#groups()==5 and current()==b)
local function find(menu,text)
    for _,item in ipairs(menu.item_table) do
        if item.text:find(text,1,true) then return item end
    end
    error("Missing "..text.." in "..menu.title)
end
local function tap(menu,text)
    menu:onMenuSelect(find(menu,text))
end
local function groupRow(menu,count)
    for _,item in ipairs(menu.item_table) do
        if item.mandatory==count.." versions" then return item end
    end
    error("Missing group in "..menu.title)
end
App:library("songs")
local menu=shown
assert(#menu.item_table==7) -- search, manage, five titles
menu:onMenuSelect(groupRow(menu,2))
assert(shown.song.version==2 and shown.transpose==3)
menu:onMenuHold(groupRow(menu,2))
tap(menu,"v1 · #101")
tap(menu,"Open this version")
assert(shown.transpose==-2 and current()==a)
tap(menu,"Make preferred")
assert(find(menu,"#101").mandatory=="Preferred")

-- A new version opened from search is auto-saved, but never overrides a pin.
Source.processId=function() return 1 end
Source.fetchInWorker=function()
    return '<div data-content=\''..json.encode({store={page={data={
        tab_view={wiki_tab={content="D G"}},tab={version=3},
    }}}})..'\'></div>'
end
App:openResult(record(103,nil,"Artist"))
assert(shown.song.version==3 and Shelf.load(c).version==3)
assert(current()==a)
App:library("songs")
menu=shown
menu:onMenuSelect(groupRow(menu,3))
assert(shown.song.version==1 and shown.transpose==-2)
menu:onMenuHold(groupRow(menu,3))
tap(menu,"#102")
tap(menu,"Open this version")
assert(current()==a and shown.transpose==3)
menu:onClose()
tap(menu,"#101")
tap(menu,"Use last opened instead")
assert(current()==b)

-- The non-gesture route and filter expose the same choices, even with
-- different whitespace in the currently selected title.
tap(menu,"Done")
tap(menu,"Manage songs")
menu:onMenuSelect(groupRow(menu,3))
assert(find(menu,"#102").mandatory=="Opens by default")
tap(menu,"Done")
tap(menu,"Done managing")
tap(menu,"Search by title")
shown.getInputText=function() return "  TEST   song  " end
shown.buttons[1][2].callback()
assert(groupRow(menu,3))
tap(menu,"Clear search")
menu:onMenuHold(groupRow(menu,3))

-- Membership and ordering remain version-specific, including the grouped picker.
App:library("books")
local books=shown
tap(books,"Set")
tap(books,"1. ")
assert(shown.song.version==1 and current()==a)
tap(books,"Add from Saved songs")
books:onMenuSelect(groupRow(books,3))
assert(find(books,"#101").text:find("✓") and find(books,"#102").text:find("✓"))
tap(books,"#103")
tap(shown,"Add at end")
assert(Shelf.catalog().books.Set[c]==3)
tap(books,"#103")
assert(not Shelf.catalog().books.Set[c])

-- Confirming deletion removes just the selected file, even when preferred.
tap(menu,"#102")
tap(menu,"Make preferred")
tap(menu,"#102")
tap(menu,"Delete this version")
assert(Shelf.load(b) and shown.ok_text=="Delete version")
shown.ok_callback()
local state=Shelf.catalog()
assert(not Shelf.load(b) and current()==a and next(state.preferred)==nil)
assert(not state.opened[b] and not state.offsets[b] and not state.books.Set[b])
assert(state.offsets[a]==-2 and state.books.Set[a]==1 and Shelf.load(c))
tap(menu,"#103")
tap(menu,"Delete this version")
shown.ok_callback()
assert(menu.title=="Saved songs" and current()==a)
assert(Shelf.load(a) and Shelf.load("Test Song.txt"))

-- A pending deletion from a previous session is finished before grouping.
assert(Shelf.save(record(103,3,"Artist"))==c)
local _,byKey=groups()
local group=byKey["artist\ntest song"]
assert(Shelf.setPreferred(group.versions[2],true))
assert(Shelf.recordOpen(Shelf.catalog(),c))
local pending=Shelf.catalog()
pending.pending_delete=c
write(".songbooks.json",json.encode(pending))
assert(current()==a and not Shelf.load(c))
assert(not Shelf.catalog().opened[c] and next(Shelf.catalog().preferred)==nil)
assert(not Shelf.setPreferred(group.versions[2],true))

for filename in lfs.dir(tmp) do
    if filename~="." and filename~=".." then assert(os.remove(tmp.."/"..filename)) end
end
assert(lfs.rmdir(tmp))
print("Saved version checks passed")
