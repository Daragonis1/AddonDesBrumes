-- UI/RestChoice.lua : choice window shown to players after a GM rest (rest / train / work / other).
local ADB, UI = ADB, ADB.UI
local floor = math.floor

local RC = {}
ADB.RestChoice = RC

local format = string.format
local function Announce(text)
    ADB.Net.GuildAnnounce(format("%s : %s.", ADB.Stats.DisplayName(ADB.playerName), text))
end

function RC.Rest()
    Announce("Se reposer")
    local db, d = ADB.db, ADB.Stats.GetBlock(ADB.playerName)
    db.hp = math.min(d.maxHp, db.hp + floor(d.maxHp * ADB.REST_EXTRA_PCT / 100 + 0.5))
    db.mp = math.min(d.maxMp, db.mp + floor(d.maxMp * ADB.REST_EXTRA_PCT / 100 + 0.5))
    ADB.Print(string.format("Vous prenez du repos : +%d%% de PV et de PM.", ADB.REST_EXTRA_PCT))
    ADB.Sync.AfterLocalChange()
end

function RC.Train()
    Announce("S'entraîner")
    ADB.db.trainingXp = (ADB.db.trainingXp or 0) + ADB.TRAIN_XP
    ADB.Stats.ReceiveXP(ADB.TRAIN_XP)
end

function RC.Work()
    local p = ADB.db.profession
    local def = p and ADB.PROFESSION_BY_KEY[p.key]
    if not def then return end
    Announce("Travailler")
    ADB.Items.Receive({ kind = def.component }, math.random(ADB.WORK_MIN, ADB.WORK_MAX))
end

function RC.Other()
    ADB.Print("Précisez votre action de repos au MJ.")
    ADB.Net.Announce(string.format("%s doit préciser son action de repos au MJ.",
        ADB.Stats.DisplayName(ADB.playerName)))
end

local function Create()
    local f = UI.BaseWindow("ADBRestChoiceFrame", 260, 200, "Repos")
    ADB.restChoiceFrame = f
    f:SetPoint("CENTER", 0, 120)
    UI.Label(f, "Comment employez-vous ce repos ?", 16, -38)
    local function Choice(y, text, fn)
        return UI.Button(f, text, 20, y, 220, function()
            f:Hide()
            fn()
        end)
    end
    Choice(-66, "Prendre du repos", RC.Rest)
    Choice(-94, "S'entraîner", RC.Train)
    f.Work = Choice(-122, "Travailler", RC.Work)
    Choice(-150, "Autres", RC.Other)
end

function RC.Show()
    if ADB.IsGM() or not ADB.db then return end
    if not ADB.restChoiceFrame then Create() end
    local f = ADB.restChoiceFrame
    f.Work:SetEnabled(ADB.db.profession ~= nil)
    f:Show()
end

local MAX_FOOD = 12

local function CreateFood()
    local f = UI.BaseWindow("ADBFoodChoiceFrame", 280, 70 + MAX_FOOD * 28, "Repas")
    ADB.foodChoiceFrame = f
    f:SetFrameStrata("FULLSCREEN_DIALOG")
    f:SetPoint("CENTER", 0, 120)
    if f.CloseButton then f.CloseButton:Hide() end
    UI.Label(f, "Que mangez-vous avant de vous reposer ?", 16, -38, "GameFontHighlightSmall")
    f.btns = {}
    for i = 1, MAX_FOOD do
        local b = UI.Button(f, "", 20, -60 - (i - 1) * 28, 240, function(self)
            local cb, kind = f.onPick, self.kind
            f.onPick = nil
            f:Hide()
            if cb and kind then cb(kind) end
        end)
        b:SetScript("OnEnter", function(self)
            if not self.kind then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(ADB.Items.ColoredName({ kind = self.kind }))
            GameTooltip:AddLine(ADB.CONSUMABLES[self.kind].desc, 1, 0.82, 0, true)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        f.btns[i] = b
    end
end

-- foods = { { kind, count } } ; onPick(kind)
function RC.ShowFood(foods, onPick)
    if ADB.IsGM() or not ADB.db then return end
    if not ADB.foodChoiceFrame then CreateFood() end
    local f = ADB.foodChoiceFrame
    f.onPick = onPick
    f:SetHeight(76 + math.min(#foods, MAX_FOOD) * 28)
    for i, b in ipairs(f.btns) do
        local e = foods[i]
        b.kind = e and e.kind
        b:SetShown(e ~= nil)
        if e then b:SetText(ADB.Items.ColoredName({ kind = e.kind }) .. " x" .. e.count) end
    end
    f:Show()
end
