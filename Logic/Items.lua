-- Logic/Items.lua : item validation, inventory, equipment, consumables, money, GM item sending, potion-as-action.
local ADB = ADB
local floor = math.floor
local format = string.format
local Clamp, CleanName, Encode = ADB.Clamp, ADB.CleanName, ADB.Encode

local Items = {}
ADB.Items = Items

function Items.SanitizeSkillIds(s)
    local out, seen = {}, {}
    local src = type(s) == "table" and table.concat(s, ",") or tostring(s or "")
    for w in src:gmatch("%d+") do
        local id = floor(tonumber(w))
        if id >= 1 and id <= 99999 and not seen[id] and #out < 3 then
            seen[id] = true
            out[#out + 1] = id
        end
    end
    return out
end

-- Ajuste la somme des stats au budget : la stat la plus élevée d'abord, puis les suivantes (ordre décroissant).
function Items.FitStats(stats, budget)
    local out = { stats[1], stats[2], stats[3] }
    local order = { 1, 2, 3 }
    table.sort(order, function(a, b)
        if out[a] ~= out[b] then return out[a] > out[b] end
        return a < b
    end)
    local diff = budget - (out[1] + out[2] + out[3])
    for _, i in ipairs(order) do
        if diff == 0 then break end
        if diff > 0 then
            local add = math.min(diff, ADB.ITEM_STAT_MAX - out[i])
            out[i], diff = out[i] + add, diff - add
        else
            local sub = math.min(-diff, out[i])
            out[i], diff = out[i] - sub, diff + sub
        end
    end
    return out
end

-- Fin de trame réseau partagée par IE / IT / VI / GI : ";itemLevel;origineEnc".
function Items.WireTail(it) return format(";%d;%s", it.itemLevel or 0, Encode(it.origin or "")) end

-- Validates/sanitizes an item (local or received). Returns nil if invalid.
function Items.Validate(t)
    if type(t) ~= "table" then return nil end
    local def = ADB.CONSUMABLES[t.kind]
    if def then
        return { kind = t.kind, count = Clamp(floor(tonumber(t.count) or 1), 1, def.stack) }
    end
    local name = CleanName(t.name)
    if name == "" then name = "Objet" end
    if t.kind == "story" then
        return {
            kind = "story",
            rarity = Clamp(floor(tonumber(t.rarity) or 1), 1, #ADB.RARITIES),
            icon = ADB.SanitizeIcon(t.icon),
            name = name,
            desc = CleanName(t.desc):sub(1, 400),
            tags = ADB.Talents.SanitizeTags(t.tags)
        }
    end
    if t.kind ~= "equip" or not ADB.SLOT_LABEL[t.slot] then return nil end
    local rarity = Clamp(floor(tonumber(t.rarity) or 1), 1, #ADB.RARITIES)
    local stats, total = {}, 0
    for i = 1, 3 do
        stats[i] = Clamp(floor(tonumber((type(t.stats) == "table" and t.stats[i]) or 0) or 0), 0, ADB.ITEM_STAT_MAX)
        total = total + stats[i]
    end
    local ilvl = floor(tonumber(t.itemLevel) or 0)
    if ilvl >= 1 and ilvl <= ADB.ITEM_LEVEL_MAX then
        rarity = ADB.ITEM_LEVELS[ilvl].rarity
        if total > ADB.ITEM_LEVELS[ilvl].budget then return nil end
    else -- migration d'un équipement existant : iLvl minimum de sa rareté, stats ajustées au budget
        ilvl = ADB.RARITY_MIN_ILVL[rarity]
        stats = Items.FitStats(stats, ADB.ITEM_LEVELS[ilvl].budget)
    end
    return {
        kind = "equip",
        slot = t.slot,
        rarity = rarity,
        itemLevel = ilvl,
        origin = CleanName(t.origin):sub(1, ADB.ITEM_ORIGIN_MAX),
        stats = stats,
        icon = ADB.SanitizeIcon(t.icon),
        name = name,
        skillsText = CleanName(t.skillsText),
        skillIds = Items.SanitizeSkillIds(t.skillIds),
        tags = ADB.Talents.SanitizeTags(t.tags)
    }
end

-- Returns name, texture, r, g, b, hex.
function Items.Info(it)
    local def = ADB.CONSUMABLES[it.kind]
    if def then
        local R = def.rarity and ADB.RARITIES[def.rarity]
        if R then return def.name, ADB.IconTexture(def.icon), R.color[1], R.color[2], R.color[3], R.hex end
        return def.name, ADB.IconTexture(def.icon), 0.5, 0.5, 0.5, "ffffff"
    end
    local R = ADB.RARITIES[it.rarity]
    return it.name, ADB.IconTexture(it.icon), R.color[1], R.color[2], R.color[3], R.hex
end

function Items.ColoredName(it)
    local name, _, _, _, _, hex = Items.Info(it)
    return "|cff" .. hex .. name .. "|r"
end

-- zone: "inv" (key = slot index) | "eq" (key = slot key)
function Items.GetAt(zone, key)
    if not ADB.db then return nil end
    if zone == "inv" then return ADB.db.inventory[key] end
    return ADB.db.equipment[key]
end

function Items.FindByTag(tag)
    local inv = ADB.db and ADB.db.inventory
    if not inv then return nil end
    for i = 1, ADB.INV_SLOTS do
        local it = inv[i]
        if it and it.tags then
            for _, t in ipairs(it.tags) do
                if t == tag then return it end
            end
        end
    end
    return nil
end

-- Nourritures présentes dans l'inventaire (un élément par type) : { { kind, count } }
function Items.FoodList()
    local res, seen = {}, {}
    for i = 1, ADB.INV_SLOTS do
        local s = ADB.db.inventory[i]
        local def = s and ADB.CONSUMABLES[s.kind]
        if def and def.food and not seen[s.kind] then
            seen[s.kind] = true
            res[#res + 1] = { kind = s.kind, count = Items.CountConsumable(s.kind) }
        end
    end
    return res
end

-- Corps complet d'infobulle (sans indications de clic) : boutiques.
function Items.FillTooltip(it)
    local G = GameTooltip
    G:AddLine(Items.ColoredName(it))
    local def = ADB.CONSUMABLES[it.kind]
    if def then
        G:AddLine(def.desc, 1, 0.82, 0, true)
    elseif it.kind == "story" then
        G:AddLine(it.desc ~= "" and it.desc or "Objet narratif", 1, 0.82, 0, true)
    else
        G:AddLine(ADB.SLOT_LABEL[it.slot], 1, 1, 1)
        if ADB.IsGM() then G:AddLine("Niveau d'objet : " .. it.itemLevel, 0.7, 0.7, 0.7) end
        for i = 1, 3 do
            if it.stats[i] > 0 then G:AddLine("+" .. it.stats[i] .. " " .. ADB.STAT_LABELS[i], 0.1, 1, 0.1) end
        end
        if it.skillsText ~= "" then G:AddLine("Compétences : " .. it.skillsText, 1, 0.82, 0, true) end
        if it.origin ~= "" then G:AddLine("|cff00ff00" .. it.origin .. "|r", 1, 1, 1, true) end
    end
end

------------------------------------------------------------------------------
-- Inventory
------------------------------------------------------------------------------
-- Adds `qty` (consumables only) of `it`. Returns number actually added.
function Items.Add(it, qty)
    local inv = ADB.db.inventory
    local def = ADB.CONSUMABLES[it.kind]
    local added = 0
    for _ = 1, (def and (qty or 1) or 1) do
        local placed = false
        if def and def.stack > 1 then
            for i = 1, ADB.INV_SLOTS do
                local s = inv[i]
                if s and s.kind == it.kind and s.count < def.stack then
                    s.count = s.count + 1
                    placed = true
                    break
                end
            end
        end
        if not placed then
            for i = 1, ADB.INV_SLOTS do
                if not inv[i] then
                    inv[i] = def and { kind = it.kind, count = 1 } or CopyTable(it)
                    placed = true
                    break
                end
            end
        end
        if not placed then break end
        added = added + 1
    end
    ADB.InventoryWindow.Refresh()
    return added
end

function Items.Receive(it, qty)
    qty = qty or 1
    local n = Items.Add(it, qty)
    if n >= 1 then
        ADB.Print(format("Vous recevez : %s%s.", Items.ColoredName(it), n > 1 and (" x" .. n) or ""))
    end
    if n < qty then ADB.Print("Votre inventaire est plein !") end
end

function Items.RemoveAt(i)
    local s = ADB.db.inventory[i]
    if not s then return end
    if s.count and s.count > 1 then s.count = s.count - 1 else ADB.db.inventory[i] = nil end
end

function Items.CountConsumable(kind)
    local n = 0
    for i = 1, ADB.INV_SLOTS do
        local s = ADB.db.inventory[i]
        if s and s.kind == kind then n = n + (s.count or 1) end
    end
    return n
end

-- Removes one unit of the first stack of `kind`. Returns true if one was removed.
function Items.RemoveConsumable(kind)
    for i = 1, ADB.INV_SLOTS do
        local s = ADB.db.inventory[i]
        if s and s.kind == kind then
            Items.RemoveAt(i)
            return true
        end
    end
    return false
end

-- Removes `n` units of a consumable (all or nothing).
function Items.Spend(kind, n)
    if Items.CountConsumable(kind) < n then return false end
    for _ = 1, n do Items.RemoveConsumable(kind) end
    return true
end

-- True if `qty` of consumable `kind` fits once `cost` ({ { kind, n } }) has been spent (stacks + freed slots).
function Items.CanFit(kind, qty, cost)
    local t = {}
    for i = 1, ADB.INV_SLOTS do
        local s = ADB.db.inventory[i]
        t[i] = s and { kind = s.kind, count = s.count or 1 } or false
    end
    for _, c in ipairs(cost or {}) do
        local left = c[2]
        for i = 1, ADB.INV_SLOTS do
            local s = t[i]
            if s and s.kind == c[1] and left > 0 then
                local take = math.min(left, s.count)
                s.count, left = s.count - take, left - take
                if s.count <= 0 then t[i] = false end
            end
        end
    end
    local room, stack = 0, ADB.CONSUMABLES[kind].stack
    for i = 1, ADB.INV_SLOTS do
        local s = t[i]
        if not s then
            room = room + stack
        elseif s.kind == kind then
            room = room + math.max(0, stack - s.count)
        end
    end
    return room >= qty
end

function Items.Equip(i)
    local it = ADB.db.inventory[i]
    if not it or it.kind ~= "equip" then return end
    ADB.Stats.ModifySheet(function(db)
        local old = db.equipment[it.slot]
        db.equipment[it.slot] = it
        db.inventory[i] = old
    end)
end

function Items.Unequip(slot)
    local it = ADB.db.equipment[slot]
    if not it then return end
    for i = 1, ADB.INV_SLOTS do
        if not ADB.db.inventory[i] then
            ADB.Stats.ModifySheet(function(db)
                db.inventory[i] = it
                db.equipment[slot] = nil
            end)
            return
        end
    end
    ADB.Print("Votre inventaire est plein !")
end

function Items.Destroy(zone, key)
    ADB.selection = nil
    if zone == "inv" then
        ADB.db.inventory[key] = nil
        ADB.InventoryWindow.Refresh()
    else
        ADB.Stats.ModifySheet(function(db) db.equipment[key] = nil end)
    end
end

------------------------------------------------------------------------------
-- Money
------------------------------------------------------------------------------
function Items.ChangeCopper(delta)
    ADB.db.copper = Clamp(ADB.db.copper + delta, 0, ADB.COPPER_MAX)
    ADB.Sync.AfterLocalChange()
end

-- Who money operations apply to: GM's targeted player, else self.
function Items.MoneyTarget()
    if ADB.IsGM() and UnitExists("target") and UnitIsPlayer("target") then
        local n = UnitName("target")
        if n ~= ADB.playerName and ADB.roster[n] then return n end
    end
    return ADB.playerName
end

------------------------------------------------------------------------------
-- Potions (= an action)
------------------------------------------------------------------------------
-- Revives the targeted player (or self) at 0 HP with 1 HP.
function Items.Revive()
    local name = ADB.Group.GetTargetPlayer() or ADB.playerName
    local d = ADB.Stats.GetBlock(name)
    if not d or d.hp > 0 then
        ADB.Print("La cible n'est pas morte.")
        return false
    end
    if name == ADB.playerName then
        ADB.Stats.ApplyValue(name, "hp", 1, true, true)
    else
        ADB.Measure.SendEffects({ { kind = "P", id = name, name = ADB.Stats.DisplayName(name) } }, 2, 1)
    end
    ADB.Net.Announce(format("%s ressuscite %s avec 1 PV.", ADB.Stats.DisplayName(ADB.playerName),
        ADB.Stats.DisplayName(name)))
    return true
end

function Items.UsePotion(i)
    local s = ADB.db.inventory[i]
    local def = s and ADB.CONSUMABLES[s.kind]
    local u = def and def.use
    if not u then return end
    local db, d = ADB.db, ADB.Stats.GetBlock(ADB.playerName)
    local text, hpGain
    if u.hp or u.mp then
        local kind = u.hp and "hp" or "mp"
        local new = math.min(d[ADB.Stats.MAX_KEY[kind]], d[kind] + (u.hp or u.mp))
        db[kind] = new
        text = format("+%d %s", new - d[kind], u.hp and "PV" or "PM")
        if u.hp then hpGain = new - d.hp end
    elseif u.shield then
        db.shield = math.min(ADB.SHIELD_MAX, (db.shield or 0) + u.shield)
        text = format("+%d de bouclier", u.shield)
    elseif u.giant then
        if db.giant then
            ADB.Print("Vous êtes déjà sous l'effet d'une Potion de taille de géant.")
            return
        end
        ADB.Stats.ModifySheet(function(sheet) sheet.giant = true end)
        text = format("+%d Force jusqu'au prochain repos", u.giant)
    elseif u.haste then
        if not ADB.Combat.GrantExtraAction() then
            ADB.Print("La potion de vitesse ne peut pas être utilisée maintenant (pendant votre tour uniquement).")
            return
        end
        text = "vous pouvez rejouer une action"
    elseif u.revive then
        if not Items.Revive() then return end
        text = "résurrection"
    else
        return
    end
    Items.RemoveAt(i)
    ADB.Print(format("Vous utilisez %s : %s.", def.name, text))
    ADB.Sync.AfterLocalChange()
    if hpGain then
        ADB.Stats.TrackHp("J:" .. ADB.playerName, ADB.Stats.DisplayName(ADB.playerName), hpGain)
    end
end

function Items.RequestPotion(i)
    local s = ADB.db.inventory[i]
    local u = s and ADB.CONSUMABLES[s.kind] and ADB.CONSUMABLES[s.kind].use
    if not u then return end
    if u.haste or ADB.phase == "IDLE" or ADB.IsGM() then return Items.UsePotion(i) end -- haste = bonus, not an action
    if ADB.phase == "PLAYER_TURN" and not ADB.turnPassed then
        Items.UsePotion(i)
        ADB.Combat.ActionDone()
    else
        StaticPopup_Show("ADB_TAL_HORSTOUR", ADB.CONSUMABLES[s.kind].name, nil, { potion = i })
    end
end

function Items.RequestPotionGM(i)
    local s = ADB.db.inventory[i]
    if not s then return end
    local T = ADB.Talents
    if not IsInGroup() or not T.source then
        ADB.Print("Aucun MJ disponible pour valider cette action.")
        return
    end
    T.token = (T.token or 0) + 1
    T.pending[T.token] = { potion = i, kind = s.kind }
    ADB.Net.Send(format("HQ;%d;0;%s;;", T.token, Encode(ADB.CONSUMABLES[s.kind].name)))
    ADB.Print("Demande envoyée au MJ pour « " .. ADB.CONSUMABLES[s.kind].name .. " ». En attente de validation...")
end

------------------------------------------------------------------------------
-- GM → player item sending
------------------------------------------------------------------------------
function Items.Send(target, it, qty)
    if target == ADB.playerName then
        Items.Receive(it, qty)
        return
    end
    if it.kind == "equip" then
        ADB.Net.Send(format("IE;%s;%s;%d;%s;%d;%d;%d;%s;%s;%s;%s", target, it.slot, it.rarity, it.icon,
            it.stats[1], it.stats[2], it.stats[3], Encode(it.name), Encode(it.skillsText),
            table.concat(it.skillIds or {}, ","), table.concat(it.tags or {}, ",")) .. Items.WireTail(it))
    else
        ADB.Net.Send(format("IC;%s;%s;%d", target, it.kind, qty))
    end
    ADB.Print(format("%s envoyé à %s.", Items.ColoredName(it), ADB.Stats.DisplayName(target)))
end
