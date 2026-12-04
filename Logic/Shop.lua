-- Logic/Shop.lua : magasins (MJ : registre db.shops, diffusion au groupe ; le stock est arbitré par le MJ).
-- Wire (frozen): SHO;id;nameEnc;n  SHI;id;i;price;stock;left;kind;slot;rarity;icon;s1;s2;s3;nameEnc;ilvl
--   SHT;id;i;field;k;n;chunkEnc (field = sk|or|ds|id|tg)  SHE;id  SHS;id;i;left      (MJ → joueurs)
--   SHB;id;i (achat)  SHU;id;i (annulation)  (joueur → MJ)   SHR;player;id;i;ok;price (MJ → joueur)
local ADB = ADB
local Net = ADB.Net
local floor, min = math.floor, math.min
local format = string.format
local Clamp, CleanName, Encode, Decode = ADB.Clamp, ADB.CleanName, ADB.Encode, ADB.Decode

local Shop = {}
ADB.Shop = Shop
Shop.current = nil -- joueur : { id, name, entries = { { idx, item, price, stock, left } } }
ADB.openShopId = nil -- MJ : magasin actuellement ouvert
local recv, pending

------------------------------------------------------------------------------
-- Data (MJ)
------------------------------------------------------------------------------
local function ValidateEntry(e)
    if type(e) ~= "table" then return nil end
    local it = ADB.Items.Validate(e.item)
    if not it then return nil end
    local stock = Clamp(floor(tonumber(e.stock) or 0), 0, 99)
    return {
        item = it,
        price = Clamp(floor(tonumber(e.price) or 0), 0, ADB.COPPER_MAX),
        stock = stock,
        left = stock > 0 and Clamp(floor(tonumber(e.left) or stock), 0, stock) or 0,
    }
end

