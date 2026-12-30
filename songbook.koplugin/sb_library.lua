local UIManager = require("ui/uimanager")
local ConfirmBox = require("ui/widget/confirmbox")
local Shelf = require("sb_shelf")

local Browser = {}
Browser.__index = Browser

local function row(text, callback, detail)
    return {text=text, callback=callback, mandatory=detail}
end

local function action(text, callback, detail)
    return {text="›  " .. text, bold=true, callback=callback, mandatory=detail}
end
Browser.action = action

local function versionLabel(entry)
    local label=entry.kind or "Arrangement"
    if entry.version then label=label.." v"..entry.version end
    return label.." · #"..entry.file:match("^ug%-(%d+)")
end

local function bookDetail(entry)
    if entry.multiple then return entry.artist.." · "..versionLabel(entry) end
    return entry.artist
end

local function bookNames(state)
    local names = {}
    for name in pairs(state.books) do names[#names+1] = name end
    table.sort(names, function(a,b) return Shelf.fold(a) < Shelf.fold(b) end)
    return names
end

function Browser.choosePosition(list, info, book, entry, onAdded, prepare)
    local plan,err=Shelf.insertionPlan(book,entry)
    if not plan then info(err); return end
    if plan.members[entry.file] then onAdded(); return end
    local menu
    local function insert(place)
        if prepare then
            local ok,why=prepare()
            if not ok then info(why); return end
        end
        local ok,why=Shelf.insertSong(book,entry,place)
        if not ok then info(why); return end
        UIManager:close(menu)
        onAdded()
    end
    local items={}
    if plan.alphabetical then
        items[#items+1]=action("Add alphabetically",function() insert("alphabetical") end,
            "Position "..plan.alphabetical)
    end
    items[#items+1]=action("Add at end",function() insert("end") end,"Position "..(#plan.ordered+1))
    for i,member in ipairs(plan.ordered) do
        items[#items+1]=row(i..". Before "..member.title,function() insert(member.file) end,bookDetail(member))
    end
    items[#items+1]=action("Cancel",function() UIManager:close(menu) end)
    menu=list("Choose position · "..book,items,true)
end

function Browser.chooseBook(list, input, info, entry, prepare)
    local state,err=Shelf.catalog()
    if not state then info(err); return end
    local menu
    local function choose(name)
        Browser.choosePosition(list,info,name,entry,function() UIManager:close(menu) end,prepare)
    end
    local title="Add “"..entry.title.."” to a songbook"
    local items={}
    items[1]=action("New songbook…",function()
        input("New songbook","Songbook name","Create","",function(name)
            local ok,why=Shelf.nameBook(nil,name)
            if not ok then info(why); return end
            table.insert(items,2,row(name,function() choose(name) end))
            menu:switchItemTable(title,items,2)
            choose(name)
        end)
    end)
    for _,name in ipairs(bookNames(state)) do
        if state.books[name][entry.file] then
            items[#items+1]={text=name,mandatory="Already added",dim=true}
        else
            items[#items+1]=row(name,function() choose(name) end)
        end
    end
    items[#items+1]=action("Cancel",function() UIManager:close(menu) end)
    menu=list(title,items,true)
end

function Browser.open(root, list, input, info, readSong, addOnline)
    local self = setmetatable({
        pages={root}, list=list, input=input, info=info, readSong=readSong, addOnline=addOnline,
    }, Browser)
    self:render()
end

function Browser:push(page)
    self.pages[#self.pages+1] = page
    self:render()
end

function Browser:back()
    if #self.pages == 1 then
        UIManager:close(self.menu)
    else
        table.remove(self.pages)
        self:render()
    end
    return true
end

function Browser:render()
    local state, err = Shelf.catalog()
    if not state then self.info(err); return end
    self.entries = self.entries or Shelf.entries()
    if not self.entries then self.info("Could not open the song folder."); return end
    local page = self.pages[#self.pages]
    if page.kind=="versions" then
        local _,byKey=Shelf.groups(self.entries,state)
        page.group=byKey[page.key]
        -- Deleting the penultimate version turns the group back into a single row.
        if not page.group or #page.group.versions<2 then return self:back() end
    end
    local title, items = self[page.kind](self, page, state)
    if self.menu then
        self.menu:switchItemTable(title, items, math.min(page.position or 1, #items))
    else
        self.menu = self.list(title, items)
        self.menu.onClose = function() return self:back() end
    end
end

function Browser:changed(ok, err)
    if not ok then self.info(err); return false end
    return true
end

function Browser:confirm(message, action, callback)
    UIManager:show(ConfirmBox:new{text=message, ok_text=action, ok_callback=callback})
end

function Browser:books(page, state)
    local items = {action("New songbook…", function()
        self.input("New songbook", "Songbook name", "Create", "", function(name)
            if self:changed(Shelf.nameBook(nil, name)) then
                self:push{kind="songs", book=name}
            end
        end)
    end)}
    for _, name in ipairs(bookNames(state)) do
        items[#items+1] = row(name, function() self:push{kind="songs", book=name} end)
    end
    return "Songbooks", items
end

function Browser:searchRows(page)
    local items = {action("Search by title or artist…", function()
        self.input("Search " .. (page.kind=="pickSongs" and "saved songs" or page.book or "saved songs"), "Title or artist", "Search",
            page.query or "", function(query)
                page.query = query
                page.position = 1
                self:render()
            end)
    end)}
    if page.query and page.query ~= "" then
        items[#items+1] = action("Clear search", function()
            page.query = nil
            page.position = 1
            self:render()
        end, page.query)
    end
    return items
end

local function matches(entry, query)
    return query == "" or Shelf.searchKey(entry.title):find(query, 1, true)
        or Shelf.searchKey(entry.artist):find(query, 1, true)
end

function Browser:openEntry(entry)
    local song=Shelf.load(entry.file)
    if song then self.readSong(song,"offline",entry.file)
    else self.info("Could not read the saved arrangement.") end
end

local function groupLabel(group)
    local entry=group.current
    if #group.versions==1 then return entry.title,entry.artist end
    return entry.title.." · "..entry.artist, #group.versions.." versions"
end

function Browser:songs(page, state)
    local items = self:searchRows(page)
    local members = page.book and state.books[page.book]
    if page.book then
        items[#items+1] = action("Add from Saved songs…", function()
            -- An online song is saved even if its position picker was cancelled.
            self.entries = nil
            self:push{kind="pickSongs", book=page.book}
        end)
        items[#items+1] = action("Add from Ultimate Guitar…", function()
            self.addOnline(page.book, function(file)
                self.entries = nil
                page.query = nil
                page.manage = false
                page.focusFile = file
                self:render()
            end)
        end)
        items[#items+1] = action("Songbook options…", function()
            self:push{kind="options", book=page.book}
        end)
    end
    items[#items+1] = action(page.manage and "Done managing songs" or "Manage songs…", function()
        page.manage = not page.manage
        page.position = 1
        self:render()
    end)
    local controls = #items
    local query = Shelf.searchKey(page.query)
    local rows = members and Shelf.orderedEntries(members,self.entries) or Shelf.groups(self.entries,state)
    for index, item in ipairs(rows) do
        local entry = members and item or item.current
        if matches(entry, query) then
            local position = #items+1
            if page.focusFile == entry.file then page.position = position end
            local title,detail
            if members then
                title,detail=index..". "..entry.title,bookDetail(entry)
            else
                title,detail=groupLabel(item)
            end
            local function manage()
                page.position=position
                if not members and #item.versions>1 then
                    self:push{kind="versions",key=item.key}
                else
                    self:push{kind="songOptions",entry=entry,book=page.book,preferred=item.preferred~=nil}
                end
            end
            items[position] = row(title, function()
                if page.manage then manage() else self:openEntry(entry) end
            end, detail)
            items[position].hold_callback=manage
        end
    end
    if #items == controls then
        items[#items+1] = {text=query~="" and "No matching songs" or "No saved songs here yet", dim=true}
    end
    page.focusFile = nil
    local title = page.book or "Saved songs"
    return page.manage and ("Manage songs · " .. title) or title, items
end

function Browser:toggleMember(book, entry, selected, page, position)
    local function refresh()
        page.position=position
        self:render()
    end
    if selected then
        if self:changed(Shelf.setMember(book,entry.file,false)) then refresh() end
    else
        Browser.choosePosition(self.list,self.info,book,entry,refresh)
    end
end

function Browser:pickSongs(page, state)
    local items = self:searchRows(page)
    items[#items+1] = action("Done", function() self:back() end)
    local controls = #items
    local query = Shelf.searchKey(page.query)
    local members = state.books[page.book] or {}
    for _,group in ipairs(Shelf.groups(self.entries,state)) do
        local entry=group.current
        if matches(entry,query) then
            local position=#items+1
            local title,detail=groupLabel(group)
            local selected=false
            for _,version in ipairs(group.versions) do
                if members[version.file] then selected=true; break end
            end
            items[position]=row((selected and "✓ " or "")..title,function()
                if #group.versions>1 then
                    page.position=position
                    self:push{kind="versions",key=group.key,book=page.book}
                else
                    self:toggleMember(page.book,entry,selected,page,position)
                end
            end,detail)
        end
    end
    if #items == controls then items[#items+1] = {text="No matching saved songs", dim=true} end
    return "Choose songs · " .. page.book, items
end

function Browser:versions(page,state)
    local group=page.group
    local members=page.book and state.books[page.book]
    local items={action("Done",function() self:back() end)}
    for _,entry in ipairs(group.versions) do
        local position=#items+1
        local label=versionLabel(entry)
        if entry.credit and entry.credit~="" then label=label.." · "..entry.credit end
        local detail
        if entry==group.preferred then detail="Preferred"
        elseif entry==group.current then detail="Opens by default" end
        local selected=members and members[entry.file]
        items[position]=row((selected and "✓ " or "")..label,function()
            page.position=position
            if members then
                self:toggleMember(page.book,entry,selected,page,position)
            else
                self:push{kind="songOptions",entry=entry,version=true,preferred=entry==group.preferred}
            end
        end,detail)
    end
    local title=page.book and "Choose versions · "..page.book or "Versions"
    return title.." · "..group.current.title,items
end

function Browser:songOptions(page)
    local entry = page.entry
    local items = {}
    if page.version then
        items[#items+1]=action("Open this version",function() self:openEntry(entry) end)
    end
    if page.version or page.preferred then
        items[#items+1]=action(page.preferred and "Use last opened instead" or "Make preferred",function()
            if self:changed(Shelf.setPreferred(entry,not page.preferred)) then self:back() end
        end)
    end
    items[#items+1]=action("Choose songbooks…", function()
        self:push{kind="memberships", entry=entry}
    end)
    if page.book then
        items[#items+1] = action("Remove from this songbook", function()
            if self:changed(Shelf.setMember(page.book, entry.file, false)) then self:back() end
        end)
    end
    items[#items+1] = action(page.version and "Delete this version…" or "Delete from Saved songs…", function()
        self:confirm('Delete “' .. entry.title .. '” (' .. entry.file .. ') from this tablet? This removes the saved file, its key setting and all songbook memberships.',
            page.version and "Delete version" or "Delete song", function()
                if self:changed(Shelf.deleteSong(entry.file)) then
                    self.entries = nil
                    self:back()
                end
            end)
    end)
    return page.version and (entry.title.." · "..versionLabel(entry)) or entry.title, items
end

function Browser:memberships(page, state)
    local items = {action("Done", function() self:back() end)}
    for _, name in ipairs(bookNames(state)) do
        local selected = state.books[name][page.entry.file]
        local position = #items+1
        items[position] = row((selected and "✓ " or "") .. name, function()
            self:toggleMember(name,page.entry,selected,page,position)
        end)
    end
    if #items == 1 then items[2]={text="Create a songbook from the Songbooks menu first.", dim=true} end
    return "Songbooks · " .. page.entry.title, items
end

function Browser:reorder(page, state)
    local items = {action("Done", function() self:back() end)}
    local ordered = Shelf.orderedEntries(state.books[page.book] or {}, self.entries)
    for index, entry in ipairs(ordered) do
        items[#items+1] = row(index .. ". " .. entry.title, function()
            if page.moving then
                if self:changed(Shelf.moveSong(page.book, page.moving.file, entry.file)) then
                    page.moving = nil
                    page.position = index + 1
                    self:render()
                end
            else
                page.moving = entry
                page.position = index + 1
                self:render()
            end
        end, bookDetail(entry))
    end
    if #ordered==0 then items[#items+1]={text="No songs to reorder", dim=true} end
    if page.moving then
        items[1]=action("Cancel move", function() page.moving=nil; self:render() end)
        return "Choose position for “" .. page.moving.title .. "”", items
    end
    return "Choose a song to move · " .. page.book, items
end

function Browser:options(page)
    return page.book, {
        action("Reorder songs…", function() self:push{kind="reorder", book=page.book} end),
        action("Rename songbook…", function()
            self.input("Rename songbook", "Songbook name", "Rename", page.book, function(name)
                if self:changed(Shelf.nameBook(page.book, name)) then
                    self.pages[#self.pages-1].book = name
                    self:back()
                end
            end)
        end),
        action("Delete songbook…", function()
            self:confirm('Delete “' .. page.book .. '”? Its songs stay in Saved songs.', "Delete songbook", function()
                if self:changed(Shelf.deleteBook(page.book)) then
                    table.remove(self.pages)
                    self:back()
                end
            end)
        end),
    }
end

return Browser
