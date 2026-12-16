-- Logic/Afk.lua : anti-AFK des tours joueurs (timer local invisible ; dernier joueur restant : 5 s).
-- Wire (frozen): AF (joueur→groupe : tour passé pour inactivité)  AL;player (MJ→joueur : dernier joueur restant)
local ADB = ADB
local Net, Events = ADB.Net, ADB.Events
local min = math.min

local NORMAL, LAST = 30, 5
local limit, left, running = NORMAL, 0, false
local lastNotified -- GM : dernier joueur déjà prévenu
local timer = CreateFrame("Frame") -- OnUpdate actif uniquement pendant un tour joueur

------------------------------------------------------------------------------
-- Timer (joueur)
------------------------------------------------------------------------------
local function Stop()
    running = false
    timer:SetScript("OnUpdate", nil)
end

local function Expire()
    Stop()
    Net.Send("AF")
    ADB.CombatUI.Alert("AFK: " .. ADB.Stats.DisplayName(ADB.playerName))
    ADB.Combat.PlayerEndTurn()
end

local function OnUpdate(_, elapsed)
    if ADB.phase ~= "PLAYER_TURN" or ADB.Combat.TurnEnded() then return Stop() end
    if GetUnitSpeed("player") > 0 then
        left = limit
        return
    end
    left = left - elapsed
    if left <= 0 then Expire() end
end

local function Start()
    if ADB.IsGM() or ADB.Combat.TurnEnded() then return end
    limit, left, running = NORMAL, NORMAL, true
    timer:SetScript("OnUpdate", OnUpdate)
end

local function Touch()
    if running then left = limit end
end

------------------------------------------------------------------------------
-- Détection d'activité
------------------------------------------------------------------------------
hooksecurefunc("SendChatMessage", Touch)
hooksecurefunc("DoEmote", Touch)
hooksecurefunc(ADB.ActionBar, "OnClick", Touch)
hooksecurefunc(ADB.Pets, "UseSkill", Touch)
hooksecurefunc(ADB.InventoryWindow, "OnSlotClick", Touch)

Events.Register("PLAYER_LOGIN", function()
    for i = 1, NUM_CHAT_WINDOWS do
        local eb = _G["ChatFrame" .. i .. "EditBox"]
        if eb then eb:HookScript("OnTextChanged", function(_, user) if user then Touch() end end) end
    end
end)

------------------------------------------------------------------------------
-- Synchronisation
------------------------------------------------------------------------------
-- GM : quand un seul joueur n'a pas fini (et qu'au moins un autre a fini), il passe à 5 s.
local function GmCheck()
    if not ADB.IsGM() or ADB.phase ~= "PLAYER_TURN" then return end
    local pending, done = {}, 0
    for _, n in ipairs(ADB.Combat.ActivePlayers()) do
        if ADB.finishedPlayers[n] then done = done + 1 else pending[#pending + 1] = n end
    end
    if #pending == 1 and done > 0 and lastNotified ~= pending[1] then
        lastNotified = pending[1]
        Net.Send("AL;" .. pending[1])
    end
end
hooksecurefunc(ADB.Combat, "CheckPlayersDone", GmCheck)

Net.Register("AL", function(sender, message)
    if not running or ADB.IsGM() or not ADB.IsGMName(sender) or Net.Split(message)[2] ~= ADB.playerName then return end
    limit, left = LAST, min(left, LAST)
end)

Net.Register("AF", function(sender)
    if ADB.roster[sender] and not ADB.IsGMName(sender) then
        ADB.CombatUI.Alert("AFK: " .. ADB.Stats.DisplayName(sender))
    end
end)

ADB.Combat.OnPhase(function(phase)
    lastNotified = nil
    if phase == "PLAYER_TURN" then Start() else Stop() end
end)