local _, ns = ...

local type, pcall, xpcall, tostring, ipairs = type, pcall, xpcall, tostring, ipairs
local find, match, gsub, sub, gmatch = string.find, string.match, string.gsub, string.sub, string.gmatch
local concat = table.concat
local issecretvalue = issecretvalue or function(_) return false end

local MAX_SIGNATURES, MAX_BUFFERED = 30, 30
local MAX_MESSAGE, MAX_FRAMES, STACK_LINES = 240, 8, 30
local ADDRESS_KINDS = { "table", "function", "userdata", "thread", "cdata" }

local counts, signatures = {}, 0
local pending, pendingN = {}, 0
local entered, busy = false, false
local previous

local function IsPowerOfTwo(n)
    while n > 1 and n % 2 == 0 do n = n / 2 end
    return n == 1
end

local function Located(text)
    local file, line = match(text, "AddOns[\\/]Scarlet[\\/]([%w_]+)%.lua\"?%]?:(%d+)")
    if file and file ~= "Errors" then return file .. ".lua:" .. line end
end

local function FrameOf(line)
    local cut = find(line, ": in ", 1, true)
    return Located(cut and sub(line, 1, cut - 1) or line)
end

local function OwnFile(path)
    return find(path, "AddOns[\\/]Scarlet[\\/]") ~= nil and not find(path, "[\\/]Errors%.lua")
end

local function ScarletRaised(message, stack)
    if type(message) == "string" and not issecretvalue(message) then
        local head = gsub(message, "^%[string \"@?", "")
        local path = match(head, "^([^\"%]:]+%.lua)[\"%]]*:%d+:")
        if path then return OwnFile(path) end
    end
    if type(stack) ~= "string" or issecretvalue(stack) then return false end
    for line in gmatch(stack, "[^\n]+") do
        local path = match(line, "([^\"%[%]:]+%.lua)")
        if path and not find(path, "[\\/]Errors%.lua") then return OwnFile(path) end
    end
    return false
end

local function Frames(stack)
    local out, n = {}, 0
    if type(stack) ~= "string" or issecretvalue(stack) then return out, 0 end
    for line in gmatch(stack, "[^\n]+") do
        local frame = FrameOf(line)
        if frame then
            n = n + 1
            out[n] = frame
            if n >= MAX_FRAMES then break end
        end
    end
    return out, n
end

local function Clean(message)
    local text = type(message) == "string" and message or tostring(message)
    text = gsub(text, "%[string \"@?([^\"]*)\"%]", "%1")
    text = gsub(text, "[%.%w_%-\\/]*[\\/]([%w_%-]+%.lua)", "%1")
    for _, kind in ipairs(ADDRESS_KINDS) do
        text = gsub(text, kind .. ": 0x%x+", "")
        text = gsub(text, kind .. ": %x%x%x%x%x%x%x%x+", "")
        text = gsub(text, kind .. ": builtin#%d+", "")
    end
    text = gsub(text, "0x%x+", "")
    text = gsub(text, "[\t\r\n]", " ")
    if #text > MAX_MESSAGE then
        text = gsub(sub(text, 1, MAX_MESSAGE), "[\192-\255][\128-\191]*$", "")
    end
    return text
end

local function Ready()
    return entered and ns.db ~= nil and ns.session ~= nil
end

local function Flush()
    if pendingN == 0 or not Ready() then return end
    local lines, n = pending, pendingN
    pending, pendingN = {}, 0
    for i = 1, n do
        local l = lines[i]
        ns.Emit("ER", l[1], l[2], l[3], l[4], l[5])
    end
end

local function Send(kind, where, count, message, stack)
    if Ready() then
        Flush()
        ns.Emit("ER", kind, where, count, message, stack)
    elseif pendingN < MAX_BUFFERED then
        pendingN = pendingN + 1
        pending[pendingN] = { kind, where, count, message, stack }
    end
end

local function Note(kind, message, stack)
    local frames, n = Frames(stack)
    local where = frames[1]
    if kind == "e" then
        where = where or (type(message) == "string" and not issecretvalue(message) and Located(message)) or nil
        if not where then return end
    end
    local text = Clean(message)
    local signature = kind .. "\t" .. (where or "?") .. "\t" .. text
    local count = counts[signature]
    if not count then
        if signatures >= MAX_SIGNATURES then return end
        signatures, count = signatures + 1, 0
    end
    count = count + 1
    counts[signature] = count
    if IsPowerOfTwo(count) then Send(kind, where or "?", count, text, concat(frames, "<", 1, n)) end
end

local fromGrabber = false

local function Capture(message)
    if fromGrabber then return end
    local stack = debugstack(1, STACK_LINES, 0)
    if ScarletRaised(message, stack) then Note("e", message, stack) end
end

local function Grabbed(_, id)
    if busy then return end
    busy = true
    pcall(function()
        local found = _G.BugGrabber:GetErrorByID(id)
        if type(found) == "table" and ScarletRaised(found.message, found.stack) then
            Note("e", found.message, found.stack)
        end
    end)
    busy = false
end

local function Handler(message, ...)
    if not busy then
        busy = true
        pcall(Capture, message)
        busy = false
    end
    if previous then return previous(message, ...) end
end

--- Writes an ER line for a blocked (`b`) or forbidden (`f`) call of Scarlet's own: message is the function name and
--- stack the text of debugstack() taken where the client reported it.
function ns.RecordError(kind, message, stack)
    if busy then return end
    busy = true
    pcall(Note, kind, message, stack)
    busy = false
end

local installed = false
if type(seterrorhandler) == "function" and type(geterrorhandler) == "function" then
    previous = geterrorhandler()
    seterrorhandler(Handler)
    installed = geterrorhandler() == Handler
end

local function Echo(...) return ... end
---@diagnostic disable-next-line: redundant-parameter
local _, a, b = xpcall(Echo, function() end, 1, 2)
local forwards = a == 1 and b == 2

--- True when another addon blocked seterrorhandler: Handler is not the client's handler, so the files that
--- dispatch Scarlet's code run it under xpcall with ns.Report as the message handler. False when xpcall does not
--- pass arguments on, so dispatch stays plain and those errors go to the client's handler unrecorded.
ns.Guarded = not installed and forwards

--- Records an error that was caught or came from a coroutine, then hands it to the previous handler.
ns.Report = Handler

--- Where an error-collecting addon holds the error handler and announces each error it stores, Scarlet reads its own
--- errors from that announcement, the ones raised in click scripts and other callbacks the client runs outside
--- Scarlet's xpcall too. They are recorded from there alone, so one error is not recorded twice.
if ns.Guarded then
    local registry, grabber = _G.EventRegistry, _G.BugGrabber
    if type(registry) == "table" and type(grabber) == "table" and type(grabber.GetErrorByID) == "function" then
        fromGrabber = pcall(registry.RegisterCallback, registry, "BugGrabber.BugGrabbed", Grabbed, {})
    end
end

--- fn, or a function that runs fn under xpcall with ns.Report as its message handler when the error handler is blocked.
function ns.Guard(fn)
    if not ns.Guarded or type(fn) ~= "function" then return fn end
    return function(...)
        ---@diagnostic disable-next-line: redundant-parameter
        xpcall(fn, Handler, ...)
    end
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:SetScript("OnEvent", function()
    entered = true
    pcall(Flush)
end)
