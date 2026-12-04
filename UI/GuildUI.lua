-- UI/GuildUI.lua : "Gestion de guilde" (GM): registry list, XP award (multi-select), member detail
-- (sheet / inventory / talents, from the last sync) and recipient picker for item transfers.
local ADB, UI = ADB, ADB.UI
local Guild = ADB.Guild
local floor, max = math.floor, math.max
local format = string.format

local GUI = {}
ADB.GuildUI = GUI
GUI.sel = {} -- [name] = true (checked rows)

local ROWS, ROW_H = 13, 22
local COLS = {
    { key = "Name",  label = "Nom",    x = 30,  w = 118 },
    { key = "Race",  label = "Race",   x = 152, w = 88 },
    { key = "Class", label = "Classe", x = 244, w = 108 },
    { key = "Level", label = "Niv.",   x = 356, w = 28 },
    { key = "Xp",    label = "XP",     x = 388, w = 48 },
    { key = "Prof",  label = "Métier", x = 440, w = 86 },
    { key = "State", label = "État",   x = 530, w = 84 },
}

local function Seen(g) return g.seen > 0 and date("%d/%m/%Y %H:%M", g.seen) or "jamais" end

------------------------------------------------------------------------------
-- Detail window (sheet / inventory / talents)
------------------------------------------------------------------------------
local function ProfText(g)
    local p = g.profession
    if not p then return "Aucun" end
    return format("%s (niveau %d)", ADB.PROFESSION_BY_KEY[p.key].name, ADB.Professions.LevelForXP(p.xp))
end

local function SheetText(name, g)
    local s = g.sheet
    local title = (s.rpName ~= "") and (s.rpName .. " |cff999999(" .. name .. ")|r") or name
    local lvl = max(1, s.level)
    local xp = lvl >= ADB.MAX_LEVEL and (s.xp .. " (max)") or (s.xp .. " / " .. ADB.XP_THRESHOLDS[lvl + 1])
    local maxHp, maxMp, sm, am, im = ADB.Stats.Vitals(s.strength, s.agility, s.intellect)
    local pendXp, pendItems = 0, 0
    for _, e in ipairs(g.queue) do
        if e.kind == "xp" then pendXp = pendXp + e.amount else pendItems = pendItems + 1 end
    end
    return format("|cff9d6bff%s|r\n\n|cffffd100Race|r : %s\n|cffffd100Classe|r : %s\n" ..
        "|cffffd100Niveau|r : %d    |cffffd100XP|r : %s\n|cffffd100Or|r : %s    |cffffd100Aspiration|r : %d\n" ..
        "|cffffd100Métier|r : %s\n\nForce : %d   Agilité : %d   Intelligence : %d\n\n" ..
        "|cffff5050PV|r : %d / %d\n|cff5080ffPM|r : %d / %d\n\n" ..
        "Mult. Force : x%.2f\nMult. Agilité : x%.2f\nMult. Intelligence : x%.2f\n\n" ..
        "|cffffd100Dernière vue|r : %s\n|cffffd100En attente|r : %+d XP, %d objet(s)",
        title, s.race ~= "" and s.race or "?", s.class ~= "" and s.class or "?", lvl, xp, ADB.FormatMoney(s.copper),
        g.aspiration, ProfText(g), s.strength, s.agility, s.intellect, math.min(s.hp, maxHp), maxHp,
        math.min(s.mp, maxMp), maxMp, sm, am, im, Seen(g), pendXp, pendItems)
end

