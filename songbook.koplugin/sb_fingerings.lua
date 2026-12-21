-- Six-string guitar. Fret numbers are relative to the nut or capo.
local Chords = require("sb_chords")
local BB = require("ffi/blitbuffer")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")

local Fingerings = InputContainer:extend{modal=true, covers_fullscreen=true}
local CHORDS_PER_PAGE = 12
local tuning = {4,9,14,19,23,28}
local naturals = {C=0,D=2,E=4,F=5,G=7,A=9,B=11}
local function pitch(note)
    local accidental = note:sub(2)
    local delta = accidental=="#" and 1 or accidental=="b" and -1 or 0
    return (naturals[note:sub(1,1)] + delta) % 12
end

-- Intervals from the root. Higher extensions may omit the perfect fifth.
local qualities = {
    [""]={0,4,7}, m={0,3,7}, ["5"]={0,7}, dim={0,3,6}, aug={0,4,8},
    sus2={0,2,7}, sus4={0,5,7}, ["6"]={0,4,7,9}, m6={0,3,7,9},
    ["7"]={0,4,7,10}, m7={0,3,7,10}, maj7={0,4,7,11}, mMaj7={0,3,7,11},
    dim7={0,3,6,9}, m7b5={0,3,6,10}, ["7b5"]={0,4,6,10}, ["7#5"]={0,4,8,10},
    ["7sus4"]={0,5,7,10}, ["7sus2"]={0,2,7,10}, add9={0,2,4,7},
    madd9={0,2,3,7}, add11={0,4,5,7}, madd11={0,3,5,7},
    ["9"]={0,2,4,7,10}, m9={0,2,3,7,10}, maj9={0,2,4,7,11},
    ["7b9"]={0,1,4,7,10}, ["7#9"]={0,3,4,7,10}, ["6/9"]={0,2,4,7,9},
    ["11"]={0,2,5,7,10}, m11={0,3,5,7,10}, ["13"]={0,2,4,9,10},
    maj13={0,2,4,9,11}, m13={0,2,3,9,10},
}
local aliases = {
    maj="", M="", min="m", ["-"]="m", ["+"]="aug", sus="sus4",
    M7="maj7", M9="maj9", min7="m7", min9="m9", ["-7"]="m7",
    ["ø"]="m7b5", ["ø7"]="m7b5", ["°"]="dim", ["°7"]="dim7",
    ["Δ"]="maj7", ["Δ7"]="maj7", ["7sus"]="7sus4", ["7+"]="maj7",
    add2="add9", madd2="madd9", ["69"]="6/9", mmaj7="mMaj7", aug7="7#5",
}

local function normalize(s)
    return (s:gsub("♭","b"):gsub("♯","#"))
end

