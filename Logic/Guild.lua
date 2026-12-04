-- Logic/Guild.lua : guild registry (GM side: every addon player seen, persisted in db.guild) + offline XP / item queue.
-- Persistence: db.guild[name] = { seen, profileAt, sheet, profession, aspiration, inventory, equipment,
--   talents = { [class] = { ids } }, queue = { { id, kind = "xp"|"item", amount | item } } }
--   db.guildSeq (queue id counter) · db.guildDone[gm .. ":" .. id] (player side: queue ids already applied)
-- Wire (frozen): GB;profKey;profXp;aspiration  GI;zone;key;kind;slot;rarity;icon;s1;s2;s3;name;skillsText;skillIds;count
--                GT;classEnc;ids  GE   (player→GM profile)
--                GX;player;id;amount (GM→player)  GA;id (ack)  GN;id (inventory full)   (player→GM)
local ADB = ADB
local Net = ADB.Net
local floor, max = math.floor, math.max
local format = string.format
local Clamp, CleanName, Encode, Decode = ADB.Clamp, ADB.CleanName, ADB.Encode, ADB.Decode

local Guild = {}
ADB.Guild = Guild

local QUEUE_MAX, RESEND, BLOCK = 30, 30, 300
local tmp = {}                   -- [sender] = profile being received
local inflight, blocked = {}, {} -- [queueId] = GetTime() (runtime only)
local lastSig, lastGM

------------------------------------------------------------------------------
-- Data & validation
------------------------------------------------------------------------------
local function Sheet(s)
    s = type(s) == "table" and s or {}
    local xp = max(0, floor(tonumber(s.xp) or 0))
    local function Stat(k) return Clamp(floor(tonumber(s[k]) or 0), 0, ADB.MAX_FINAL_STAT) end
    return {
        rpName = CleanName(s.rpName or ""):sub(1, 40),
        race = ADB.RACE_BY_NAME[s.race] and s.race or "",
        class = ADB.CLASS_BY_NAME[s.class] and s.class or "",
        xp = xp,
        level = ADB.Stats.LevelForXP(xp),
        copper = Clamp(floor(tonumber(s.copper) or 0), 0, ADB.COPPER_MAX),
        strength = Stat("strength"),
        agility = Stat("agility"),
        intellect = Stat("intellect"),
        hp = max(0, floor(tonumber(s.hp) or 0)),
        mp = max(0, floor(tonumber(s.mp) or 0)),
        shield = Clamp(floor(tonumber(s.shield) or 0), 0, ADB.SHIELD_MAX),
    }
end

function Guild.NewEntry()
    return {
        seen = 0,
        profileAt = 0,
        sheet = Sheet(),
        aspiration = 0,
        inventory = {},
        equipment = {},
        talents = {},
        queue = {}
    }
end

