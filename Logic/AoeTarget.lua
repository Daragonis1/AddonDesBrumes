-- Logic/AoeTarget.lua : ciblage manuel des compétences AoE, validé par le MJ.
-- Wire (frozen): AQ;token;spellEnc;F|"";n (joueur→MJ)  AT;token;i;n;kind;idEnc;nameEnc  AR;player;token;1|0 (MJ→joueur)
local ADB = ADB
local Net = ADB.Net
local floor = math.floor
local format = string.format
local Encode, Decode, CleanName = ADB.Encode, ADB.Decode, ADB.CleanName

local AT = {}
ADB.AoeTarget = AT
AT.session = nil              -- { n, targets = {entry…}, force, alt }
AT.pending = {}               -- joueur : [token] = { data, name, alt }
local incoming, token = {}, 0 -- MJ : tampon de réception

function AT.Active() return AT.session ~= nil end

function AT.Begin(n, force, gm)
    AT.session = {
        n = n,
        targets = {},
        force = force and true or nil,
        alt = ADB.altContext and true or nil,
        gm = gm and true or nil
    }
    ADB.AoeUI.Open()
end

function AT.AddTarget()
    local s = AT.session
    if not s or not UnitExists("target") then return end
    local e = ADB.Measure.UnitEntry("target")
    if not e then
        ADB.Print("Cible invalide.")
        return
    end
    for _, x in ipairs(s.targets) do
        if x.kind == e.kind and x.id == e.id then return end
    end
    if #s.targets >= ADB.AOE_MAX_TARGETS then
        ADB.Print("Nombre maximum de cibles atteint.")
        return
    end
    s.targets[#s.targets + 1] = e
    ADB.AoeUI.Refresh()
end

function AT.Remove(i)
    local s = AT.session
    if s and s.targets[i] then
        tremove(s.targets, i)
        ADB.AoeUI.Refresh()
    end
end

function AT.Cancel()
    AT.session = nil
    ADB.AoeUI.Close()
end

-- Envoie la liste au MJ : aucune ressource dépensée, le tour n'est pas passé.
function AT.Submit()
    local s = AT.session
    if not s then return end
    local targets = ADB.Talents.FilterTargets(s.n, s.targets)
    if #targets == 0 then
        ADB.Print("Sélectionnez au moins une cible.")
        return
    end
    local data = { id = s.n.id, targetName = ADB.Talents.TargetName(), targets = targets, force = s.force }
    local name, alt = s.n.name, s.alt
    local node, gm = s.n, s.gm
    AT.Cancel()
    if gm then return ADB.Talents.GmTrigger(node, targets) end
    if not IsInGroup() then return ADB.Talents.AfterConfirm(data) end -- solo : pas de MJ à consulter
    if not ADB.Group.GetGMName() then
        ADB.Print("Aucun MJ disponible pour valider cette action.")
        return
    end
    token = token + 1
    AT.pending[token] = { data = data, name = name, alt = alt }
    Net.Enqueue(format("AQ;%d;%s;%s;%d", token, Encode(name), s.force and "F" or "", #targets))
    for i, e in ipairs(targets) do
        Net.Enqueue(format("AT;%d;%d;%d;%s;%s;%s", token, i, #targets, e.kind, Encode(e.id), Encode(e.name)))
    end
    ADB.Print("Cibles envoyées au MJ pour « " .. name .. " ». En attente de validation...")
end

ADB.Events.Register("PLAYER_TARGET_CHANGED", function()
    if AT.session and ADB.aoeFrame and ADB.aoeFrame:IsShown() then AT.AddTarget() end
end)

------------------------------------------------------------------------------
-- MJ : réception et validation
------------------------------------------------------------------------------
StaticPopupDialogs["ADB_AOE_VALIDATION"] = {
    text = "%s lance « %s ».\nValider ces cibles ?",
    button1 = "Valider",
    button2 = "Refuser",
    timeout = 0,
    whileDead = 1,
    hideOnEscape = 1,
    preferredIndex = 3,
    OnAccept = function(_, data)
        if data and ADB.IsGM() then Net.Send(format("AR;%s;%d;1", data.player, data.token)) end
    end,
    OnCancel = function(_, data, reason)
        if data and reason == "clicked" and ADB.IsGM() then Net.Send(format("AR;%s;%d;0", data.player, data.token)) end
    end,
}

local function GmReceive(sender, message, cmd)
    if not (ADB.IsGM() and ADB.roster[sender]) then return end
    local p = Net.Split(message)
    local tk = tonumber(p[2])
    if not tk then return end
    tk = floor(tk)
    local key = sender .. ":" .. tk
    if cmd == "AQ" then
        local n = tonumber(p[5])
        if not (n and n >= 1 and n <= ADB.AOE_MAX_TARGETS) then return end
        incoming[key] = {
            spell = CleanName(Decode(p[3] or "")):sub(1, 60),
            force = (p[4] == "F"),
            n = floor(n),
            list = {},
            token = tk
        }
        return
    end
    local b, i = incoming[key], tonumber(p[3])
    if not (b and i and i >= 1 and i <= b.n and (p[5] == "P" or p[5] == "N")) then return end
    b.list[floor(i)] = CleanName(Decode(p[7] or "")):sub(1, 40)
    for j = 1, b.n do
        if not b.list[j] then return end
    end
    incoming[key] = nil
    StaticPopup_Show("ADB_AOE_VALIDATION", ADB.Stats.DisplayName(sender),
        b.spell .. (b.force and " (hors règles)" or "") .. "\nCibles : " .. table.concat(b.list, ", "),
        { player = sender, token = b.token })
end
Net.RegisterMany({ "AQ", "AT" }, GmReceive)

------------------------------------------------------------------------------
-- Joueur : résolution
------------------------------------------------------------------------------
Net.Register("AR", function(sender, message)
    if not ADB.IsGMName(sender) or ADB.IsGM() then return end
    local p = Net.Split(message)
    if p[2] ~= (ADB.mainName or ADB.playerName) then return end
    local tk = tonumber(p[3])
    local req = tk and AT.pending[floor(tk)]
    if not req then return end
    AT.pending[floor(tk)] = nil
    if p[4] ~= "1" then
        ADB.Print(format("Le MJ a refusé « %s » : sort annulé, aucune ressource dépensée, vous gardez votre tour.",
            req.name))
        return
    end
    local function Run()
        local n = ADB.Talents.GetNode(req.data.id)
        if not n then return end
        local inTurn = ADB.phase == "PLAYER_TURN" and not ADB.turnPassed
        -- Execute : déduit les ressources, applique les effets et annonce la liste des cibles touchées.
        if ADB.Talents.Execute(n, req.data, not inTurn) and inTurn and not n.bonusAction then
            ADB.Combat.ActionDone()
        end
    end
    if req.alt and ADB.Alt then ADB.Alt.WithContext(true, Run) else Run() end
end)