local function ItemLine(it)
    local line = ADB.Items.ColoredName(it)
    if it.count and it.count > 1 then line = line .. " x" .. it.count end
    if it.kind == "equip" then
        local st = {}
        for i = 1, 3 do
            if it.stats[i] > 0 then st[#st + 1] = "+" .. it.stats[i] .. " " .. ADB.STAT_LABELS[i] end
        end
        if #st > 0 then line = line .. " |cff999999(" .. table.concat(st, ", ") .. ")|r" end
    end
    return line
end

local function InventoryText(g)
    local lines = { "|cffffd100Équipement|r" }
    for _, s in ipairs(ADB.EQUIP_SLOTS) do
        local it = g.equipment[s.key]
        lines[#lines + 1] = format("%s : %s", s.label, it and ItemLine(it) or "|cff808080-|r")
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "|cffffd100Sac|r   (" .. ADB.FormatMoney(g.sheet.copper) .. ")"
    for i = 1, ADB.INV_SLOTS do
        local it = g.inventory[i]
        lines[#lines + 1] = format("%2d. %s", i, it and ItemLine(it) or "|cff808080-|r")
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "|cff999999Profil reçu : " ..
        (g.profileAt > 0 and date("%d/%m/%Y %H:%M", g.profileAt) or "jamais") .. "|r"
    return table.concat(lines, "\n")
end

local function TalentsText(g)
    local s, T = g.sheet, ADB.Talents
    local trees = ADB.db.talents.trees
    local classes, used = {}, 0
    for c in pairs(g.talents) do classes[#classes + 1] = c end
    local function Rank(c) return c == s.class and 0 or 1 end
    table.sort(classes, function(a, b)
        if Rank(a) ~= Rank(b) then return Rank(a) < Rank(b) end
        return a < b
    end)
    local out = {}
    for _, class in ipairs(classes) do
        local names = {}
        for _, id in ipairs(g.talents[class]) do
            local n = trees[class] and trees[class].nodes[id]
            if not (n and T.HasTag(n, "refund")) then used = used + 1 end
            names[#names + 1] = n and (n.name .. (n.isSpec and " |cffcc80ff(Spé.)|r" or "")) or ("#" .. id)
        end
        out[#out + 1] = format("|cffffd100%s|r\n%s\n", class, table.concat(names, "\n"))
    end
    local head = format("|cffffd100Points de talent|r : %d / %d\n", used, 3 + max(1, s.level))
    if #out == 0 then return head .. "\nAucun talent appris (ou profil non encore reçu)." end
    return head .. "\n" .. table.concat(out, "\n")
end

function GUI.RefreshDetail()
    local f = ADB.guildDetail
    if not (f and f:IsShown() and f.who) then return end
    local g = Guild.Get(f.who)
    if not g then
        f:Hide()
        return
    end
    f.TitleText:SetText("Guilde - " .. f.who)
    local text
    if f.tab == "inv" then
        text = InventoryText(g)
    elseif f.tab == "tal" then
        text = TalentsText(g)
    else
        text = SheetText(f.who, g)
    end
    f.Body:SetText(text)
    f.Body:GetParent():SetHeight(f.Body:GetStringHeight() + 12)
end

StaticPopupDialogs["ADB_GUILD_FORGET"] = {
    text = "Retirer %s du registre de guilde ?\nSes envois en attente seront perdus.",
    button1 = YES,
    button2 = NO,
    timeout = 0,
    whileDead = 1,
    hideOnEscape = 1,
    preferredIndex = 3,
    OnAccept = function(_, data) if data then Guild.Forget(data) end end,
}

local function CreateDetail()
    local f = UI.BaseWindow("ADBGuildDetail", 350, 500, "Fiche de guilde")
    ADB.guildDetail = f
    f:SetPoint("CENTER", 330, 0)
    tinsert(UISpecialFrames, "ADBGuildDetail")
    f.tab = "sheet"
    for i, t in ipairs({ { "sheet", "Fiche" }, { "inv", "Inventaire" }, { "tal", "Talents" } }) do
        UI.Button(f, t[2], 14 + (i - 1) * 108, -34, 104, function()
            f.tab = t[1]
            GUI.RefreshDetail()
        end)
    end
    local sf = CreateFrame("ScrollFrame", "ADBGuildDetailScroll", f, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", 14, -64)
    sf:SetPoint("BOTTOMRIGHT", -32, 42)
    local c = CreateFrame("Frame", nil, sf)
    c:SetSize(296, 10)
    sf:SetScrollChild(c)
    f.Body = c:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.Body:SetPoint("TOPLEFT")
    f.Body:SetWidth(296)
    f.Body:SetJustifyH("LEFT")
    f.Body:SetJustifyV("TOP")
    f.Body:SetSpacing(3)
    UI.Button(f, "Oublier ce joueur", 14, -470, 150, function()
        if f.who then StaticPopup_Show("ADB_GUILD_FORGET", f.who, nil, f.who) end
    end)
    return f
end

function GUI.OpenDetail(name)
    local f = ADB.guildDetail or CreateDetail()
    f.who = name
    f:Show()
    GUI.RefreshDetail()
end

------------------------------------------------------------------------------
-- List
------------------------------------------------------------------------------
local function SelectedCount()
    local n = 0
    for _ in pairs(GUI.sel) do n = n + 1 end
    return n
end

function GUI.Refresh()
    local f = ADB.guildFrame
    if not (f and f:IsShown() and ADB.db) then return end
    local list = Guild.List()
    FauxScrollFrame_Update(f.Scroll, #list, ROWS, ROW_H)
    local off = FauxScrollFrame_GetOffset(f.Scroll)
    local xp = f.xpMode and not f.pick
    for i, r in ipairs(f.rows) do
        local e = list[off + i]
        r.who = e and e.name
        r:SetShown(e ~= nil)
        if e then
            local s, g = e.g.sheet, e.g
            r.Name:SetText(s.rpName ~= "" and s.rpName or e.name)
            r.Race:SetText(s.race ~= "" and s.race or "?")
            r.Class:SetText(s.class ~= "" and s.class or "?")
            r.Level:SetText(s.level)
            r.Xp:SetText(s.xp)
            r.Prof:SetText(g.profession and ADB.PROFESSION_BY_KEY[g.profession.key].name or "-")
            r.State:SetText((e.online and "|cff40ff40En ligne|r" or "|cff999999Hors-ligne|r")
                .. (#g.queue > 0 and (" |cffffa040[" .. #g.queue .. "]|r") or ""))
            r.check:SetShown(xp and true or false)
            r.check:SetChecked(GUI.sel[e.name] and true or false)
        end
    end
    f.XpBtn:SetShown(not f.pick)
    f.XpBtn:SetText(f.xpMode and "Annuler" or "Attribuer de l'XP")
    for _, w in ipairs(f.xpWidgets) do w:SetShown(xp and true or false) end
    f.XpInfo:SetText(xp and format("%d joueur(s) coché(s). En ligne : XP immédiat ; hors-ligne : mis en attente.",
        SelectedCount()) or (f.pick and "Cliquez sur le destinataire de l'objet." or ""))
end

function GUI.OnRowClick(r)
    local f = ADB.guildFrame
    if not r.who then return end
    if f.pick then
        local cb = f.pick
        f.pick = nil
        f:Hide()
        cb(r.who)
    elseif f.xpMode then
        GUI.sel[r.who] = (not GUI.sel[r.who]) or nil
        GUI.Refresh()
    else
        GUI.OpenDetail(r.who)
    end
end

local function CreateRow(f, i)
    local r = CreateFrame("Button", nil, f)
    r:SetSize(614, ROW_H)
    r:SetPoint("TOPLEFT", 16, -60 - (i - 1) * ROW_H)
    r:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    r.bg = r:CreateTexture(nil, "BACKGROUND")
    r.bg:SetAllPoints()
    r.bg:SetColorTexture(0, 0, 0, i % 2 == 0 and 0.25 or 0.4)
    r.check = CreateFrame("CheckButton", nil, r, "UICheckButtonTemplate")
    r.check:SetSize(22, 22)
    r.check:SetPoint("LEFT", 2, 0)
    r.check:SetScript("OnClick", function(self)
        if r.who then GUI.sel[r.who] = self:GetChecked() and true or nil end
        GUI.Refresh()
    end)
    for _, c in ipairs(COLS) do
        local s = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        s:SetPoint("LEFT", c.x, 0)
        s:SetWidth(c.w)
        s:SetJustifyH("LEFT")
        s:SetWordWrap(false)
        r[c.key] = s
    end
    r:SetScript("OnClick", function(self) GUI.OnRowClick(self) end)
    r:SetScript("OnEnter", function(self)
        local g = self.who and Guild.Get(self.who)
        if not g then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(self.who, 1, 0.82, 0)
        GameTooltip:AddLine("Dernière vue : " .. Seen(g), 1, 1, 1)
        for _, q in ipairs(g.queue) do GameTooltip:AddLine("En attente : " .. Guild.QueueText(q), 1, 0.6, 0.2) end
        GameTooltip:Show()
    end)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return r
end

------------------------------------------------------------------------------
-- XP award
------------------------------------------------------------------------------
function GUI.ToggleXp()
    local f = ADB.guildFrame
    f.xpMode = not f.xpMode
    if not f.xpMode then wipe(GUI.sel) end
    GUI.Refresh()
end

function GUI.ValidateXp()
    local f = ADB.guildFrame
    local names = {}
    for n in pairs(GUI.sel) do names[#names + 1] = n end
    table.sort(names)
    if #names == 0 then
        ADB.Print("Cochez au moins un joueur.")
        return
    end
    local v = tonumber(f.XpEdit:GetText())
    if not v or floor(v) == 0 then
        ADB.Print(format("Montant d'XP invalide (1 à %d).", ADB.XP_SEND_MAX))
        return
    end
    Guild.GiveXp(names, v)
    wipe(GUI.sel)
    f.XpEdit:SetText("")
    GUI.Refresh()
end

function GUI.ValidateAsp()
    local names = {}
    for n in pairs(GUI.sel) do names[#names + 1] = n end
    table.sort(names)
    if #names == 0 then
        ADB.Print("Cochez au moins un joueur.")
        return
    end
    Guild.GiveAspiration(names)
    wipe(GUI.sel)
    GUI.Refresh()
end

local function CheckAll(on)
    wipe(GUI.sel)
    if on then
        for _, e in ipairs(Guild.List()) do GUI.sel[e.name] = true end
    end
    GUI.Refresh()
end

------------------------------------------------------------------------------
-- Window
------------------------------------------------------------------------------
local function CreateWindow()
    local f = UI.BaseWindow("ADBGuildFrame", 672, 412, "Gestion de guilde")
    ADB.guildFrame = f
    f:SetPoint("CENTER", -120, 20)
    tinsert(UISpecialFrames, "ADBGuildFrame")
    for _, c in ipairs(COLS) do UI.Label(f, c.label, 16 + c.x, -42, "GameFontNormalSmall") end

    f.Scroll = CreateFrame("ScrollFrame", "ADBGuildScroll", f, "FauxScrollFrameTemplate")
    f.Scroll:SetPoint("TOPLEFT", 16, -60)
    f.Scroll:SetSize(614, ROWS * ROW_H)
    f.Scroll:SetScript("OnVerticalScroll", function(self, offset)
        FauxScrollFrame_OnVerticalScroll(self, offset, ROW_H, GUI.Refresh)
    end)
    f:EnableMouseWheel(true)
    f:SetScript("OnMouseWheel", function(_, delta)
        local sb = _G["ADBGuildScrollScrollBar"]
        sb:SetValue(sb:GetValue() - delta * ROW_H)
    end)
    f.rows = {}
    for i = 1, ROWS do f.rows[i] = CreateRow(f, i) end

    local y = -(60 + ROWS * ROW_H + 8)
    f.XpBtn = UI.Button(f, "Attribuer de l'XP", 16, y, 150, GUI.ToggleXp)
    f.xpWidgets = {
        UI.Label(f, "Montant d'XP", 180, y - 4),
        UI.Button(f, "Valider", 350, y, 90, GUI.ValidateXp),
        UI.Button(f, "Tout cocher", 446, y, 96, function() CheckAll(true) end),
        UI.Button(f, "Aucun", 546, y, 80, function() CheckAll(false) end),
    }
    f.XpEdit = UI.Input(f, 270, y + 3, 70, 7)
    f.xpWidgets[#f.xpWidgets + 1] = f.XpEdit
    f.xpWidgets[#f.xpWidgets + 1] = UI.Button(f, "+1 Aspiration", 520, y - 26, 126, GUI.ValidateAsp)
    f.XpEdit:SetScript("OnEnterPressed", function() GUI.ValidateXp() end)
    f.XpInfo = UI.Label(f, "", 16, y - 30, "GameFontHighlightSmall")

    f:SetScript("OnShow", GUI.Refresh)
    f:SetScript("OnHide", function(s)
        s.pick, s.xpMode = nil, nil
        s.TitleText:SetText("Gestion de guilde")
        wipe(GUI.sel)
    end)
    return f
end

-- pick = optional callback(name): the window then works as a recipient picker.
function GUI.Open(pick)
    if not ADB.IsGM() then
        ADB.Print("Réservé au MJ.")
        return
    end
    local f = ADB.guildFrame or CreateWindow()
    f.pick = pick
    f.xpMode = nil
    f.TitleText:SetText(pick and "Choisir le destinataire" or "Gestion de guilde")
    f:Show()
    GUI.Refresh()
end

function GUI.Toggle()
    if ADB.guildFrame and ADB.guildFrame:IsShown() then ADB.guildFrame:Hide() else GUI.Open() end
end

ADB.Slash.Register({ "guilde", "guild" }, GUI.Toggle)
