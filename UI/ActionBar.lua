-- UI/ActionBar.lua : combat action bar (learned active skills). Visible only in combat, never for the GM.
-- Alt.lua builds a second bar through Create() and swaps ADB.actionBar.
local ADB = ADB
local floor, min = math.floor, math.min

local AB = {}
ADB.ActionBar = AB

function AB.Usable(n)
    if not ADB.Talents.GetState(n) then return false end
    if ADB.phase == "IDLE" then return ADB.Talents.HasTag(n, "outofcombat") end
    return n.reaction or (ADB.phase == "PLAYER_TURN" and not ADB.turnPassed)
end

local function Value(n)
    local T = ADB.Talents
    local _, v = T.FormatDescription(n.desc, true, T.Multiplier(n), T.SpecBonus(n))
    if v and n.effect == 1 then
        local _, _, dmg = ADB.Buffs.GetBonus("P:" .. ADB.playerName)
        v = floor(v * dmg + 0.5)
    end
    if v and (n.effect == 1 or n.effect == 2) then v = ADB.Buffs.ApplyFlat("P:" .. ADB.playerName, n.effect, v) end
    return (v and n.effect <= 3) and v or nil
end

local function Tooltip(b)
    local n = ADB.Talents.GetNode(b.id)
    if not n then return end
    local G = ADB.TalentWindow.ShowTooltip(b, n, "bar")
    local ok, reason, code = ADB.Talents.GetState(n)
    if not ok then
        G:AddLine(" ")
        G:AddLine(reason, 1, 0.2, 0.2, true)
        if code then G:AddLine("Clic : demander l'autorisation du MJ", 1, 0.6, 0.1, true) end
    end
    G:Show()
end

function AB.OnClick(b)
    local T = ADB.Talents
    local n = T.GetNode(b.id)
    if not n then return end
    local ok, reason, code = T.GetState(n)
    if not ok and not code then
        UIErrorsFrame:AddMessage(reason, 1, 0.3, 0.3)
        return
    end
    if n.aoe > 0 then return ADB.AoeTarget.Begin(n, not ok) end
    local data = { id = n.id, targetName = T.TargetName() }
    if UnitExists("target") then
        local e = ADB.Measure.UnitEntry("target")
        if e then data.targets = { e } end
    end
    if not ok then
        data.force = true
        StaticPopup_Show("ADB_TAL_FORCE", nil, nil, data)
        return
    end
    local suffix = data.targetName and (" sur " .. data.targetName) or ""
    StaticPopup_Show("ADB_TAL_UTILISER", n.name, suffix, data)
end

local function BarOf(f) return f.tex and f:GetParent() or f end

local function DragStart(self)
    local bar = BarOf(self)
    if bar ~= ADB.altActionBar then bar:StartMoving() end
end

local function DragStop(self)
    local bar = BarOf(self)
    bar:StopMovingOrSizing()
    if bar == ADB.altActionBar then return end
    local p, _, rp, x, y = bar:GetPoint(1)
    ADB.db.actionBarPos = { p, rp, floor(x + 0.5), floor(y + 0.5) }
end

local function CreateButton(i)
    local bar = ADB.actionBar
    local b = CreateFrame("Button", nil, bar)
    b:SetSize(40, 40)
    b.tex = b:CreateTexture(nil, "ARTWORK")
    b.tex:SetAllPoints()
    b.tex:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    b.dark = b:CreateTexture(nil, "OVERLAY")
    b.dark:SetAllPoints()
    b.dark:SetColorTexture(0, 0, 0, 0.55)
    b.cd = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalLarge")
    b.cd:SetPoint("CENTER")
    b.flag = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    b.flag:SetPoint("TOPLEFT", 2, -2)
    b.val = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
    b.val:SetPoint("BOTTOMRIGHT", -2, 2)
    b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    b:SetScript("OnClick", function(self) AB.OnClick(self) end)
    b:SetScript("OnEnter", Tooltip)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:RegisterForDrag("LeftButton")
    b:SetScript("OnDragStart", DragStart)
    b:SetScript("OnDragStop", DragStop)
    bar.btns[i] = b
    return b
end

-- Barre du MJ : 15 premières compétences actives de l'arbre "Boss et Évènements" (gauche→droite, haut→bas).
local GM_BAR_MAX = 15

