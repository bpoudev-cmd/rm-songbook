local BB = require("ffi/blitbuffer")
local Screen = require("device").screen
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local ButtonDialog = require("ui/widget/buttondialog")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local Layout = require("sb_layout")
local Fingerings = require("sb_fingerings")
local logger = require("logger")

local Reader = InputContainer:extend{covers_fullscreen=true, modal=true}
local MIN_SIZE, MAX_SIZE = 6, 24
local MIN_TRANSPOSE, MAX_TRANSPOSE = -6, 6
local SIZE_SETTING = "songbook_font_size"

local function probe(face,s,padding)
    local widget=TextWidget:new{text=s,face=face,padding=padding}
    local size=widget:getSize()
    local w,h=size.w,size.h
    widget:free()
    return w,h
end

local function savedFontSize()
    local saved = G_reader_settings:readSetting(SIZE_SETTING)
    if type(saved) == "number" and saved >= MIN_SIZE and saved <= MAX_SIZE and saved == math.floor(saved) then
        return saved
    end
    return G_reader_settings:readSetting("songbook_large_type", false) and 22 or 18
end

function Reader:init()
    self.dimen=Geom:new{x=0,y=0,w=Screen:getWidth(),h=Screen:getHeight()}
    self.ges_events={
        SongTap={GestureRange:new{ges="tap",range=self.dimen}},
        SongSwipe={GestureRange:new{ges="swipe",range=self.dimen}},
    }
    self.fontSize = savedFontSize()
    self.page=1
    self.transpose=self.transpose or 0
    self.paintCount=0
    self:reflow()
end

