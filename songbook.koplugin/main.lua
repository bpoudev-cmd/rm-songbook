local WidgetContainer=require("ui/widget/container/widgetcontainer")
local Dispatcher=require("dispatcher")
local UIManager=require("ui/uimanager")
local Trapper=require("ui/trapper")
local logger=require("logger")
local Menu=require("ui/widget/menu")
local Button=require("ui/widget/button")
local Info=require("ui/widget/infomessage")
local Input=require("ui/widget/inputdialog")
local Screen=require("device").screen
local json=require("rapidjson")
local Source=require("sb_source")
local Shelf=require("sb_shelf")
local Browser=require("sb_library")
local Reader=require("sb_reader")
local sample=require("sb_sample")

local App=WidgetContainer:extend{name="songbook",is_doc_only=false}
local function info(msg) UIManager:show(Info:new{text=msg, modal=true}) end

local function list(title,items,modal)
    local m=Menu:new{modal=modal,title=title,item_table=items,width=Screen:getWidth(),height=Screen:getHeight(),
        is_popout=false,is_borderless=true}
    -- Leave this list on the stack so closing the next screen restores the selection.
    function m:onMenuSelect(item) if item.callback then item.callback() end; return true end
    function m:onMenuHold(item) if item.hold_callback then item.hold_callback() end; return true end
    UIManager:show(m)
    return m
end

-- KOReader copies its flash preference into each virtual key. Change only
-- this dialog's key instances, including fresh keys made by Shift or Symbols.
local function disableKeyFlashes(widget)
    if type(widget) ~= "table" then return end
    if widget.flash_keyboard ~= nil then
        widget.flash_keyboard = false
        return
    end
    for _, child in ipairs(widget) do disableKeyFlashes(child) end
end

local function quietSearchKeyboard(dialog)
    local keyboard = dialog._input_widget and dialog._input_widget.keyboard
    if not keyboard or keyboard.songbookQuietKeys then return end
    disableKeyFlashes(keyboard)
    if keyboard.initLayer then
        local initLayer = keyboard.initLayer
        function keyboard:initLayer(...)
            initLayer(self, ...)
            disableKeyFlashes(self)
        end
    end
    keyboard.songbookQuietKeys = true
end

local function libraryInput(title, hint, action, initial, callback)
    local dialog
    local function submit()
        local value=dialog:getInputText():match("^%s*(.-)%s*$")
        UIManager:close(dialog)
        callback(value)
    end
    dialog=Input:new{title=title,input_hint=hint,input=initial,modal=true,
        buttons={{{text="Cancel",id="close",callback=function() UIManager:close(dialog) end},
                  {text=action,is_enter_default=true,callback=submit}}}}
    function dialog:onShowKeyboard(...)
        Input.onShowKeyboard(self,...)
        quietSearchKeyboard(self)
    end
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

local function readSong(song, origin, file)
    local options={song=song, origin=origin or "offline"}
    local problem
    local key=file or Shelf.fileFor(song)
    if not file and key and Shelf.load(key) then file=key end
    if file then
        local catalog
        catalog,problem=Shelf.catalog()
        if catalog then
            local ok,err=Shelf.recordOpen(catalog,file)
            if not ok then problem=err end
        end
        local offset=catalog and catalog.offsets[file]
        if type(offset)=="number" and offset%1==0 and math.abs(offset)<=6 then options.transpose=offset end
    end
    options.saveTranspose=function(value)
        if file then
            local ok,err=Shelf.setOffset(file,value)
            if not ok then info(err) end
        end
    end
    options.addToSongbook=function(current)
        if not key then info("This arrangement has no saved-song identifier."); return end
        Browser.chooseBook(list,libraryInput,info,{file=key,title=song.title},function()
            if file then return true end
            local saved=Shelf.save(song)
            if not saved then return nil,"Could not save this arrangement on the tablet." end
            local ok,err=Shelf.setOffset(saved,current.transpose)
            if ok then file=saved end
            return ok,err
        end)
    end
    UIManager:show(Reader:new(options), "ui")
    if problem then info(problem) end
end

local requestActive = false
local function request(url, caption, isSearch, prepare, done)
    if requestActive then return end
    local busy = Info:new{text=caption, modal=true, dismissable=false}
    requestActive = true
    UIManager:show(busy)
    Trapper:wrap(function()
        local ok, completed, result = pcall(function()
            local ownerPid = Source.processId()
            return Trapper:dismissableRunInSubprocess(function()
                local html, why = Source.fetchInWorker(url, ownerPid)
                if not html then return {error=why} end
                local data, problem = Source.data(html, json.decode, isSearch)
                if not data then return {error=problem} end
                local value, err = prepare(data)
                return {value=value, error=err}
            end, busy)
        end)
        -- Only the UI process may save a song, open a menu or touch the screen.
        if ok and completed and type(result) == "table" and result.value then
            local coversMessage
            ok, coversMessage = pcall(done, result.value)
            busy.no_refresh_on_close = ok and coversMessage == true
        end
        UIManager:close(busy)
        requestActive = false
        if not ok or not completed or type(result) ~= "table" then
            info("The request could not be completed. Check the tablet connection and try again.")
        elseif result.error then
            info(result.error)
        end
    end)