local function parse(name)
    local symbol = normalize(name)
    local bass = symbol:match("/([A-G][b#]?)$")
    if bass then symbol = symbol:sub(1,-#bass-2) end
    local note,suffix = symbol:match("^([A-G][b#]?)(.*)$")
    if not note then return end
    suffix = suffix:gsub("[()]",""):gsub("^Maj","maj"):gsub("^Min","min")
    suffix = aliases[suffix] or suffix
    local intervals = qualities[suffix]
    if not intervals then return end
    local root = pitch(note)
    local chord = {root=root, bass=bass and pitch(bass) or root, quality=suffix, tones={}, required={}}
    for _,step in ipairs(intervals) do
        local tone = (root+step)%12
        chord.tones[tone] = true
        if step~=7 or #intervals<4 then chord.required[tone] = true end
    end
    return chord
end

-- Frets run from low E to high E. x is silent, 0 is open.
local familiar = {
    C={"x32010","x32013"}, D={"xx0232"}, E={"022100"}, F={"133211","xx3211"},
    G={"320003","320033"}, A={"x02220"}, B={"x24442"},
    Am={"x02210"}, Bm={"x24432"}, Cm={"x35543"}, Dm={"xx0231"}, Em={"022000"},
    Fm={"133111"}, Gm={"355333"}, ["F#m"]={"244222"}, ["Bb"]={"x13331"},
    A7={"x02020"}, B7={"x21202"}, C7={"x32310"}, D7={"xx0212"}, E7={"020100"},
    G7={"320001"}, Am7={"x02010"}, Dm7={"xx0211"}, Em7={"020000"},
    Cmaj7={"x32000"}, Dmaj7={"xx0222"}, Fmaj7={"xx3210"}, Gmaj7={"320002"},
    Asus2={"x02200"}, Asus4={"x02230"}, Dsus2={"xx0230"}, Dsus4={"xx0233"},
    Cadd9={"x32033"}, ["D/F#"]={"2x0232"}, ["G/B"]={"x20033"},
    ["C/G"]={"332010"}, ["C/E"]={"032010"}, ["Am/G"]={"302210"},
}
local function signature(frets)
    local parts={}
    for i,f in ipairs(frets) do parts[i]=f<0 and "x" or string.format("%x",f) end
    return table.concat(parts)
end

-- Allocate fingers from lowest fret upwards. Only barre across strings that
-- sound at this fret or higher, never across an open or muted string.
local function hand(frets,low,high)
    local fingers,bars={},{}
    local count,pressed=0,0
    for _,f in ipairs(frets) do if f>0 then pressed=pressed+1 end end
    for fret=low,high do
        local i=1
        while i<=6 do
            if frets[i]~=fret then
                i=i+1
            else
                local last=i
                for j=i+1,6 do
                    if frets[j]<fret then break end
                    if frets[j]==fret then last=j end
                end
                if pressed<=4 and not (fret==low and pressed==4 and last-i>1) then
                    last=i
                elseif fret~=low and last-i>2 then
                    last=i
                end
                if last>i then
                    bars[#bars+1]={i,last,fret}
                    for j=i+1,last do
                        if frets[j]==fret then pressed=pressed-1 end
                    end
                end
                count=count+1
                if count>4 then return end
                for j=i,last do
                    if frets[j]==fret then fingers[j]=count end
                end
                i=last+1
            end
        end
    end
    if #bars>2 then return end
    -- Use ring and little fingers for the two strings above an E-shape barre.
    if #bars==1 and bars[1][1]==1 and bars[1][2]==6 and frets[2]==low+2 and frets[3]==low+2 and frets[4]<=low+1 and frets[5]==low then
        fingers[2],fingers[3]=3,4
    elseif #bars==2 and bars[2][3]==low+2 and count==2 then
        for i=bars[2][1],bars[2][2] do fingers[i]=3 end
    end
    return fingers,bars,count
end

-- Keep the familiar open shapes first and then offer different neck positions.
function Fingerings.shapes(name)
    local chord=parse(name)
    if not chord then return {} end
    local preferred={}
    for i,pattern in ipairs(familiar[normalize(name)] or {}) do preferred[pattern]=i end
    local candidates,seen={},{}
    local frets={-1,-1,-1,-1,-1,-1}
    local tones={}
    local function consider(first,last,low,high,gap)
        for tone in pairs(chord.required) do
            if not tones[tone] or tones[tone]==0 then return end
        end
        if high==0 then low=1 end
        local id=signature(frets)
        if seen[id] then return end
        seen[id]=true
        local fingers,bars,count=hand(frets,low,high)
        if not fingers then return end
        local played=last-first+1-gap
        local cost=(6-played)*5 + gap*9 + (high-low)*3 + low*1.6 + count + #bars*3
        local fifth=(chord.root+7)%12
        if chord.tones[fifth] and (tones[fifth] or 0)==0 then cost=cost+6 end
        if #bars>1 then cost=cost+6 end
        if low>=10 then cost=cost+6 end
        if frets[first]==low and (high-low)<=2 and played>=4 then cost=cost-6 end
        if first==1 and frets[1]==low and frets[2]==low+2 and frets[6]==low then cost=cost-12 end
        if preferred[id] then cost=-100+preferred[id] end
        if id=="2x0232" then
            fingers={[1]=1,[4]=2,[5]=4,[6]=3}
            bars={}
        end
        local copy={}
        for i=1,6 do copy[i]=frets[i] end
        candidates[#candidates+1]={frets=copy,fingers=fingers,bars=bars,low=low,
            start=high<=4 and 1 or low,score=cost,id=id}
    end

    -- Enumerate only chord tones in a four-fret window. Constrain the actual
    -- lowest note to the requested bass and avoid wide stretches.
    for base=1,12 do
        local choices={}
        for i=1,6 do
            choices[i]={}
            for f=base==1 and 0 or base,base+3 do
                if chord.tones[(tuning[i]+f)%12] then
                    table.insert(choices[i],f)
                end
            end
        end
        local function extend(i,first,bass,low,high,gap)
            if i-first-gap>=3 and (base==1 or low==base) and frets[i-1]>=0 then
                consider(first,i-1,low,high,gap)
            end
            if i>6 then return end
            if gap==0 and i==first+1 and i<=3 then
                extend(i+1,first,bass,low,high,1)
            end
            for _,f in ipairs(choices[i]) do
                local note=tuning[i]+f
                if note>=bass then
                    local tone=note%12
                    tones[tone]=(tones[tone] or 0)+1
                    frets[i]=f
                    extend(i+1,first,bass,f>0 and math.min(low,f) or low,math.max(high,f),gap)
                    frets[i]=-1
                    tones[tone]=tones[tone]-1
                end
            end
        end
        for first=1,4 do
            for f=base==1 and 0 or base,base+3 do
                local bass=tuning[first]+f
                if bass%12==chord.bass then
                    frets[first]=f
                    tones[chord.bass]=1
                    extend(first+1,first,bass,f==0 and 99 or f,f,0)
                    frets[first]=-1
                    tones[chord.bass]=0
                end
            end
        end
    end
    table.sort(candidates,function(a,b)
        if a.score==b.score then return a.id<b.id end
        return a.score<b.score
    end)
    local result,used={},{}
    for pass=1,2 do
        for _,shape in ipairs(candidates) do
            if not shape.chosen and (pass==2 or not used[shape.start]) then
                used[shape.start]=true
                shape.chosen=true
                result[#result+1]=shape
                if #result==6 then return result end
            end
        end
    end
    return result
end

local function rect(bb,x,y,w,h,ink)
    bb:paintRect(math.floor(x),math.floor(y),math.max(1,math.floor(w)),math.max(1,math.floor(h)),ink or BB.COLOR_BLACK)
end

local function label(bb,x,y,width,text,face,align,invert)
    local widget=TextWidget:new{text=text,face=face,max_width=math.floor(width),padding=0,
        fgcolor=invert and BB.COLOR_WHITE or BB.COLOR_BLACK}
    local size=widget:getSize()
    if align=="right" then x=x+width-size.w
    elseif align~="left" then x=x+(width-size.w)/2 end
    widget:paintTo(bb,math.floor(x),math.floor(y-size.h/2))
    widget:free()
end

local function disc(bb,x,y,radius)
    local r=math.floor(radius)
    rect(bb,x-r*.68,y-r*.68,r*1.36,r*1.36)
    for dy=-r,r do
        local dx=math.floor(math.sqrt(r*r-dy*dy))
        rect(bb,x-dx,y+dy,2*dx+1,1)
    end
end

function Fingerings:init()
    local w,h=self.reader.dimen.w,self.reader.dimen.h
    self.dimen=Geom:new{x=0,y=0,w=w,h=h}
    self.ges_events={
        DiagramTap={GestureRange:new{ges="tap",range=self.dimen}},
        DiagramSwipe={GestureRange:new{ges="swipe",range=self.dimen}},
    }
    self.namesList=Chords.names(self.reader.song.body,self.reader.transpose)
    self.variants={}
    self.reader.shapeChoice=self.reader.shapeChoice or {}
    self.page=1
    self.pad=math.floor(w*.043)
    self.top=math.floor(h*.14)
    self.bottom=math.floor(h*.905)
    self:updateGrid()
    self.nav=Font:getFace("cfont",16)
    self.small=Font:getFace("cfont",13)
    self.heading=Font:getFace("tfont",21)
    self.digit=Font:getFace("tfont",13)
end

function Fingerings:updateGrid()
    -- Keep large diagrams for short songs and the six alternate fingerings.
    local compact=not self.detail and #self.namesList>6
    self.cols=compact and 3 or 2
    self.rows=compact and 4 or 3
    if self.dimen.w>self.dimen.h then self.cols,self.rows=self.rows,self.cols end
    self.cellW=math.floor((self.dimen.w-self.pad*2)/self.cols)
    self.cellH=math.floor((self.bottom-self.top)/self.rows)
end

function Fingerings:options(name)
    if not self.variants[name] then self.variants[name]=Fingerings.shapes(name) end
    return self.variants[name]
end

function Fingerings:diagram(bb,x,y,name,shape,index,total)
    local w,h=self.cellW,self.cellH
    local center=x+w/2
    label(bb,x+8,y+h*.09,w-16,self.detail and ("Shape "..index) or name,self.heading)
    if not shape then
        label(bb,x+8,y+h*.49,w-16,"No matching shape",self.nav)
        return
    end
    local dx=math.floor(math.min(w/8.5,h*.14))
    local dy=math.floor(h*.135)
    local left=center-2.5*dx
    local top=y+math.floor(h*.275)
    local thick=math.max(2,math.floor(dx*.035))
    local radius=math.floor(math.min(dx,dy)*.39)
    for i=0,4 do
        local size=(i==0 and shape.start==1) and thick*3 or thick
        rect(bb,left,top+i*dy,dx*5+thick,size)
    end
    for i,fret in ipairs(shape.frets) do
        local sx=left+(i-1)*dx
        rect(bb,sx,top,thick,4*dy)
        if fret<=0 then
            label(bb,sx-dx/2,top-dy*.48,dx,fret==0 and "O" or "X",self.small)
        end
    end
    if shape.start>1 then
        label(bb,x+3,top+dy/2,left-x-radius-14,shape.start.." fr",self.small,"right")
    end
    for _,bar in ipairs(shape.bars) do
        local cy=top+(bar[3]-shape.start+.5)*dy
        rect(bb,left+(bar[1]-1)*dx,cy-radius*.52,(bar[2]-bar[1])*dx,radius*1.04)
    end
    for i,finger in pairs(shape.fingers) do
        local sx=left+(i-1)*dx
        local cy=top+(shape.frets[i]-shape.start+.5)*dy
        disc(bb,sx,cy,radius)
        label(bb,sx-radius,cy,2*radius,tostring(finger),self.digit,nil,true)
    end
    local caption
    if self.detail then
        caption=index==(self.reader.shapeChoice[name] or 1) and "Selected" or "Use this shape"
    else
        caption=total==1 and "1 shape" or (total.." shapes  ›")
    end
    label(bb,x+4,y+h*.91,w-8,caption,self.small)
end

function Fingerings:pageCount()
    return math.max(1,math.ceil(#self.namesList/CHORDS_PER_PAGE))
end

function Fingerings:paintTo(bb,x,y)
    local w,h,p=self.dimen.w,self.dimen.h,self.pad
    rect(bb,x,y,w,h,BB.COLOR_WHITE)
    local detail=self.detail
    label(bb,x+p,y+h*.036,w*.24,detail and "‹  Chords" or "‹  Song",self.nav,"left")
    label(bb,x+w*.25,y+h*.036,w*.5,detail or "Guitar chords",self.heading)
    if not detail then
        local count=#self.namesList
        label(bb,x+w*.75,y+h*.036,w*.25-p,count==1 and "1 chord" or count.." chords",self.small,"right")
    end
    local subtitle="Standard guitar   ·   E A D G B E   ·   Frets from nut or capo"
    label(bb,x+p,y+h*.082,w-2*p,subtitle,self.small)
    label(bb,x+p,y+h*.115,w-2*p,"X  mute     O  open     1–4  index to little finger     Line  barre",self.small)
    rect(bb,x+p,y+self.top,w-2*p,2)
    if #self.namesList==0 then
        label(bb,x+p,y+h*.43,w-2*p,"No chord symbols found",self.heading)
        label(bb,x+p,y+h*.5,w-2*p,"Use chord lines such as G   D   Em   C above the lyrics.",self.nav)
    else
        local start=detail and 0 or (self.page-1)*CHORDS_PER_PAGE
        for slot=1,self.cols*self.rows do
            local name=detail or self.namesList[start+slot]
            if not name then break end
            local shapes=self:options(name)
            if detail and not shapes[slot] then break end
            local index=detail and slot or self.reader.shapeChoice[name] or 1
            local col=(slot-1)%self.cols
            local row=math.floor((slot-1)/self.cols)
            local left=x+p+col*self.cellW
            local top=y+self.top+row*self.cellH
            if row>0 then rect(bb,left,top,self.cellW,1,BB.COLOR_GRAY) end
            if col>0 then rect(bb,left,top,1,self.cellH,BB.COLOR_GRAY) end
            self:diagram(bb,left,top,name,shapes[index],index,#shapes)
        end
    end
    rect(bb,x+p,y+self.bottom,w-2*p,2)
    local footer=y+h*.95
    if detail then
        label(bb,x+p,footer,w-2*p,"Tap a shape to use it in the chord list",self.nav)
    else
        if self.page>1 then label(bb,x+p,footer,w*.2,"‹  Previous",self.nav,"left") end
        if self.page<self:pageCount() then label(bb,x+w*.75,footer,w*.25-p,"Next  ›",self.nav,"right") end
        if #self.namesList>0 then
            label(bb,x+w*.22,footer,w*.56,"Tap a chord for shapes   ·   "..self.page.." / "..self:pageCount(),self.small)
        end
    end
end

function Fingerings:refresh()
    self:updateGrid()
    UIManager:setDirty(self,"ui")
    return true
end

function Fingerings:onBack()
    if self.detail then
        self.detail=nil
        return self:refresh()
    end
    UIManager:close(self)
    return true
end
function Fingerings:turn(delta)
    if self.detail then return true end
    self.page=math.max(1,math.min(self.page+delta,self:pageCount()))
    return self:refresh()
end
function Fingerings:onDiagramSwipe(_,ges)
    if ges.direction=="west" then return self:turn(1) end
    if ges.direction=="east" then return self:turn(-1) end
    return true
end
function Fingerings:onDiagramTap(_,ges)
    local x,y=ges.pos.x,ges.pos.y
    local w=self.dimen.w
    if y<self.top then
        if x<w*.28 and y<self.dimen.h*.08 then return self:onBack() end
        return true
    end
    if y>=self.bottom then
        if x<w*.22 then return self:turn(-1) end
        if x>w*.78 then return self:turn(1) end
        return true
    end
    local col=math.floor((x-self.pad)/self.cellW)
    local row=math.floor((y-self.top)/self.cellH)
    if col<0 or col>=self.cols or row>=self.rows then return true end
    local slot=row*self.cols+col+1
    if self.detail then
        if self:options(self.detail)[slot] then
            self.reader.shapeChoice[self.detail]=slot
            self.detail=nil
        end
    else
        local name=self.namesList[(self.page-1)*CHORDS_PER_PAGE+slot]
        if name and #self:options(name)>0 then self.detail=name end
    end
    return self:refresh()
end

return Fingerings