function Reader:reflow()
    self.renderedPage = nil
    local w,h=self.dimen.w,self.dimen.h
    self.pad=math.floor(w*.043)
    self.header = {
        minus=math.floor(w*.26), picker=math.floor(w*.38),
        plus=math.floor(w*.62), size=math.floor(w*.74),
    }
    self.gutter=math.floor(w*.052)
    self.colWidth=math.floor((w-2*self.pad-self.gutter)/2)
    self.bar=math.floor(h*.062)
    self.startY=math.floor(h*.185)
    self.endY=h-self.bar
    local headingSize = math.floor(self.fontSize * 0.9 + 1)
    self.faces={
        title=Font:getFace("NotoSerif-Regular.ttf",29),
        nav=Font:getFace("cfont",16), info=Font:getFace("cfont",14),
        body=Font:getFace("infont",self.fontSize),
        heading=Font:getFace("tfont",headingSize),
    }
    local inset=math.floor(self.bar*.12)
    local buttonRight=w-self.pad
    local function detailButton(text)
        local tw,th=probe(self.faces.nav,text,0)
        local width=tw+inset*3
        local height=math.min(th+inset*2,math.floor(h*.05))
        local button=Geom:new{x=buttonRight-width,y=math.floor(h*.151-height/2),w=width,h=height}
        buttonRight=button.x-inset
        return button
    end
    if self.addToSongbook then self.addButton=detailButton("Add to songbook") end
    self.chordButton=detailButton("Chords")
    local sample="MMMMMMMMMMMMMMMMMMMM"
    local sampleW, sampleH=probe(self.faces.body,sample)
    -- Use the unpadded body height for both sides of a chord line.
    local _,pairHeight=probe(self.faces.body,sample,0)
    local _,sectionH=probe(self.faces.heading,"Chorus")
    local lineHeight = math.max(sampleH, sectionH)
    local oldStep = math.ceil(lineHeight * 1.17)
    local spacing = {
        normal = lineHeight + math.ceil((oldStep - lineHeight) / 2),
        pair = math.ceil(pairHeight * 0.90),
        tallPair = math.min(sampleH, pairHeight + 1),
        blank = math.ceil(oldStep / 2),
    }
    local columns=math.floor((self.colWidth-2)/(sampleW/#sample))
    local available=math.floor(self.endY-self.startY-self.pad*.3)
    local oldTop = self.pages and self.pages[self.page][1][1]
    self.pages=Layout.pages(self.song.body,columns,available,spacing,self.transpose)
    self.page=1
    if oldTop then
        for index = 2, #self.pages do
            local top = self.pages[index][1][1]
            if top.line > oldTop.line or (top.line == oldTop.line and top.cell > oldTop.cell) then break end
            self.page=index
        end
    end
end

local function label(bb,x,y,w,s,face,align,bold,ink)
    local t=TextWidget:new{text=s,face=face,max_width=w,bold=bold,fgcolor=ink or BB.COLOR_BLACK}
    local tw=t:getSize().w
    if align=="right" then x=x+w-tw elseif align=="center" then x=x+(w-tw)/2 end
    t:paintTo(bb,math.floor(x),math.floor(y))
    t:free()
end

function Reader:drawPage(bb)
    local w,h,p=self.dimen.w,self.dimen.h,self.pad
    bb:paintRect(0,0,w,h,BB.COLOR_WHITE)
    local function rule(yy) bb:paintRect(p,yy,w-2*p,2,BB.COLOR_BLACK) end
    local function txt(xx,yy,width,s,face,align,bold,ink)
        label(bb,xx,yy,width,s,self.faces[face],align,bold,ink)
    end
    local navY=math.floor(self.bar*.24)
    local header = self.header
    local function stepButton(left, right, text)
        local inset = math.floor(self.bar * .12)
        local top = math.floor(self.bar * .10)
        local width, height = right - left - 2*inset, math.floor(self.bar * .72)
        bb:paintRect(left+inset, top, width, height, BB.COLOR_BLACK)
        bb:paintRect(left+inset+2, top+2, width-4, height-4, BB.COLOR_WHITE)
        txt(left,navY,right-left,text,"nav","center")
    end
    txt(p,navY,header.minus-p,"‹   Songbook","nav")
    stepButton(header.minus, header.picker, "-1")
    local transposeLabel = self.transpose == 0 and "Transpose" or string.format("Transpose  %+d", self.transpose)
    txt(header.picker,navY,header.plus-header.picker,transposeLabel,"nav","center")
    stepButton(header.plus, header.size, "+1")
    txt(header.size,navY,w-header.size-p,"Text size   "..self.fontSize,"nav","right")
    rule(self.bar)
    txt(p,self.bar+h*.012,w-2*p,self.song.title,"title")
    local details={}
    for _,key in ipairs({"artist","kind","tuning","capo","credit"}) do
        local v=self.song[key]
        if v and v~="" then
            if key=="capo" then v="Capo "..v elseif key=="credit" then v="Tab by "..v end
            details[#details+1]=v
        end
    end
    local function drawButton(button,text)
        bb:paintRect(button.x,button.y,button.w,button.h,BB.COLOR_BLACK)
        bb:paintRect(button.x+2,button.y+2,button.w-4,button.h-4,BB.COLOR_WHITE)
        local _,th=probe(self.faces.nav,text)
        txt(button.x,button.y+(button.h-th)/2,button.w,text,"nav","center")
    end
    if self.addButton then drawButton(self.addButton,"Add to songbook") end
    drawButton(self.chordButton,"Chords")
    local detailsWidth=math.max(1,self.chordButton.x-p-math.floor(p/3))
    txt(p,math.floor(h*.137),detailsWidth,table.concat(details,"   ·   "),"info")
    local spread=self.pages[self.page]
    bb:paintRect(math.floor(w/2),self.startY,1,self.endY-self.startY-math.floor(p/3),BB.COLOR_GRAY)
    for c,rows in ipairs(spread) do
        local yy = self.startY
        for _,row in ipairs(rows) do
            if row.kind~="gap" and row.s~="" then
                local xx=p+(c-1)*(self.colWidth+self.gutter)
                local head=row.kind=="section"
                txt(xx,yy,self.colWidth,row.s,head and "heading" or "body",nil,
                    row.kind=="chord" and Font.FORCE_SYNTHESIZED_BOLD or nil)
            end
            yy = yy + row.advance
        end
    end
    rule(self.endY)
    local footer=self.endY+navY
    if self.page>1 then txt(p,footer,w*.29,"‹   Previous","nav") end
    txt(w*.33,footer,w*.34,self.page.."  /  "..#self.pages,"info","center")
    if self.page<#self.pages then txt(w*.65,footer,w*.35-p,"Next   ›","nav","right") end
end

function Reader:paintTo(bb, x, y)
    self.paintCount = self.paintCount + 1
    local w, h = self.dimen.w, self.dimen.h
    if not self.pageBuffer then
        self.pageBuffer = BB.new(w, h, bb:getType())
    end
    if self.renderedPage ~= self.page then
        self:drawPage(self.pageBuffer)
        self.renderedPage = self.page
    end
    -- KOReader may need to restore the page after dismissing an overlay.
    bb:blitFrom(self.pageBuffer, x, y, 0, 0, w, h)
end

function Reader:onCloseWidget()
    logger.info("Songbook paints", self.origin or "offline", self.paintCount)
    if self.pageBuffer then
        self.pageBuffer:free()
        self.pageBuffer = nil
        self.renderedPage = nil
    end
    UIManager:setDirty(nil, "full")
end
function Reader:turn(delta)
    local page=math.max(1,math.min(#self.pages,self.page+delta))
    if page~=self.page then self.page=page; UIManager:setDirty(self,"full") end
    return true
end
function Reader.showSizePicker(current, onChanged)
    current = current or savedFontSize()
    local buttons = {}
    local dialog
    for first = MIN_SIZE, MAX_SIZE, 5 do
        local row = {}
        for size = first, math.min(first + 4, MAX_SIZE) do
            local value = size
            row[#row + 1] = {
                text = (value == current and "✓ " or "") .. value,
                callback = function()
                    UIManager:close(dialog)
                    if value ~= current then G_reader_settings:saveSetting(SIZE_SETTING, value) end
                    if onChanged then onChanged(value) end
                end,
            }
        end
        buttons[#buttons + 1] = row
    end
    buttons[#buttons + 1] = {{text = "Cancel", callback = function() UIManager:close(dialog) end}}
    -- KOReader stacks regular dialogs underneath a modal full-screen reader.
    dialog = ButtonDialog:new{
        title = "Text size", buttons = buttons, modal = true,
        width = math.floor(Screen:getWidth() * 0.76),
    }
    UIManager:show(dialog, "ui")
end

function Reader:setTranspose(offset)
    if offset == self.transpose or offset < MIN_TRANSPOSE or offset > MAX_TRANSPOSE then return end
    self.transpose = offset
    if self.saveTranspose then self.saveTranspose(offset) end
    self:reflow()
    UIManager:setDirty(self, "ui")
end

function Reader:stepTranspose(delta)
    local count = MAX_TRANSPOSE - MIN_TRANSPOSE + 1
    self:setTranspose(MIN_TRANSPOSE + (self.transpose - MIN_TRANSPOSE + delta) % count)
end

function Reader:showTransposePicker()
    local buttons = {}
    local dialog
    local function choice(offset)
        local text = offset == 0 and "Original" or string.format("%+d", offset)
        return {
            text = (offset == self.transpose and "✓ " or "") .. text,
            callback = function()
                UIManager:close(dialog)
                self:setTranspose(offset)
            end,
        }
    end
    for _, first in ipairs({-6, -3, 1, 4}) do
        buttons[#buttons+1] = {choice(first), choice(first+1), choice(first+2)}
    end
    buttons[#buttons+1] = {choice(0), {text="Cancel", callback=function() UIManager:close(dialog) end}}
    dialog = ButtonDialog:new{
        title="Transpose by semitones", buttons=buttons, modal=true,
        width=math.floor(Screen:getWidth() * 0.76),
    }
    UIManager:show(dialog, "ui")
end

function Reader:onSongTap(_,ges)
    local x,y=ges.pos.x,ges.pos.y
    local function tapped(button)
        return button and x>=button.x and x<button.x+button.w and y>=button.y and y<button.y+button.h
    end
    if tapped(self.chordButton) then
        UIManager:show(Fingerings:new{reader=self},"ui")
    elseif tapped(self.addButton) then
        self:addToSongbook()
    elseif y<=self.bar then
        local header = self.header
        if x < header.minus then UIManager:close(self)
        elseif x < header.picker then self:stepTranspose(-1)
        elseif x < header.plus then self:showTransposePicker()
        elseif x < header.size then self:stepTranspose(1)
        else
            Reader.showSizePicker(self.fontSize, function(value)
                if value == self.fontSize then return end
                self.fontSize = value
                self:reflow()
                UIManager:setDirty(self, "full")
            end)
        end
    else return self:turn(x<self.dimen.w/2 and -1 or 1) end
    return true
end
function Reader:onSongSwipe(_,ges)
    if ges.direction=="west" then return self:turn(1) end
    if ges.direction=="east" then return self:turn(-1) end
    return true
end
return Reader