local function Queue(q)
    local out = {}
    for _, x in ipairs(type(q) == "table" and q or {}) do
        if type(x) == "table" and type(x.id) == "string" and #x.id <= 24 and #out < QUEUE_MAX then
            if x.kind == "xp" then
                local a = Clamp(floor(tonumber(x.amount) or 0), -ADB.XP_SEND_MAX, ADB.XP_SEND_MAX)
                if a ~= 0 then out[#out + 1] = { id = x.id, kind = "xp", amount = a } end
            elseif x.kind == "item" then
                local it = ADB.Items.Validate(x.item)
                if it then out[#out + 1] = { id = x.id, kind = "item", item = it } end
            elseif x.kind == "asp" then
                local a = Clamp(floor(tonumber(x.amount) or 0), 1, 99)
                out[#out + 1] = { id = x.id, kind = "asp", amount = a }
            end
        end
    end
    return out
end

local function ValidateEntry(e)
    local g = Guild.NewEntry()
    g.seen = max(0, floor(tonumber(e.seen) or 0))
    g.profileAt = max(0, floor(tonumber(e.profileAt) or 0))
    g.sheet = Sheet(e.sheet)
    local p = e.profession
    if type(p) == "table" and ADB.PROFESSION_BY_KEY[p.key] then
        g.profession = { key = p.key, xp = Clamp(floor(tonumber(p.xp) or 0), 0, ADB.PROF_XP[ADB.PROF_MAX_LEVEL]) }
    end
    g.aspiration = max(0, floor(tonumber(e.aspiration) or 0))
    if type(e.inventory) == "table" then
        for i = 1, ADB.INV_SLOTS do g.inventory[i] = ADB.Items.Validate(e.inventory[i]) or nil end
    end
    if type(e.equipment) == "table" then
        for _, s in ipairs(ADB.EQUIP_SLOTS) do
            local it = ADB.Items.Validate(e.equipment[s.key])
            if it and it.kind == "equip" and it.slot == s.key then g.equipment[s.key] = it end
        end
    end
    if type(e.talents) == "table" then
        for class, ids in pairs(e.talents) do
            if ADB.CLASS_BY_NAME[class] and type(ids) == "table" then
                local l = {}
                for _, id in ipairs(ids) do
                    if tonumber(id) and #l < 60 then l[#l + 1] = floor(id) end
                end
                if #l > 0 then g.talents[class] = l end
            end
        end
    end
    g.queue = Queue(e.queue)
    return g
end

-- Called from ADB.InitDB (ADDON_LOADED).
function Guild.InitDB(db)
    local out = {}
    if type(db.guild) == "table" then
        for name, e in pairs(db.guild) do
            local n = type(name) == "string" and CleanName(name):sub(1, 30) or ""
            if n ~= "" and type(e) == "table" then out[n] = ValidateEntry(e) end
        end
    end
    db.guild = out
    db.guildSeq = max(0, floor(tonumber(db.guildSeq) or 0))
    local done, n = {}, 0
    if type(db.guildDone) == "table" then
        for k, v in pairs(db.guildDone) do
            if type(k) == "string" and v == true and #k <= 60 and n < 200 then
                done[k] = true
                n = n + 1
            end
        end
    end
    db.guildDone = done
end

function Guild.Get(name, create)
    local G = ADB.db and ADB.db.guild
    if not (G and name) then return nil end
    if not G[name] and create then G[name] = Guild.NewEntry() end
    return G[name]
end

function Guild.Forget(name)
    if not ADB.IsGM() or not Guild.Get(name) then return end
    ADB.db.guild[name] = nil
    if ADB.GuildUI then
        ADB.GuildUI.Refresh()
        ADB.GuildUI.RefreshDetail()
    end
end

-- Connected group member with the addon (the only ones that can receive immediately).
function Guild.IsOnline(name)
    if not (name and ADB.roster[name]) then return false end
    for _, u in ipairs(ADB.Group.ListUnits()) do
        if UnitName(u) == name then return UnitIsConnected(u) and true or false end
    end
    return false
end

function Guild.List()
    local res = {}
    for name, g in pairs(ADB.db.guild) do res[#res + 1] = { name = name, g = g, online = Guild.IsOnline(name) } end
    table.sort(res, function(a, b) return a.name:lower() < b.name:lower() end)
    return res
end

function Guild.QueueText(e)
    if e.kind == "xp" then return format("%+d XP", e.amount) end
    if e.kind == "asp" then return format("+%d Aspiration", e.amount) end
    return ADB.Items.ColoredName(e.item)
end

------------------------------------------------------------------------------
-- GM : registry capture (sheet from the live roster, profile from GB..GE)
------------------------------------------------------------------------------
function Guild.Touch()
    if not (ADB.db and ADB.IsGM()) then return end
    for name, r in pairs(ADB.roster) do
        if not ADB.IsGMName(name) and Guild.IsOnline(name) then
            local g = Guild.Get(name, true)
            g.seen = time()
            g.sheet = Sheet({
                rpName = r.rpName,
                race = r.race ~= "" and r.race or g.sheet.race,
                class = r.class ~= "" and r.class or g.sheet.class,
                xp = r.xp,
                copper = r.copper,
                strength = r.strength,
                agility = r.agility,
                intellect = r.intellect,
                hp = r.hp,
                mp = r.mp,
                shield = r.shield,
            })
        end
    end
    if ADB.GuildUI then ADB.GuildUI.Refresh() end
end

local function GmReceive(sender, message, cmd)
    if not (ADB.IsGM() and ADB.db and ADB.Group.GetNames()[sender] and not ADB.IsGMName(sender)) then return end
    local p = Net.Split(message)
    if cmd == "GB" then
        local key = p[2] or ""
        tmp[sender] = {
            prof = ADB.PROFESSION_BY_KEY[key] and
                { key = key, xp = Clamp(floor(tonumber(p[3]) or 0), 0, ADB.PROF_XP[ADB.PROF_MAX_LEVEL]) } or nil,
            asp = max(0, floor(tonumber(p[4]) or 0)),
            inv = {},
            eq = {},
            talents = {},
        }
        return
    end
    local t = tmp[sender]
    if not t then return end
    if cmd == "GI" then
        local it = ADB.Items.Validate({
            kind = p[4],
            slot = p[5],
            rarity = tonumber(p[6]),
            icon = p[7],
            stats = { tonumber(p[8]), tonumber(p[9]), tonumber(p[10]) },
            name = Decode(p[11] or ""),
            skillsText = Decode(p[12] or ""),
            skillIds = p[13],
            count = tonumber(p[14]),
            itemLevel = tonumber(p[15]),
            origin = Decode(p[16] or ""),
        })
        if not it then return end
        if p[2] == "inv" then
            local k = tonumber(p[3])
            if k and k >= 1 and k <= ADB.INV_SLOTS then t.inv[floor(k)] = it end
        elseif ADB.SLOT_LABEL[p[3] or ""] then
            t.eq[p[3]] = it
        end
    elseif cmd == "GT" then
        local class = Decode(p[2] or "")
        if not ADB.CLASS_BY_NAME[class] then return end
        local l = t.talents[class] or {}
        for w in (p[3] or ""):gmatch("%d+") do
            if #l < 60 then l[#l + 1] = floor(tonumber(w)) end
        end
        t.talents[class] = l
    elseif cmd == "GE" then
        local g = Guild.Get(sender, true)
        g.profession, g.aspiration, g.inventory, g.equipment, g.talents = t.prof, t.asp, t.inv, t.eq, t.talents
        g.profileAt, g.seen = time(), time()
        tmp[sender] = nil
        Guild.Touch()
        Guild.Flush(sender)
        if ADB.GuildUI then ADB.GuildUI.RefreshDetail() end
    end
end
Net.RegisterMany({ "GB", "GI", "GT", "GE" }, GmReceive)

------------------------------------------------------------------------------
-- Player : profile push to the GM
------------------------------------------------------------------------------
local function Profile()
    local db = ADB.db
    local p = db.profession
    local msgs = { format("GB;%s;%d;%d", p and p.key or "", p and p.xp or 0, db.aspirationPoints or 0) }
    local function Item(zone, key, it)
        msgs[#msgs + 1] = format("GI;%s;%s;%s;%s;%d;%s;%d;%d;%d;%s;%s;%s;%d", zone, key, it.kind, it.slot or "",
            it.rarity or 1, it.icon or "", it.stats and it.stats[1] or 0, it.stats and it.stats[2] or 0,
            it.stats and it.stats[3] or 0, Encode(it.name or ""), Encode(it.skillsText or ""),
            table.concat(it.skillIds or {}, ","), it.count or 1) .. ADB.Items.WireTail(it)
    end
    for i = 1, ADB.INV_SLOTS do if db.inventory[i] then Item("inv", i, db.inventory[i]) end end
    for _, s in ipairs(ADB.EQUIP_SLOTS) do
        if db.equipment[s.key] then Item("eq", s.key, db.equipment[s.key]) end
    end
    local classes = {}
    for class in pairs(db.talents.learned) do classes[#classes + 1] = class end
    table.sort(classes)
    for _, class in ipairs(classes) do
        local ids = {}
        for id, v in pairs(db.talents.learned[class]) do if v then ids[#ids + 1] = id end end
        table.sort(ids)
        for i = 1, #ids, 20 do
            msgs[#msgs + 1] = format("GT;%s;%s", Encode(class), table.concat(ids, ",", i, math.min(i + 19, #ids)))
        end
    end
    return msgs
end

function Guild.Push(force)
    if not ADB.db or ADB.altContext or ADB.IsGM() or not IsInGroup() then return end
    local gm = ADB.Group.GetGMName()
    if not gm then
        lastGM = nil
        return
    end
    local msgs = Profile()
    local sig = table.concat(msgs, "|")
    if not force and gm == lastGM and sig == lastSig then return end
    lastGM, lastSig = gm, sig
    for _, m in ipairs(msgs) do Net.Enqueue(m) end
    Net.Enqueue("GE")
end

hooksecurefunc(ADB.Sync, "SendState", function() Guild.Push() end)

------------------------------------------------------------------------------
-- GM : offline queue (XP / items)
------------------------------------------------------------------------------
local function NewId()
    local db = ADB.db
    db.guildSeq = (db.guildSeq or 0) + 1
    return format("%d-%d", time(), db.guildSeq)
end

-- XP entries not yet sent are merged ("cumulated XP").
function Guild.QueueXp(name, amount)
    local g = Guild.Get(name)
    if not g then return false end
    for i, e in ipairs(g.queue) do
        if e.kind == "xp" and not inflight[e.id] then
            e.amount = Clamp(e.amount + amount, -ADB.XP_SEND_MAX, ADB.XP_SEND_MAX)
            if e.amount == 0 then tremove(g.queue, i) end
            return true
        end
    end
    if #g.queue >= QUEUE_MAX then return false end
    g.queue[#g.queue + 1] = { id = NewId(), kind = "xp", amount = amount }
    return true
end

function Guild.QueueItem(name, item)
    local g = Guild.Get(name)
    if not g or #g.queue >= QUEUE_MAX then return false end
    g.queue[#g.queue + 1] = { id = NewId(), kind = "item", item = CopyTable(item) }
    return true
end

function Guild.QueueAsp(name)
    local g = Guild.Get(name)
    if not g then return false end
    for _, e in ipairs(g.queue) do
        if e.kind == "asp" and not inflight[e.id] then
            e.amount = math.min(99, e.amount + 1)
            return true
        end
    end
    if #g.queue >= QUEUE_MAX then return false end
    g.queue[#g.queue + 1] = { id = NewId(), kind = "asp", amount = 1 }
    return true
end

function Guild.GiveAspiration(names)
    if not ADB.IsGM() then return end
    local now, queued = 0, 0
    for _, name in ipairs(names) do
        if Guild.IsOnline(name) then
            Net.Send("AP;" .. name)
            now = now + 1
        elseif Guild.QueueAsp(name) then
            queued = queued + 1
        end
    end
    ADB.Print(format("+1 point d'aspiration : %d joueur(s) servi(s) immédiatement, %d en attente.", now, queued))
    if ADB.GuildUI then ADB.GuildUI.Refresh() end
end

function Guild.GiveXp(names, amount)
    if not ADB.IsGM() then return end
    amount = Clamp(floor(tonumber(amount) or 0), -ADB.XP_SEND_MAX, ADB.XP_SEND_MAX)
    if amount == 0 then
        ADB.Print(format("Montant d'XP invalide (1 à %d).", ADB.XP_SEND_MAX))
        return
    end
    local now, queued = 0, 0
    for _, name in ipairs(names) do
        if Guild.IsOnline(name) then
            Net.Send(format("XP;%s;%d", name, amount))
            now = now + 1
        elseif Guild.QueueXp(name, amount) then
            queued = queued + 1
        end
    end
    ADB.Print(format("%+d XP : %d joueur(s) servi(s) immédiatement, %d en attente de connexion.", amount, now, queued))
    if ADB.GuildUI then ADB.GuildUI.Refresh() end
end

-- Sends the pending entries of an online player (re-sent every RESEND s until acknowledged).
function Guild.Flush(name)
    if not ADB.IsGM() then return end
    local g = Guild.Get(name)
    if not (g and #g.queue > 0 and Guild.IsOnline(name)) then return end
    local now = GetTime()
    for _, e in ipairs(g.queue) do
        if (inflight[e.id] or -999) + RESEND < now and (blocked[e.id] or 0) < now then
            inflight[e.id] = now
            if e.kind == "xp" then
                Net.Enqueue(format("GX;%s;%s;%d", name, e.id, e.amount))
            elseif e.kind == "asp" then
                Net.Enqueue(format("GX;%s;%s;%d;a", name, e.id, e.amount))
            else
                ADB.Gifts.Send(name, e.item, e.id)
            end
        end
    end
end

function Guild.Tick()
    if not (ADB.db and ADB.IsGM() and IsInGroup()) then return end
    Guild.Touch()
    for name in pairs(ADB.db.guild) do Guild.Flush(name) end
end

Net.Register("GA", function(sender, message)
    if not (ADB.IsGM() and ADB.roster[sender]) then return end
    local id, g = Net.Split(message)[2], Guild.Get(sender)
    if not (id and g) then return end
    for i, e in ipairs(g.queue) do
        if e.id == id then
            tremove(g.queue, i)
            inflight[id], blocked[id] = nil, nil
            ADB.Print(format("%s a reçu l'envoi différé : %s.", ADB.Stats.DisplayName(sender), Guild.QueueText(e)))
            break
        end
    end
    if ADB.GuildUI then ADB.GuildUI.Refresh() end
end)

Net.Register("GN", function(sender, message)
    if not (ADB.IsGM() and ADB.roster[sender]) then return end
    local id = Net.Split(message)[2]
    if id then
        blocked[id] = GetTime() + BLOCK
        inflight[id] = nil
    end
    ADB.Print(format("Inventaire de %s plein : l'objet reste en attente.", ADB.Stats.DisplayName(sender)))
end)

------------------------------------------------------------------------------
-- Player : delivery of queued entries
------------------------------------------------------------------------------
function Guild.IsDone(gm, id) return ADB.db.guildDone[gm .. ":" .. id] == true end

function Guild.MarkDone(gm, id)
    local d, n = ADB.db.guildDone, 0
    for _ in pairs(d) do n = n + 1 end
    if n >= 200 then wipe(d) end
    d[gm .. ":" .. id] = true
end

Net.Register("GX", function(sender, message)
    local p = Net.Split(message)
    local amount = tonumber(p[4])
    if p[2] ~= ADB.playerName or not p[3] or not amount or ADB.IsGM() or not ADB.db
        or not ADB.IsGMName(sender) then
        return
    end
    if not Guild.IsDone(sender, p[3]) then
        Guild.MarkDone(sender, p[3])
        if p[5] == "a" then
            ADB.db.aspirationPoints = (ADB.db.aspirationPoints or 0) + Clamp(floor(amount), 1, 99)
            ADB.Print(format("Vous gagnez un point d'aspiration (total : %d).", ADB.db.aspirationPoints))
            ADB.Sync.AfterLocalChange()
        else
            ADB.Stats.ReceiveXP(amount)
        end
    end
    Net.Send("GA;" .. p[3])
end)

------------------------------------------------------------------------------
-- Ticker: GM = capture + flush · player = periodic profile refresh (forced every 5 min)
------------------------------------------------------------------------------
local ticks = 0
C_Timer.NewTicker(15, function()
    if not ADB.db or not ADB.playerName then return end
    ticks = ticks + 1
    if ADB.IsGM() then Guild.Tick() else Guild.Push(ticks % 20 == 0) end
end)
