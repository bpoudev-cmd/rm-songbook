-- Only public, text-based Ultimate Guitar arrangements are supported.
local Html = require("sb_html")
local Source = {}
local kinds = { Chords=true, Tab=true, Tabs=true, Bass=true, ["Bass Tabs"]=true, Ukulele=true, ["Ukulele Chords"]=true, ["Text tab"]=true }

local function encodeByte(c)
    return string.format("%%%02X", c:byte())
end

function Source.searchURL(query, page)
    local encoded = query:gsub("[^%w_.~-]", encodeByte)
    return "https://www.ultimate-guitar.com/search.php?search_type=title&value=" .. encoded .. "&page=" .. (page or 1)
end

-- The share link /tab/123 and the descriptive /tab/artist/title-chords-123
-- identify the same arrangement. Use its ID for both deduplication and storage.
function Source.tabId(url)
    if type(url) ~= "string" then return end
    local path = url:match("^https://tabs%.ultimate%-guitar%.com/tab/(.+)$")
    if not path then return end
    return path:match("^(%d+)/?$") or path:match("^[%w_/.%%~-]+%-(%d+)/?$")
end

function Source.tabURL(url)
    if type(url) ~= "string" then return end
    -- A tab slug in embedded JSON can still contain &aelig; or &#230;.
    -- Resolve these before treating # as the start of a fragment.
    url = Html.repairCharacters(url):match("^[^?#]+") or ""
    if url:match("^/tab/") then url = "https://tabs.ultimate-guitar.com" .. url end
    -- Some results contain literal UTF-8 slugs. Keep existing escapes intact.
    url = url:gsub("[\128-\255]", encodeByte)
    if Source.tabId(url) then return url end
end

-- Keep entities intact here. Display fields are decoded after tags have been removed.
local function stripTags(markup)
    return (markup:gsub("<!%-%-.-%-%->",""):gsub("<br%s*/?>","\n"):gsub("<[^>]+>",""))
end

local slugs={chords="Chords", tab="Tabs", tabs="Tabs", bass="Bass", ukulele="Ukulele"}
local function linkedResults(html)
    local rows, artist, hasNext, sawTabs = {}, "", false, false
    for attrs, inner in html:gmatch("<a%s+([^>]-)>(.-)</a>") do
        local _,href=attrs:match("href%s*=%s*(['\"])(.-)%1")
        if href then
            local name=stripTags(inner):match("^%s*(.-)%s*$")
            local url=Source.tabURL(Html.decode(href))
            if url then
                sawTabs=true
                local slug=url:match("%-([a-z]+)%-%d+/?$")
                -- Numeric links carry no format. Check for a text score on open.
                local numeric=url:match("/tab/%d+/?$")
                local kind=numeric and "Text tab" or slugs[slug]
                if kind and name~="" then
                    local title,version=name:match("^(.-)%s*%([Vv]er%s+(%d+)%)%s*$")
                    local who=artist
                    if who=="" and not numeric then who=(href:match("/tab/([^/]+)/") or ""):gsub("-"," ") end
                    rows[#rows+1]={song_name=title or name,artist_name=who,type=kind,
                        version=tonumber(version) or 1,tab_url=url}
                end
            elseif href:find("/artist/",1,true) and name~="" then artist=name
            elseif href:find("search.php",1,true) and name:upper():match("^NEXT") then hasNext=true end
        end
    end
    if sawTabs or hasNext or html:lower():find("0 tabs found",1,true) or html:lower():find("no results",1,true) then
        return {results=rows,has_next=hasNext}
    end
end

local function preformattedSong(html)
    local pre=html:match("<pre>(.-)</pre>") or html:match("<pre%s+[^>]*>(.-)</pre>")
    if not pre then return end
    local body=stripTags(pre)
    if not body:match("%S") then return end
    local title=stripTags(html:match("<h1[^>]*>(.-)</h1>") or "")
    local tab={}
    if title~="" then tab.page_title=title end
    return {tab_view={wiki_tab={content=body}},tab=tab}
end

function Source.data(html, decode, isSearch)
    for _, value in html:gmatch("data%-content%s*=%s*(['\"])(.-)%1") do
        local ok, obj = pcall(decode, Html.decode(value))
        local store = ok and type(obj) == "table" and obj.store
        local data = type(store) == "table" and type(store.page) == "table" and store.page.data
        if type(data) == "table" and ((isSearch and type(data.results) == "table") or
            (not isSearch and type(data.tab_view) == "table")) then return data end
    end
    local visible
    if isSearch then visible=linkedResults(html) else visible=preformattedSong(html) end
    if visible then return visible end
    return nil, "Ultimate Guitar did not send readable page data. Try again later, or open a local text arrangement."
end

function Source.results(data)
    if type(data.results) ~= "table" then return nil, "Ultimate Guitar returned an unfamiliar results page." end
    local rows, seen = {}, {}
    for _, v in ipairs(data.results) do
        if type(v) == "table" then
            local url = Source.tabURL(v.tab_url)
            -- Some rows have a usable tab ID but no usable title slug.
            if not url and tostring(v.id):match("^%d+$") then
                url = Source.tabURL("/tab/" .. tostring(v.id))
            end
            local id = Source.tabId(url)
            local kind = v.type
            if not kind and url and url:match("/tab/%d+/?$") then kind = "Text tab" end
            if id and kinds[kind] and type(v.song_name) == "string" and not seen[id] then
                seen[id] = true
                rows[#rows+1] = {title=Html.text(v.song_name), artist=type(v.artist_name)=="string" and Html.text(v.artist_name) or "",
                    kind=kind, version=tonumber(v.version), url=url}
            end
        end
    end
    return rows