local function GmSkills()
    local tree = ADB.Talents.GetTree(ADB.GM_CLASS)
    local res = {}
    for _, n in pairs(tree and tree.nodes or {}) do
        if n.nodeType == 1 then res[#res + 1] = n end
    end
    table.sort(res, function(p, q)
        if p.y ~= q.y then return p.y < q.y end
        if p.x ~= q.x then return p.x < q.x end
        return p.id < q.id
    end)
    for i = #res, GM_BAR_MAX + 1, -1 do res[i] = nil end
    return res
end

local function CreateGmButton(bar, i)
    local b = CreateFrame("Button", nil, bar)
    b:SetSize(40, 40)
    b.tex = b:CreateTexture(nil, "ARTWORK")
    b.tex:SetAllPoints()
    b.tex:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    b:SetScript("OnClick", function(self) if self.node then ADB.Talents.GmTrigger(self.node) end end)
    b:SetScript("OnEnter", function(self)
        if not self.node then return end
        local G = ADB.TalentWindow.ShowTooltip(self, self.node, "tree")
        G:AddLine(" ")
        G:AddLine("Clic : déclencher (annonce au chat)", 1, 0.5, 0.1)
        G:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:RegisterForDrag("LeftButton")
    b:SetScript("OnDragStart", DragStart)
    b:SetScript("OnDragStop", DragStop)
    bar.btns[i] = b
    return b
end

local function CreateGmBar()
    local b = CreateFrame("Frame", "ADBGmActionBar", UIParent, "BackdropTemplate")
    b:SetFrameStrata("MEDIUM")
    local pos = ADB.db and ADB.db.actionBarPos
    if type(pos) == "table" and type(pos[1]) == "string" and type(pos[2]) == "string"
        and tonumber(pos[3]) and tonumber(pos[4]) then
        b:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    else
        b:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 150)
    end
    b:SetMovable(true)
    b:SetClampedToScreen(true)
    b:EnableMouse(true)
    b:RegisterForDrag("LeftButton")
    b:SetScript("OnDragStart", DragStart)
    b:SetScript("OnDragStop", DragStop)
    ADB.UI.ApplyBackdrop(b)
    b.btns = {}
    b:Hide()
    ADB.gmActionBar = b
    return b
end

-- Visible uniquement pour le MJ pendant un combat.
function AB.RefreshGm()
    local b = ADB.gmActionBar
    if not (ADB.IsGM() and ADB.phase ~= "IDLE" and ADB.db and ADB.db.talents) then
        if b then b:Hide() end
        return
    end
    local skills = GmSkills()
    if #skills == 0 then
        if b then b:Hide() end
        return
    end
    b = b or CreateGmBar()
    local perRow, nb = 12, #skills
    b:SetSize(min(nb, perRow) * 44 + 12, math.ceil(nb / perRow) * 44 + 12)
    for i, n in ipairs(skills) do
        local btn = b.btns[i] or CreateGmButton(b, i)
        btn:ClearAllPoints()
        btn:SetPoint("TOPLEFT", b, "TOPLEFT", 8 + ((i - 1) % perRow) * 44, -8 - floor((i - 1) / perRow) * 44)
        btn.node = n
        btn.tex:SetTexture(ADB.IconTexture(n.icon))
        btn:Show()
    end
    for i = nb + 1, #b.btns do b.btns[i]:Hide() end
    b:Show()
end

-- Creates a bar and assigns it to ADB.actionBar.
function AB.Create()
    local b = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
    b:SetFrameStrata("MEDIUM")
    local pos = ADB.db and ADB.db.actionBarPos
    if type(pos) == "table" and type(pos[1]) == "string" and type(pos[2]) == "string"
        and tonumber(pos[3]) and tonumber(pos[4]) then
        b:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    else
        b:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 150)
    end
    b:SetMovable(true)
    b:SetClampedToScreen(true)
    b:EnableMouse(true)
    b:RegisterForDrag("LeftButton")
    b:SetScript("OnDragStart", DragStart)
    b:SetScript("OnDragStop", DragStop)
    b:SetSize(60, 60)
    ADB.UI.ApplyBackdrop(b)
    b.btns = {}
    b:Hide()
    ADB.actionBar = b
end

function AB.Refresh()
    local b = ADB.actionBar
    if not b or not ADB.db or not ADB.db.talents then return end
    if ADB.IsGM() then
        b:Hide()
        AB.RefreshGm()
        return
    end
    local T = ADB.Talents
    local skills = T.ActiveSkills()
    if ADB.phase == "IDLE" then -- hors combat : uniquement les compétences OutOfCombat
        local list = {}
        for _, n in ipairs(skills) do
            if T.HasTag(n, "outofcombat") then list[#list + 1] = n end
        end
        skills = list
    end
    local nb = #skills
    if nb == 0 then
        b:Hide()
        return
    end
    local perRow = 12
    b:SetSize(min(nb, perRow) * 44 + 12, math.ceil(nb / perRow) * 44 + 12)
    for i, n in ipairs(skills) do
        local btn = b.btns[i] or CreateButton(i)
        btn:ClearAllPoints()
        btn:SetPoint("TOPLEFT", b, "TOPLEFT", 8 + ((i - 1) % perRow) * 44, -8 - floor((i - 1) / perRow) * 44)
        btn.id = n.id
        btn.tex:SetTexture(ADB.IconTexture(n.icon))
        local ok = AB.Usable(n)
        btn.val:SetText(Value(n) or "")
        if GameTooltip:IsOwned(btn) then Tooltip(btn) end
        btn.tex:SetDesaturated(not ok)
        btn.dark:SetShown(not ok)
        local cd = T.GetCooldown(n)
        btn.cd:SetText(cd > 0 and (cd .. (({ t = "t", s = "T" })[ADB.TALENT.USE_LIMITS[n.limit].unit] or "r")) or "")
        btn.flag:SetText((n.reaction and "R" or "") .. (n.bonusAction and "B" or ""))
        btn:Show()
    end
    for i = nb + 1, #b.btns do b.btns[i]:Hide() end
    b:Show()
end
