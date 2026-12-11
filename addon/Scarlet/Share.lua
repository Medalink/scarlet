local _, ns = ...
local C_Timer = ns.Timer

local ci = _G.C_ChatInfo
if not ci or not ci.SendAddonMessage or not ci.RegisterAddonMessagePrefix then return end

local floor, type, pcall, pairs = math.floor, type, pcall, pairs
local remove, wipe, concat = table.remove, wipe, table.concat
local GetTime = GetTime
local Emit, Plain = ns.Emit, ns.Plain

local PREFIX = "Scarlet"
local VERSION = "1"
local QUEUE_MAX = 40
local STALE = 300
local PACE = 1
local RETRY = 2
local PER_MINUTE = 20
local PER_SESSION = 1500
local MESSAGE_MAX = 255
local INSTANCE = LE_PARTY_CATEGORY_INSTANCE
local GROUP_CHANNELS = { PARTY = true, RAID = true, INSTANCE_CHAT = true }

local frame = CreateFrame("Frame")
local H = {}

local function Str(v)
    if Plain(v) and type(v) == "string" and v ~= "" then return v end
end

local function Yes(v)
    return Plain(v) and v == true
end

local Share = {}
ns.Share = Share
local KINDS = {}

--- Registers a message kind. spec holds n (fields after the version and kind), on(opt) (true while the kind goes to the
--- group), guild(opt) (true while it also goes to the guild; absent for group-only kinds), parse(fields) (the
--- message's values in a table, or nil when a field has the wrong shape; fields[3] is the first) and apply(who, parsed).
function Share.Kind(kind, spec)
    KINDS[kind] = spec
end

local function Channel()
    if INSTANCE and Yes(IsInGroup(INSTANCE)) then return "INSTANCE_CHAT" end
    if Yes(IsInRaid()) then return "RAID" end
    if Yes(IsInGroup()) then return "PARTY" end
end

local function ToGuild(spec, opt)
    return spec.guild ~= nil and spec.guild(opt) and Yes(IsInGuild())
end

local function Locked()
    if InCombatLockdown() then return true end
    if type(ci.InChatMessagingLockdown) == "function" then
        local ok, active = pcall(ci.InChatMessagingLockdown)
        if ok and Yes(active) then return true end
    end
    return false
end

local queue = {}
local draining = false
local Restart

local function Route(entry)
    local opt = ns.opt
    local spec = KINDS[entry.kind]
    if not spec or not opt or opt.paused then return end
    if entry.guild then
        if ToGuild(spec, opt) then return "GUILD" end
    elseif spec.on(opt) then
        return Channel()
    end
end

local function Drain()
    draining = false
    local now = GetTime()
    local entry, channel
    while queue[1] do
        local first = queue[1]
        channel = now - first.at <= STALE and Route(first) or nil
        if channel then
            entry = first
            break
        end
        remove(queue, 1)
    end
    if not entry then return end
    if Locked() then
        if InCombatLockdown() then ns.Defer("Share", Restart) end
        return
    end
    local message = VERSION .. ";" .. entry.kind .. ";" .. entry.body
    if entry.late then message = message .. ";" .. floor(now - entry.at) end
    if #message > MESSAGE_MAX then
        remove(queue, 1)
    else
        local ok, result = pcall(ci.SendAddonMessage, PREFIX, message, channel)
        if ok and (result == true or result == 0) then
            remove(queue, 1)
        elseif ok and (result == 3 or result == 8 or result == 11) then
            draining = true
            C_Timer.After(RETRY, Drain)
            return
        else
            remove(queue, 1)
        end
    end
    if #queue > 0 then
        draining = true
        C_Timer.After(PACE, Drain)
    end
end

local function Push(kind, body, late, guild)
    queue[#queue + 1] = { kind = kind, body = body, late = late, guild = guild, at = GetTime() }
    while #queue > QUEUE_MAX do remove(queue, 1) end
end

--- Queues one message: fields are strings. late adds the whole seconds the message waited as a last field. It goes to
--- the group while the kind is on, and to the guild too when the kind allows it and its guild setting is on.
function Share.Send(kind, fields, late)
    local spec, opt = KINDS[kind], ns.opt
    if not spec or not opt or opt.paused then return end
    local body = concat(fields, ";")
    local queued = false
    if spec.on(opt) and Channel() then
        Push(kind, body, late, false)
        queued = true
    end
    if ToGuild(spec, opt) then
        Push(kind, body, late, true)
        queued = true
    end
    if queued and not draining then
        draining = true
        Drain()
    end
end

function ns.ShareLoot(guid, slots, items, again)
    Share.Send("L", { guid, slots, items, again }, true)
end

local listening = false
local prefixRegistered = false

local function Wanted()
    local opt = ns.opt
    if not opt or opt.paused then return false end
    local grouped = Channel() ~= nil
    for _, spec in pairs(KINDS) do
        if (grouped and spec.on(opt)) or ToGuild(spec, opt) then return true end
    end
    return false
end

function ns.ShareApply()
    local want = Wanted()
    if want and not prefixRegistered then
        prefixRegistered = true
        pcall(ci.RegisterAddonMessagePrefix, PREFIX)
    end
    if want ~= listening then
        listening = want
        if want then
            frame:RegisterEvent("CHAT_MSG_ADDON")
        else
            frame:UnregisterEvent("CHAT_MSG_ADDON")
        end
    end
    if not want then wipe(queue) end
    if ns.Squad then ns.Squad.Join() end
end

local windows = {}
local accepted = 0

local function Rate(who, now)
    if accepted >= PER_SESSION then return false end
    local w = windows[who]
    if not w or now - w.at >= 60 then
        w = { at = now, count = 0 }
        windows[who] = w
    end
    if w.count >= PER_MINUTE then return false end
    w.count = w.count + 1
    accepted = accepted + 1
    return true
end

local function Short(sender)
    if type(Ambiguate) == "function" then
        local ok, name = pcall(Ambiguate, sender, "none")
        if ok and Str(name) then return name end
    end
    return sender
end

local function GuildKey(sender)
    local name = Short(sender):gsub("%s+", "-")
    return name:match("^([^-]+%-[^-]+)%-.+$") or name
end

local function IsMe(sender)
    return sender == ns.charKey or GuildKey(sender) == ns.charKey or Short(sender) == UnitName("player")
end

local function Split(text)
    local fields, n = {}, 0
    for field in (text .. ";"):gmatch("(.-);") do
        n = n + 1
        if n > 8 then return end
        fields[n] = field
    end
    return fields, n
end

function H.CHAT_MSG_ADDON(prefix, text, channel, sender)
    if Str(prefix) ~= PREFIX then return end
    local opt = ns.opt
    if not opt or opt.paused then return end
    channel = Str(channel)
    local guild = channel == "GUILD"
    if not channel or not (guild or GROUP_CHANNELS[channel]) then return end
    if not Str(text) or #text > MESSAGE_MAX or not Str(sender) then return end
    local fields, n = Split(text)
    if not fields or fields[1] ~= VERSION then return end
    local spec = KINDS[fields[2]]
    if not spec or n ~= spec.n + 2 then return end
    local who
    if guild then
        if not ToGuild(spec, opt) or IsMe(sender) then return end
        who = ns.SenderKey(sender) or GuildKey(sender)
    else
        if not spec.on(opt) then return end
        who = ns.SenderKey(sender)
    end
    if not who then return end
    local parsed = spec.parse(fields)
    if not parsed or not Rate(who, GetTime()) then return end
    spec.apply(who, parsed)
end

local FAMILIES = { Creature = "c", Vehicle = "c", GameObject = "g" }

Share.Kind("L", {
    n = 5,
    on = function(opt) return opt.shareLoot ~= false end,
    parse = function(fields)
        local guid = fields[3]
        if #guid > 80 then return end
        local family, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)%-%x+$")
        local kind = family and FAMILIES[family]
        if not kind or not fields[4]:match("^%d%d?%d?$") then return end
        if not fields[5]:match("^[%dxmc,]*$") then return end
        if not fields[6]:match("^[01]$") or not fields[7]:match("^%d%d?%d?$") then return end
        return { guid = guid, kind = kind, id = id, slots = tonumber(fields[4]), items = fields[5],
            again = fields[6] == "1", late = tonumber(fields[7]) }
    end,
    apply = function(who, p)
        local seen = ns.LootRead(p.guid)
        Emit("LW", who, p.kind, p.id, p.slots, p.items, (p.again or seen == 1) and 1 or 0, p.late, ns.CorpseKey(p.guid))
    end,
})

function Restart()
    if #queue > 0 and not draining then
        draining = true
        Drain()
    end
end

function H.ADDON_RESTRICTION_STATE_CHANGED() Restart() end
function H.GROUP_ROSTER_UPDATE() ns.ShareApply() end
function H.PLAYER_GUILD_UPDATE() ns.ShareApply() end
function H.PLAYER_ENTERING_WORLD() ns.ShareApply() end

ns.Listen(frame, H, "Share", { CHAT_MSG_ADDON = true })