end

function Source.song(data, selected)
    local view = type(data.tab_view) == "table" and data.tab_view or {}
    local wiki = type(view.wiki_tab) == "table" and view.wiki_tab or {}
    if type(wiki.content) ~= "string" or not wiki.content:match("%S") then
        return nil, "This arrangement has no public text score. Choose a Chords, Tabs, Bass, or Ukulele version."
    end
    if #wiki.content > 256*1024 then return nil, "This arrangement is too large for the tablet reader." end
    local song = {}
    for k,v in pairs(selected) do song[k]=v end
    local tab = type(data.tab)=="table" and data.tab or {}
    song.version = tonumber(tab.version) or song.version
    song.title = type(tab.song_name)=="string" and Html.text(tab.song_name) or song.title
    if song.title=="Ultimate Guitar arrangement" and type(tab.page_title)=="string" then song.title=Html.text(tab.page_title) end
    song.artist = type(tab.artist_name)=="string" and Html.text(tab.artist_name) or song.artist
    if type(view.contributors) == "table" and type(view.contributors[1]) == "table" then
        local name = view.contributors[1].username
        if type(name) == "string" then song.credit = Html.text(name) end
    end
    local meta = type(view.meta) == "table" and view.meta or {}
    if type(meta.capo)=="number" or type(meta.capo)=="string" then song.capo = Html.text(tostring(meta.capo)) end
    if type(meta.tuning)=="table" and type(meta.tuning.value)=="string" then song.tuning=Html.text(meta.tuning.value) end
    song.body = Html.text(wiki.content)
    song.text_format = "plain-v1"
    return song
end

-- KOReader loads this module from the plugin directory, which may contain spaces.
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local function shellQuote(value)
    return "'" .. value:gsub("'", "'\\''") .. "'"
end

local curlErrors = {
    [1]="This curl build cannot use the requested protocol.",
    [2]="curl could not initialize. Check the installed curl build.",
    [5]="The tablet could not resolve its proxy server.",
    [6]="The tablet could not resolve Ultimate Guitar. Check Wi-Fi and DNS.",
    [7]="The tablet could not connect to Ultimate Guitar. Check Wi-Fi.",
    [28]="The request timed out. Check Wi-Fi and try again.",
    [35]="The TLS handshake failed. Check the tablet clock and curl installation.",
    [60]="Certificate verification failed. Check the tablet clock and CA certificates.",
    [63]="This page exceeds Songbook's download limit.",
    [77]="curl could not read its CA certificate bundle.",
}

function Source.fetch(url)
    if type(url) ~= "string" or not (Source.tabURL(url) == url or url:match("^https://www%.ultimate%-guitar%.com/search%.php%?search_type=title&value=[%w_.~%%-]+&page=%d+$")) then
        return nil, "Invalid Ultimate Guitar address."
    end
    local helper = shellQuote(directory .. "sb_curl.sh")
    local pipe = io.popen("/bin/sh " .. helper .. " fetch " .. shellQuote(url), "r")
    if not pipe then return nil, "Could not start the Songbook network helper." end
    local limit = 6291456 + 64
    local raw = pipe:read(limit) or ""
    pipe:close()
    if raw == "SONGBOOK_NO_CURL\n" then
        return nil, "KOReader could not run an HTTPS-capable curl. In your tablet SSH shell run command -v curl, then update Songbook with --curl-path and that absolute path."
    end
    if #raw == limit then return nil, curlErrors[63] end
    local reply, code = raw:match("^(.*)\nSONGBOOK_EXIT (%d+)\n$")
    if not reply then return nil, "The Songbook network helper did not finish. Reapply the update and restart KOReader." end
    if code ~= "0" then
        return nil, "curl error " .. code .. ". " .. (curlErrors[tonumber(code)] or "The HTTPS request failed.")
    end
    local body, status = reply:match("^(.*)\n(%d%d%d)$")
    if not status then return nil, "curl returned no HTTP status." end
    if status ~= "200" then return nil, "Ultimate Guitar returned HTTP "..status..". Try again later or use a local text arrangement." end
    return body
end

-- Inspect the PID before starting the job so the launcher's environment is
-- never changed in the process that owns the framebuffer.
function Source.processId()
    local ffi = require("ffi")
    ffi.cdef[[int getpid(void); int unsetenv(const char *name);]]
    return ffi.C.getpid()
end

function Source.fetchInWorker(url, ownerPid)
    local ffi = require("ffi")
    if ffi.C.getpid() == ownerPid then
        return nil, "KOReader could not start a background download. Try the search again."
    end
    -- Clear inherited display shims before even the first shell in io.popen.
    -- The helper still tries the configured curl with either library path.
    if os.getenv("LD_PRELOAD") and ffi.C.unsetenv("LD_PRELOAD") ~= 0 then
        return nil, "Could not prepare the background download."
    end
    return Source.fetch(url)
end

return Source
