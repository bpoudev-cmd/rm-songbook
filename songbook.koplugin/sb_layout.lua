local Chords = require("sb_chords")
local Layout = {}
local function cells(s)
    local a = {}
    for c in s:gmatch("[^\128-\191][\128-\191]*") do
        if c=="\t" then
            for _=1,4-#a%4 do a[#a+1]=" " end
        else
            a[#a+1]=c
        end
    end
    return a
end

local function analyze(source, shift)
    local plain = source:gsub("%[/?ch%]", ""):gsub("%s+$", "")
    if plain == "" then return {kind="gap", s=""} end
    if plain:match("^%s*[A-Ga-g#b%d]*%s*[|:]%s*[%-%d]") then return {kind="tab", s=plain} end
    if plain:find("\t", 1, true) then plain = table.concat(cells(plain)) end
    local chords = Chords.line(plain, shift)
    if chords then return {kind="chord", s=chords} end
    local section = plain:match("^%s*%[([^%]]+)%]%s*$")
    if section then return {kind="section", s=section} end
    return {kind="lyric", s=Chords.inline(source, shift):gsub("%s+$","")}
end

-- Wrap chord/lyric pairs and tablature systems at identical character positions.
local function bands(rows, width, line)
    local arrays, longest = {}, 0
    for i, row in ipairs(rows) do arrays[i]=cells(row.s); longest=math.max(longest,#arrays[i]) end
    local groups = {}
    local start = 1
    repeat
        local last = math.min(start+width-1,longest)
        if last<longest and rows[1].kind~="tab" then
            for pivot=last,start+math.floor(width/2),-1 do
                local clear=true
                for _,a in ipairs(arrays) do
                    if a[pivot] and a[pivot]~=" " then clear=false break end
                end
                if clear then last=pivot break end
            end
        end
        -- If the lyric prevents a shared word break, wrap both rows before
        -- the chord rather than showing half its name on each line.
        if rows[1].kind == "chord" then
            local chordCells = arrays[1]
            if chordCells[last] and chordCells[last] ~= " " and chordCells[last+1] and chordCells[last+1] ~= " " then
                local cut = last
                while cut > start and chordCells[cut] ~= " " do cut = cut - 1 end
                if cut > start then last = cut end
            end
        end
        local group={}
        for i,row in ipairs(rows) do
            local stop = math.min(last,#arrays[i])
            local s = stop>=start and table.concat(arrays[i],"",start,stop) or ""
            group[#group+1]={kind=row.kind,s=s}
        end
        if #rows==2 and rows[1].kind=="chord" and not group[1].s:match("%S") then table.remove(group,1) end
        -- A page starts at a group boundary. Keep its source position for font changes.
        group[1].line, group[1].cell = line, start
        groups[#groups+1]=group
        start=last+1
    until start>longest
    return groups
end

function Layout.pages(body,width,height,spacing,shift)
    spacing = spacing or {normal=1, pair=1, blank=1}
    shift = shift or 0
    width = math.max(2, width)
    height = math.max(2 * spacing.normal, height)
    local maxTabRows = math.max(1, math.floor(height / spacing.normal) - 1)
    body=body:gsub("\r\n","\n"):gsub("\r","\n"):gsub("%[/?tab%]","")
    local rows={}
    for s in (body.."\n"):gmatch("(.-)\n") do
        local row=analyze(s,shift)
        if row.kind~="gap" or (#rows>0 and rows[#rows].kind~="gap") then rows[#rows+1]=row end
    end
    if #rows>0 and rows[#rows].kind=="gap" then table.remove(rows) end
    local function advance(row,nextRow)
        if row.kind=="gap" then return spacing.blank end
        if nextRow and row.kind=="chord" and nextRow.kind=="lyric" then
            -- A descending j in maj7 can reach a high accent in the lyric below.
            if spacing.tallPair and row.s:find("j",1,true) and nextRow.s:find("[\128-\255]") then
                return spacing.tallPair
            end
            return spacing.pair
        end
        if nextRow and row.kind=="lyric" and nextRow.kind=="chord" then return spacing.pair end
        return spacing.normal
    end
    local groups, pending={},{height=0}
    local function append(group)
        if #pending>0 and pending.height+group.height<=height then
            pending.height = pending.height + group.height
            for _,r in ipairs(group) do pending[#pending+1]=r end
            group=pending
        elseif #pending>0 then groups[#groups+1]=pending end
        pending={height=0}
        groups[#groups+1]=group
    end
    local i=1
    while i<=#rows do
        local line = i
        local set={rows[i]}
        if rows[i].kind=="tab" then
            while rows[i+1] and rows[i+1].kind=="tab" and #set<maxTabRows do
                i=i+1; set[#set+1]=rows[i]
            end
        elseif rows[i].kind=="chord" and rows[i+1] and rows[i+1].kind=="lyric" then
            i=i+1; set[2]=rows[i]
        end
        for _,group in ipairs(bands(set,width,line)) do
            group.height = 0
            for index, row in ipairs(group) do
                group.height = group.height + advance(row,group[index+1])
            end
            if group[1].kind=="section" then
                if #pending>0 then groups[#groups+1]=pending end
                pending=group
            elseif group[1].kind~="gap" or #pending==0 then append(group) end
        end
        i=i+1
    end
    if #pending>0 then groups[#groups+1]=pending end
    -- Chord to lyric is inside a group. Lyric to chord crosses groups,
    -- so count the tighter gap only if both rows fit in the same column.
    local function heightAfter(used,k)
        local group=groups[k]
        if used>0 then
            local previous=groups[k-1]
            local tail=previous[#previous]
            used=used-advance(tail,nil)+advance(tail,group[1])
        end
        return used+group.height
    end
    local function pack(first,last,limit)
        local cols={{height=0}}
        for k=first,last do
            local group,col=groups[k],cols[#cols]
            local nextHeight=heightAfter(col.height,k)
            if nextHeight>limit then
                col={height=0}; cols[#cols+1]=col
                nextHeight=group.height
            end
            if group[1].kind~="gap" or #col>0 then
                col.height = nextHeight
                for _,r in ipairs(group) do col[#col+1]=r end
            end
        end
        return cols
    end
    -- Fill complete leaves and gently balance the final spread.
    local pages,first={},1
    while first<=#groups do
        local last,used,col=first-1,0,1
        while last<#groups do
            local g=groups[last+1]
            local nextHeight=heightAfter(used,last+1)
            if nextHeight>height then
                if col==2 then break end
                col,used,nextHeight=2,0,g.height
            end
            if used>0 or g[1].kind~="gap" then used=nextHeight end
            last=last+1
        end
        local limit=height
        if last==#groups then
            local total,big=0,0
            for k=first,last do total=heightAfter(total,k); big=math.max(big,groups[k].height) end
            limit=math.min(height,math.max(big,math.ceil(total/2)))
            while limit<height and #pack(first,last,limit)>2 do limit=limit+1 end
        end
        local cols=pack(first,last,limit)
        -- Use a section break when both sides still fit and have substantial text.
        if last==#groups and cols[2] then
            local best
            for cut=first+1,last do
                if groups[cut][1].kind=="section" then
                    local left,right=pack(first,cut-1,height),pack(cut,last,height)
                    if #left==1 and #right==1 then
                        local n,m=left[1].height,right[1].height
                        local difference=math.abs(n-m)
                        if math.min(n,m)*3>=math.max(n,m) and (not best or difference<best) then
                            best,cols=difference,{left[1],right[1]}
                        end
                    end
                end
            end
        end
        -- Trial column breaks above share rows. Apply advances only after balancing.
        for _,col in ipairs(cols) do
            for j,row in ipairs(col) do row.advance=advance(row,col[j+1]) end
        end
        pages[#pages+1]={cols[1],cols[2] or {}}
        first=last+1
    end
    return #pages>0 and pages or {{{},{}}}
end
return Layout