-- Called from ADB.InitDB.
function Shop.InitDB(db)
    local out, maxId = {}, 0
    for _, s in ipairs(type(db.shops) == "table" and db.shops or {}) do
        local id = type(s) == "table" and floor(tonumber(s.id) or 0) or 0
        if id >= 1 and #out < ADB.SHOP_MAX then
            local entries = {}
            for _, e in ipairs(type(s.entries) == "table" and s.entries or {}) do
                local v = ValidateEntry(e)
                if v and #entries < ADB.SHOP_MAX_ENTRIES then entries[#entries + 1] = v end
            end
            out[#out + 1] = { id = id, name = CleanName(s.name):sub(1, 40), entries = entries }
            maxId = math.max(maxId, id)
        end
    end
    db.shops = out
    db.nextShopId = math.max(maxId + 1, floor(tonumber(db.nextShopId) or 1))
end

function Shop.Get(id)
    for _, s in ipairs(ADB.db.shops) do
        if s.id == id then return s end
    end
end

function Shop.Create()
    if not ADB.IsGM() then return nil end
    local list = ADB.db.shops
    if #list >= ADB.SHOP_MAX then
        ADB.Print("Nombre maximum de magasins atteint.")
        return nil
    end
    local id = ADB.db.nextShopId
    ADB.db.nextShopId = id + 1
    local s = { id = id, name = "Magasin " .. id, entries = {} }
    list[#list + 1] = s
    return s
end

function Shop.Delete(id)
    if not ADB.IsGM() then return end
    for i, s in ipairs(ADB.db.shops) do
        if s.id == id then
            tremove(ADB.db.shops, i)
            if ADB.openShopId == id then ADB.openShopId = nil end
            return
        end
    end
end

function Shop.AddEntry(id, item)
    local s = ADB.IsGM() and Shop.Get(id)
    if not s then return false end
    if #s.entries >= ADB.SHOP_MAX_ENTRIES then
        ADB.Print("Maximum " .. ADB.SHOP_MAX_ENTRIES .. " articles par magasin.")
        return false
    end
    local e = ValidateEntry({ item = item, price = 100, stock = 0 })
    if not e then return false end
    s.entries[#s.entries + 1] = e
    return true
end

function Shop.RemoveEntry(id, idx)
    local s = ADB.IsGM() and Shop.Get(id)
    if s and idx and s.entries[idx] then tremove(s.entries, idx) end
end

------------------------------------------------------------------------------
-- Broadcast (MJ → joueurs)
------------------------------------------------------------------------------
local function SendText(sid, i, field, text)
    if not text or text == "" then return end
    local chunks = ADB.SplitUtf8(text, 60)
    for k = 1, math.min(#chunks, 16) do
        Net.Enqueue(format("SHT;%d;%d;%s;%d;%d;%s", sid, i, field, k, math.min(#chunks, 16), Encode(chunks[k])))
    end
end

local function SendEntry(sid, i, e)
    local it = e.item
    Net.Enqueue(format("SHI;%d;%d;%d;%d;%d;%s;%s;%d;%s;%d;%d;%d;%s;%d", sid, i, e.price, e.stock, e.left,
        it.kind, it.slot or "", it.rarity or 1, it.icon or "", it.stats and it.stats[1] or 0,
        it.stats and it.stats[2] or 0, it.stats and it.stats[3] or 0, Encode(it.name or ""), it.itemLevel or 0))
    SendText(sid, i, "sk", it.skillsText)
    SendText(sid, i, "or", it.origin)
    SendText(sid, i, "ds", it.desc)
    SendText(sid, i, "id", table.concat(it.skillIds or {}, ","))
    SendText(sid, i, "tg", table.concat(it.tags or {}, ","))
end

function Shop.Open(id)
    if not ADB.IsGM() then return end
    local s = Shop.Get(id)
    if not s then return end
    if not IsInGroup() then
        ADB.Print("Vous devez être en groupe pour ouvrir un magasin.")
        return
    end
    Net.Enqueue(format("SHO;%d;%s;%d", s.id, Encode(s.name), #s.entries))
    for i, e in ipairs(s.entries) do SendEntry(s.id, i, e) end
    Net.Enqueue(format("SHE;%d", s.id))
    ADB.openShopId = s.id
    ADB.Print(format("Magasin « %s » ouvert pour le groupe.", s.name))
end

------------------------------------------------------------------------------
-- Player side
------------------------------------------------------------------------------
function Shop.HasRoom(it)
    if ADB.CONSUMABLES[it.kind] then return ADB.Items.CanFit(it.kind, 1, {}) end
    for i = 1, ADB.INV_SLOTS do
        if not ADB.db.inventory[i] then return true end
    end
    return false
end

function Shop.Buy(idx)
    local s = Shop.current
    local e
    for _, x in ipairs(s and s.entries or {}) do
        if x.idx == idx then e = x end
    end
    if not e or ADB.IsGM() then return end
    if pending and GetTime() - pending.t < 5 then return end
    if e.stock > 0 and e.left <= 0 then
        ADB.Print("Cet article est épuisé.")
        return
    end
    if ADB.db.copper < e.price then
        ADB.Print("Fonds insuffisants.")
        return
    end
    if not Shop.HasRoom(e.item) then
        ADB.Print("Votre inventaire est plein !")
        return
    end
    if not IsInGroup() or not ADB.Group.GetGMName() then
        ADB.Print("Aucun MJ disponible.")
        return
    end
    pending = { sid = s.id, idx = idx, t = GetTime() }
    Net.Send(format("SHB;%d;%d", s.id, idx))
end

local function Complete(price)
    local p, s = pending, Shop.current
    pending = nil
    local e
    for _, x in ipairs(s and s.entries or {}) do
        if p and x.idx == p.idx then e = x end
    end
    if not e then return end
    price = Clamp(floor(price), 0, ADB.COPPER_MAX)
    if ADB.db.copper < price or ADB.Items.Add(CopyTable(e.item), 1) < 1 then
        Net.Send(format("SHU;%d;%d", s.id, p.idx)) -- libère l'unité réservée
        ADB.Print(ADB.db.copper < price and "Fonds insuffisants." or "Votre inventaire est plein !")
        return
    end
    ADB.Items.ChangeCopper(-price)
    ADB.Print(format("Vous achetez : %s pour %s.", ADB.Items.ColoredName(e.item), ADB.FormatMoney(price)))
    Net.GuildAnnounce(format("%s a acheté : %s pour %s.", ADB.Stats.DisplayName(ADB.playerName),
        (ADB.Items.Info(e.item)), ADB.FormatMoneyPlain(price)))
end

local function JoinText(i, field)
    local t = recv.text[i .. field]
    if not t then return "" end
    local s = {}
    for k = 1, t.n do s[k] = t[k] or "" end
    return table.concat(s)
end

local function Finish()
    local entries = {}
    for i = 1, recv.n do
        local r = recv.items[i]
        if r then
            local t = r.t
            t.skillsText, t.origin, t.desc = JoinText(i, "sk"), JoinText(i, "or"), JoinText(i, "ds")
            t.skillIds, t.tags = JoinText(i, "id"), JoinText(i, "tg")
            local it = ADB.Items.Validate(t)
            if it then
                local stock = Clamp(floor(tonumber(r.stock) or 0), 0, 99)
                entries[#entries + 1] = {
                    idx = i,
                    item = it,
                    price = Clamp(floor(tonumber(r.price) or 0), 0, ADB.COPPER_MAX),
                    stock = stock,
                    left = stock > 0 and Clamp(floor(tonumber(r.left) or 0), 0, stock) or 0,
                }
            end
        end
    end
    Shop.current = { id = recv.id, name = recv.name ~= "" and recv.name or "Magasin", entries = entries }
    recv, pending = nil, nil
    ADB.ShopUI.Show()
end

local function PlayerReceive(sender, message, cmd)
    if ADB.IsGM() or not ADB.IsGMName(sender) then return end
    local p = Net.Split(message)
    if cmd == "SHR" then
        local sid, idx = tonumber(p[3]), tonumber(p[4])
        if p[2] ~= ADB.playerName or not (pending and sid == pending.sid and idx == pending.idx) then return end
        if p[5] == "1" then
            Complete(tonumber(p[6]) or 0)
        else
            pending = nil
            ADB.Print("Achat impossible : article épuisé.")
        end
        return
    end
    local sid = tonumber(p[2])
    if not sid then return end
    sid = floor(sid)
    if cmd == "SHS" then
        local idx, left = tonumber(p[3]), tonumber(p[4])
        if Shop.current and Shop.current.id == sid and idx and left then
            for _, e in ipairs(Shop.current.entries) do
                if e.idx == floor(idx) then e.left = Clamp(floor(left), 0, 99) end
            end
            ADB.ShopUI.RefreshPlayer()
        end
        return
    end
    if cmd == "SHO" then
        local n = tonumber(p[4])
        if not (n and n >= 0 and n <= ADB.SHOP_MAX_ENTRIES) then return end
        recv = { id = sid, name = CleanName(Decode(p[3] or "")):sub(1, 40), n = floor(n), items = {}, text = {} }
        return
    end
    if not (recv and recv.id == sid) then return end
    if cmd == "SHI" then
        local i = tonumber(p[3])
        if not (i and i >= 1 and i <= recv.n) then return end
        recv.items[floor(i)] = {
            price = p[4], stock = p[5], left = p[6],
            t = {
                kind = p[7], slot = p[8], rarity = tonumber(p[9]), icon = p[10],
                stats = { tonumber(p[11]), tonumber(p[12]), tonumber(p[13]) },
                name = Decode(p[14] or ""), itemLevel = tonumber(p[15]),
            },
        }
    elseif cmd == "SHT" then
        local i, k, n, field = tonumber(p[3]), tonumber(p[5]), tonumber(p[6]), p[4]
        if not (i and field and recv.items[floor(i)] and k and n and n >= 1 and n <= 16 and k >= 1 and k <= n) then
            return
        end
        local key = floor(i) .. field
        local t = recv.text[key]
        if k == 1 or not t then
            t = { n = floor(n) }
            recv.text[key] = t
        end
        t[floor(k)] = Decode(p[7] or "")
    elseif cmd == "SHE" then
        Finish()
    end
end
Net.RegisterMany({ "SHO", "SHI", "SHT", "SHE", "SHS", "SHR" }, PlayerReceive)

------------------------------------------------------------------------------
-- GM arbitration
------------------------------------------------------------------------------
local function GmReceive(sender, message, cmd)
    if not (ADB.IsGM() and ADB.roster[sender]) then return end
    local p = Net.Split(message)
    local sid, idx = tonumber(p[2]), tonumber(p[3])
    if not (sid and idx) then return end
    sid, idx = floor(sid), floor(idx)
    local s = Shop.Get(sid)
    local e = s and s.entries[idx]
    if cmd == "SHB" then
        local ok = false
        if e and ADB.openShopId == sid then
            if e.stock == 0 then
                ok = true
            elseif e.left > 0 then
                e.left = e.left - 1
                ok = true
                Net.Send(format("SHS;%d;%d;%d", sid, idx, e.left))
            end
        end
        Net.Send(format("SHR;%s;%d;%d;%d;%d", sender, sid, idx, ok and 1 or 0, ok and e.price or 0))
    elseif e and e.stock > 0 and ADB.openShopId == sid then -- SHU
        e.left = min(e.stock, e.left + 1)
        Net.Send(format("SHS;%d;%d;%d", sid, idx, e.left))
    end
end
Net.RegisterMany({ "SHB", "SHU" }, GmReceive)