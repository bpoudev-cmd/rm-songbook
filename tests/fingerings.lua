-- Run from the repository root with lua tests/fingerings.lua
package.path = "./songbook.koplugin/?.lua;" .. package.path
local function new(_, obj) return obj end
local widget = {new=new, extend=new}
package.loaded["ui/geometry"] = widget
package.loaded["ui/gesturerange"] = widget
package.loaded["ui/widget/container/inputcontainer"] = widget
package.loaded["ui/uimanager"] = {setDirty=function() end}
package.loaded["ui/font"] = {getFace=function(_, _, size) return size end}
package.loaded["ffi/blitbuffer"] = {}
package.loaded["ui/widget/textwidget"] = {new=function(_, label)
    function label:getSize() return {w=math.min(self.max_width, #self.text*self.face), h=self.face*2} end
    function label:paintTo() end
    function label:free() end
    return label
end}

local Fingerings = require("sb_fingerings")
local names = {"C","D","E","F","G","A","B","Am","Dm","Em","G7","C7","D7"}
local function screen(w,h,count)
    local reader = {dimen={w=w,h=h}, song={body=table.concat(names," ",1,count)}, transpose=0}
    local view = setmetatable({reader=reader}, {__index=Fingerings})
    view:init()
    return view
end

-- Capture diagram positions while still running the shape generator and drawing code.
local function draw(view)
    local cells = {}
    function view:diagram(bb,x,y,name,shape,index,total)
        assert(shape)
        assert(x>=self.pad and x+self.cellW<=self.dimen.w-self.pad)
        assert(y>=self.top and y+self.cellH<=self.bottom)
        cells[#cells+1] = {name=name, index=index,
            x=x+math.floor(self.cellW/2), y=y+math.floor(self.cellH/2)}
        Fingerings.diagram(self,bb,x,y,name,shape,index,total)
    end
    view:paintTo({paintRect=function() end},0,0)
    return cells
end

local function tap(view,pos)
    view:onDiagramTap(nil,{pos=pos})
end

for _,size in ipairs({{1404,1872},{1872,1404}}) do
    local w,h=size[1],size[2]
    local short=screen(w,h,6)
    assert(#draw(short)==6 and short.cols*short.rows==6)
    assert(screen(w,h,7):pageCount()==1)
    assert(screen(w,h,12):pageCount()==1)
    local view=screen(w,h,13)
    assert(view:pageCount()==2)
    assert(view.cols==(w>h and 4 or 3) and view.rows*view.cols==12)
    local cells=draw(view)
    assert(#cells==12)
    for i,cell in ipairs(cells) do
        assert(cell.name==names[i])
        tap(view,cell)
        assert(view.detail==cell.name and view.cols*view.rows==6)
        view:onBack()
        assert(not view.detail and view.cols*view.rows==12)
    end
    view:onDiagramSwipe(nil,{direction="west"})
    local last=draw(view)
    assert(#last==1 and last[1].name==names[13])
    tap(view,cells[2])
    assert(not view.detail)
    tap(view,last[1])
    local shapes=draw(view)
    assert(#shapes==6)
    tap(view,shapes[6])
    assert(not view.detail and view.page==2 and draw(view)[1].index==6)
    tap(view,{x=10,y=view.bottom+1})
    assert(view.page==1)
    tap(view,{x=w-10,y=view.bottom+1})
    assert(view.page==2)
end
print("Chord diagram checks passed")
