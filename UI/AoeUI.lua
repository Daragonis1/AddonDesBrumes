-- UI/AoeUI.lua : fenêtre de sélection des cibles d'un sort à effet de zone.
local ADB, UI = ADB, ADB.UI

local AUI = {}
ADB.AoeUI = AUI

local ROW_H = 22

function AUI.Refresh()
    local f = ADB.aoeFrame
    local s = ADB.AoeTarget.session
    if not (f and s) then return end
    for i, r in ipairs(f.rows) do
        local e = s.targets[i]
        r:SetShown(e ~= nil)
        if e then r.Text:SetText(i .. ". " .. e.name) end
    end
end

local function Create()
    local f = UI.BaseWindow("ADBAoeFrame", 340, 150 + ADB.AOE_MAX_TARGETS * ROW_H + 40, "Sort à effet de zone")
    ADB.aoeFrame = f
    f:SetPoint("CENTER", 220, 60)
    tinsert(UISpecialFrames, "ADBAoeFrame")
    f.Spell = UI.Label(f, "", 16, -36, "GameFontNormalLarge")
    local t = UI.Label(f, "Votre sort à effet de zone est prêt à être lancé, cliquez sur les personnages qui vont être affecté !",
        16, -60, "GameFontHighlightSmall")
    t:SetWidth(308)
    t:SetJustifyV("TOP")
    f.rows = {}
    for i = 1, ADB.AOE_MAX_TARGETS do
        local r = CreateFrame("Frame", nil, f)
        r:SetSize(308, ROW_H)
        r:SetPoint("TOPLEFT", 16, -110 - (i - 1) * ROW_H)
        local bg = r:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(0, 0, 0, i % 2 == 0 and 0.25 or 0.4)
        r.Text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        r.Text:SetPoint("LEFT", 6, 0)
        UI.Button(r, "X", 280, 0, 24, function() ADB.AoeTarget.Remove(i) end):SetHeight(20)
        r:Hide()
        f.rows[i] = r
    end
    local y = -(110 + ADB.AOE_MAX_TARGETS * ROW_H + 8)
    UI.Button(f, "Cible actuelle", 16, y, 100, function() ADB.AoeTarget.AddTarget() end)
    UI.Button(f, "Valider les cibles", 120, y, 124, function() ADB.AoeTarget.Submit() end)
    UI.Button(f, "Annuler", 248, y, 76, function() ADB.AoeTarget.Cancel() end)
    f:SetScript("OnHide", function() ADB.AoeTarget.session = nil end)
    return f
end

function AUI.Open()
    local f = ADB.aoeFrame or Create()
    f.Spell:SetText(ADB.AoeTarget.session.n.name)
    f:Show()
    AUI.Refresh()
end

function AUI.Close()
    if ADB.aoeFrame then ADB.aoeFrame:Hide() end
end