end

function App:openResult(row, target, resultsMenu)
    request(row.url, target and "Adding to songbook…" or "Opening arrangement…", false, function(data)
        return Source.song(data, row)
    end, function(song)
        local saved=Shelf.save(song)
        if target then
            if not saved then info("Could not save this arrangement on the tablet."); return end
            Browser.choosePosition(list,info,target.name,{file=saved,title=song.title},function()
                if resultsMenu then UIManager:close(resultsMenu) end
                target.onAdded(saved)
            end)
            return
        end
        readSong(song, "online", saved)
        if not saved then info("Opened for this session. The copy could not be saved to the song folder.") end
        return true
    end)
end

function App:search(query,page,replaceMenu,target)
    request(Source.searchURL(query,page), "Searching Ultimate Guitar…", true, function(data)
        local rows,why=Source.results(data)
        if not rows then return nil, why end
        return {rows=rows, hasNext=data.has_next==true or (data.has_next==nil and #data.results>0)}
    end, function(pageData)
        local rows = pageData.rows
        local items={}
        local resultsMenu
        for _,r in ipairs(rows) do
            local row=r
            local kind=row.kind..(row.version and " v"..row.version or "")
            items[#items+1]={text=row.title.."  ·  "..row.artist,mandatory=kind,
                callback=function() self:openResult(row,target,resultsMenu) end}
        end
        if pageData.hasNext then
            local label=#rows==0 and "No text versions here. Check the next page  ›" or "More results  ›"
            items[#items+1]=Browser.action(label,function()
                self:search(query,page+1,target and resultsMenu or nil,target)
            end)
        end
        if #items==0 then info("No readable text results on this page. Try another title or artist."); return end
        items[#items+1] = Browser.action("Repeat search",function()
            self:search(query,page,resultsMenu,target)
        end)
        if replaceMenu then UIManager:close(replaceMenu) end
        local title=query.."   /   "..page
        if target then title="Add to "..target.name.." · "..title end
        resultsMenu = list(title,items)
        local paints = 0
        local paintMenu, closeMenu = resultsMenu.paintTo, resultsMenu.onCloseWidget
        function resultsMenu:paintTo(...)
            paints = paints + 1
            return paintMenu(self, ...)
        end
        function resultsMenu:onCloseWidget(...)
            logger.info("Songbook paints", "results", paints)
            if closeMenu then return closeMenu(self, ...) end
        end
    end)
end

function App:prompt(target)
    local dialog
    local function submit()
        local q=dialog:getInputText():match("^%s*(.-)%s*$")
        if q=="" then return end
        if #q>500 then info("Enter a shorter title, artist, or tab link."); return end
        UIManager:close(dialog)
        if q:match("^https?://") then
            local url=Source.tabURL(q)
            if url then self:openResult({url=url,title="Ultimate Guitar arrangement",artist="",kind="Text tab"},target)
            else info("Use a full https://tabs.ultimate-guitar.com/tab/… song link.") end
        else self:search(q,1,nil,target) end
    end
    dialog=Input:new{title=target and ("Add to "..target.name.." from Ultimate Guitar") or "Find on Ultimate Guitar",input_hint="Song title, artist, or tab link",
        buttons={{{text="Cancel",id="close",callback=function() UIManager:close(dialog) end},
                  {text="Find",is_enter_default=true,callback=submit}}}}
    function dialog:onShowKeyboard(...)
        Input.onShowKeyboard(self, ...)
        quietSearchKeyboard(self)
    end
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function App:library(kind)
    Browser.open({kind=kind},list,libraryInput,info,readSong,function(name,onAdded)
        self:prompt{name=name,onAdded=onAdded}
    end)
end

function App:onOpenSongbook()
    list("Songbook 1.7",{
        Browser.action("Find on Ultimate Guitar",function() self:prompt() end),
        Browser.action("Saved songs",function() self:library("songs") end),
        Browser.action("Songbooks",function() self:library("books") end),
        {text="The last ferry",mandatory="Practice song",callback=function() readSong(sample) end},
        Browser.action("Text size",function() Reader.showSizePicker() end),
    })
    return true
end
function App:onDispatcherRegisterActions()
    Dispatcher:registerAction("songbook_open", {
        category="none", event="OpenSongbook", title="Open Songbook", general=true,
    })
end

-- The file manager sends SetDimensions after building its file chooser, both
-- at startup and when it replaces the layout (for example after rotation).
function App:onSetDimensions()
    local chooser = self.ui.file_chooser
    local footer = chooser and chooser.page_info
    if not footer or not footer.resetLayout or footer.songbook_button then return end

    local button = Button:new{
        text = "Songbook",
        show_parent = self.ui,
        callback = function() self:onOpenSongbook() end,
    }
    table.insert(footer, button)
    footer.songbook_button = button
    footer:resetLayout()
end

function App:init()
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)
end
function App:addToMainMenu(menu)
    menu.songbook={text="Songbook",sorting_hint="more_tools",callback=function() self:onOpenSongbook() end}
end
return App
