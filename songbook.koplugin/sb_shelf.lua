local Html=require("sb_html")
local Source=require("sb_source")
local json=require("rapidjson")
local lfs=require("libs/libkoreader-lfs")
local Shelf={dir="/home/root/songbook-scores"}

local function slurp(path)
    local f=io.open(path,"rb")
    if not f then return end
    local raw=f:read(1024*1024+1)
    f:close()
    if raw and #raw<=1024*1024 then return raw end
end

function Shelf.ensure()
    if lfs.attributes(Shelf.dir,"mode")=="directory" then return true end
    return lfs.mkdir(Shelf.dir)
end

local function writeJson(dest, value)
    local tmp=dest..".part"
    local ok,encoded=pcall(json.encode,value)
    if not ok or not encoded then return nil end
    local f=io.open(tmp,"wb")
    if not f then return nil end
    local wrote=f:write(encoded)
    local closed=f:close()
    if wrote and closed and os.rename(tmp,dest) then return true end
    os.remove(tmp)
end

local practiceFile="practice-last-ferry.json"

local function scoreFile(file)
    return type(file)=="string" and not file:find("[/%z]") and
        (file==practiceFile or file:match("^ug%-%d+%.json$") or file:match("^.+%.txt$"))
end

local function catalogPath()
    return Shelf.dir.."/.songbooks.json"
end

local function commit(state)
    if writeJson(catalogPath(),state) then return true end
    return nil,"Could not save your songbook changes."
end

-- Keep the old file under a private name until the membership change is
-- committed. If an import reuses its name during recovery, keep the new file.
local function removedPath()
    return Shelf.dir.."/.songbook-deleted"
end

local function finishDeletion(state)
    local file=state.pending_delete
    if not scoreFile(file) then return nil,"Invalid pending song deletion." end
    if not state.purge_only then
        if not lfs.attributes(removedPath(),"mode") then
            local ok,_,errno=os.rename(Shelf.dir.."/"..file,removedPath())
            if not ok and errno~=2 then
                state.pending_delete=nil
                local cleared,err=commit(state)
                if not cleared then return nil,err end
                return nil,"Could not remove the saved file. Check the song folder and try again."
            end
        end
        state.offsets[file]=nil
        state.opened[file]=nil
        for key,preferred in pairs(state.preferred) do
            if preferred==file then state.preferred[key]=nil end
        end
        for _,members in pairs(state.books) do members[file]=nil end
        -- After this commit recovery only touches the staged copy.
        state.purge_only=true
        local ok,err=commit(state)
        if not ok then return nil,err end
    end
    local removed,_,errno=os.remove(removedPath())
    if not removed and errno~=2 then return nil,"Could not finish removing the saved file." end
    state.pending_delete=nil
    state.purge_only=nil
    return commit(state)
end

function Shelf.catalog()
    if not Shelf.ensure() then return nil,"Could not open the song folder." end
    local f,_,errno=io.open(catalogPath(),"rb")
    if not f then
        if errno==2 then return {version=1,books={},offsets={},opened={},preferred={}} end
        return nil,"Could not open the songbook index."
    end
    local raw=f:read("*a")
    f:close()
    local ok,state=pcall(json.decode,raw)
    if not ok or type(state)~="table" or state.version~=1 or
            type(state.books)~="table" or type(state.offsets)~="table" then
        return nil,"Could not read the songbook index."
    end
    for name,members in pairs(state.books) do
        if type(name)~="string" or type(members)~="table" then return nil,"Invalid songbook in the index." end
    end
    -- Old indexes have neither field. Loading them never rewrites scores.
    state.opened=state.opened or {}
    state.preferred=state.preferred or {}
    if type(state.opened)~="table" or type(state.preferred)~="table" then
        return nil,"Could not read the saved version choices."
    end
    if state.pending_delete then
        local done,err=finishDeletion(state)
        if not done then return nil,err end
    end
    return state
end

function Shelf.fileFor(song)
    if song==require("sb_sample") then return practiceFile end
    local id=Source.tabId(song.url)
    return id and ("ug-"..id..".json")
end

function Shelf.save(song)
    local file=Shelf.fileFor(song)
    if not file or not Shelf.catalog() then return nil end
    if writeJson(Shelf.dir.."/"..file,song) then return file end
end

local fold=require("ffi/utf8proc").lowercase
Shelf.fold=fold

function Shelf.searchKey(text)
    return fold((text or ""):gsub("%s+", " "):match("^%s*(.-)%s*$"))
end

local function groupKey(entry)
    if not entry.file:match("^ug%-%d+%.json$") then return end
    local artist,title=Shelf.searchKey(entry.artist),Shelf.searchKey(entry.title)
    if artist~="" and title~="" then return artist.."\n"..title end
end

-- Keep the original file order and file identities for all songbook operations.
function Shelf.groups(entries,state)
    local groups,byKey={},{}
    for _,entry in ipairs(entries) do
        local key=entry.groupKey or entry.file
        local group=byKey[key]
        if not group then
            group={key=key,versions={}}
            byKey[key]=group
            groups[#groups+1]=group
        end
        group.versions[#group.versions+1]=entry
        local rank=tonumber(state.opened[entry.file]) or 0
        if not group.current or rank>group.rank or
            (rank==group.rank and entry.modified>group.current.modified) then
            group.current,group.rank=entry,rank
        end
        if state.preferred[key]==entry.file then group.preferred=entry end
    end
    for _,group in ipairs(groups) do
        group.current=group.preferred or group.current
    end
    return groups,byKey
end

-- A sequence distinguishes rapid opens even on a tablet with an unset clock.
-- Keep earlier ranks so removing a version restores the previous choice.
function Shelf.recordOpen(state,file)
    if not file:match("^ug%-%d+%.json$") then return true end
    local latest=0
    for _,rank in pairs(state.opened) do latest=math.max(latest,tonumber(rank) or 0) end
    if state.opened[file]==latest then return true end
    state.opened[file]=latest+1
    return commit(state)
end

function Shelf.setPreferred(entry,enabled)
    local key=groupKey(entry)
    if not key or lfs.attributes(Shelf.dir.."/"..entry.file,"mode")~="file" then
        return nil,"Could not find this version."
    end
    local state,err=Shelf.catalog()
    if not state then return nil,err end
    state.preferred[key]=enabled and entry.file or nil
    return commit(state)
end

function Shelf.nameBook(old,name)
    local state,err=Shelf.catalog()
    if not state then return nil,err end
    name=name:match("^%s*(.-)%s*$")
    if name=="" or name:find("%c") then return nil,"Enter a songbook name on one line." end
    if old and not state.books[old] then return nil,"This songbook no longer exists." end
    for existing in pairs(state.books) do
        if existing~=old and fold(existing)==fold(name) then return nil,"A songbook with that name already exists." end
    end
    local members=old and state.books[old] or {}
    if old then state.books[old]=nil end
    state.books[name]=members
    return commit(state)
end

function Shelf.deleteBook(name)
    local state,err=Shelf.catalog()
    if not state then return nil,err end
    state.books[name]=nil
    return commit(state)
end

function Shelf.setMember(name,file,selected)
    local state,err=Shelf.catalog()
    if not state then return nil,err end
    if not state.books[name] then return nil,"This songbook no longer exists." end
    if not scoreFile(file) or (selected and lfs.attributes(Shelf.dir.."/"..file,"mode")~="file") then
        return nil,"This saved song no longer exists."
    end
    local members=state.books[name]
    if selected then
        if members[file] then return true end
        local last=0
        for _,rank in pairs(members) do
            if type(rank)=="number" and rank>last then last=rank end
        end
        members[file]=last+1
    else
        members[file]=nil
    end
    return commit(state)
end

-- Version 1.5 stored membership as true and displayed songs alphabetically.
-- Those members precede later additions until the user chooses a new order.
function Shelf.orderedEntries(members, entries)
    local ordered={}
    for _,entry in ipairs(entries) do
        if members[entry.file] then ordered[#ordered+1]=entry end
    end
    table.sort(ordered,function(a,b)
        local left,right=members[a.file],members[b.file]
        left=type(left)=="number" and left or 0
        right=type(right)=="number" and right or 0
        if left~=right then return left<right end
        local at,bt=fold(a.title),fold(b.title)
        if at~=bt then return at<bt end
        return a.file<b.file
    end)
    return ordered
end

-- Determine positions from the whole songbook, even when its visible list is filtered.
function Shelf.insertionPlan(name,entry)
    local state,err=Shelf.catalog()
    if not state then return nil,err end
    local members=state.books[name]
    if not members then return nil,"This songbook no longer exists." end
    local entries=Shelf.entries()
    if not entries then return nil,"Could not open the song folder." end
    local ordered=Shelf.orderedEntries(members,entries)
    local position=#ordered+1
    local title=fold(entry.title)
    local previous
    for i,member in ipairs(ordered) do
        local current=fold(member.title)
        if previous and current<previous then
            position=nil
            break
        end
        if position==#ordered+1 and title<current then position=i end
        previous=current
    end
    return {state=state,members=members,ordered=ordered,alphabetical=position}
end

local function saveOrder(state,members,ordered)
    for i,entry in ipairs(ordered) do members[entry.file]=i end
    return commit(state)
end

function Shelf.insertSong(name,entry,place)
    if not scoreFile(entry.file) or lfs.attributes(Shelf.dir.."/"..entry.file,"mode")~="file" then
        return nil,"Could not find this song in Saved songs."
    end
    local plan,err=Shelf.insertionPlan(name,entry)
    if not plan then return nil,err end
    if plan.members[entry.file] then return true end
    local position
    if place=="alphabetical" then
        position=plan.alphabetical
    elseif place=="end" then
        position=#plan.ordered+1
    else
        for i,member in ipairs(plan.ordered) do
            if member.file==place then position=i; break end
        end
    end
    if not position then return nil,"The songbook changed. Choose a position again." end
    table.insert(plan.ordered,position,entry)
    return saveOrder(plan.state,plan.members,plan.ordered)
end

function Shelf.moveSong(name,file,destination)
    local state,err=Shelf.catalog()
    if not state then return nil,err end
    local members=state.books[name]
    if not members then return nil,"This songbook no longer exists." end
    local entries=Shelf.entries()
    if not entries then return nil,"Could not open the song folder." end
    local ordered=Shelf.orderedEntries(members,entries)
    local from,to
    for i,entry in ipairs(ordered) do
        if entry.file==file then from=i end
        if entry.file==destination then to=i end
    end
    if not from or not to then return nil,"The songbook changed. Choose the songs again." end
    if from==to then return true end
    local moved=table.remove(ordered,from)
    table.insert(ordered,to,moved)
    return saveOrder(state,members,ordered)
end

function Shelf.setOffset(file,offset)
    local state,err=Shelf.catalog()
    if not state then return nil,err end
    if not scoreFile(file) or lfs.attributes(Shelf.dir.."/"..file,"mode")~="file" then return nil,"This saved song no longer exists." end
    if type(offset)~="number" or offset%1~=0 or math.abs(offset)>6 then return nil,"Invalid transpose setting." end
    state.offsets[file]=offset~=0 and offset or nil
    return commit(state)
end

function Shelf.deleteSong(file)
    if not scoreFile(file) then return nil,"Invalid song filename." end
    local state,err=Shelf.catalog()
    if not state then return nil,err end
    if lfs.attributes(removedPath(),"mode") then return nil,"The song deletion staging path is already occupied." end
    if lfs.attributes(Shelf.dir.."/"..file,"mode")~="file" then return nil,"This saved song no longer exists." end
    state.pending_delete=file
    local ok,why=commit(state)
    if not ok then return nil,why end
    return finishDeletion(state)
end

function Shelf.load(entry)
    if not scoreFile(entry) then return end
    local raw=slurp(Shelf.dir.."/"..entry)
    if not raw then return end
    if entry:match("%.txt$") then
        raw=raw:gsub("^\239\187\191","")
        if #raw<=256*1024 and raw:match("%S") then
            return {title=Html.repairCharacters(entry:sub(1,-5)),kind="Local arrangement",body=Html.repairCharacters(raw)}
        end
    else
        local ok,s=pcall(json.decode,raw)
        if ok and type(s)=="table" and type(s.body)=="string" and #s.body<=256*1024 and type(s.title)=="string" then
            -- Earlier versions cached the page's entity spelling in some display fields.
            local function display(value)
                if s.text_format == "plain-v1" then return value end
                return Html.text(value)
            end
            local song={title=display(s.title),body=display(s.body),text_format="plain-v1"}
            if type(s.url)=="string" then song.url=s.url end
            song.version=tonumber(s.version)
            for _,k in ipairs({"artist","kind","tuning","capo","credit"}) do
                if type(s[k])=="string" then song[k]=display(s[k]) end
            end
            return song
        end
    end
end

function Shelf.entries()
    if not Shelf.ensure() then return nil end
    local entries,firstByKey={},{}
    for filename in lfs.dir(Shelf.dir) do
        local attr=scoreFile(filename) and lfs.attributes(Shelf.dir.."/"..filename)
        if attr and attr.mode=="file" then
            local song=Shelf.load(filename)
            local entry={file=filename,title=song and song.title or filename,artist=song and song.artist,
                kind=song and song.kind,version=song and song.version,credit=song and song.credit,
                modified=attr.modification or 0}
            local key=groupKey(entry)
            if key then
                entry.groupKey=key
                if firstByKey[key] then
                    firstByKey[key].multiple=true
                    entry.multiple=true
                else
                    firstByKey[key]=entry
                end
            end
            entries[#entries+1]=entry
        end
    end
    table.sort(entries,function(a,b)
        local left,right=fold(a.title),fold(b.title)
        if left==right then return a.file<b.file end
        return left<right
    end)
    return entries
end
return Shelf
