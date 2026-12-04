-- UI/ShopUI.lua : gestion des magasins (MJ : liste + éditeur) et fenêtre marchand (joueurs).
local ADB, UI = ADB, ADB.UI
local Shop = ADB.Shop
local floor = math.floor
local format = string.format
local Clamp, CleanName = ADB.Clamp, ADB.CleanName

local SUI = {}
ADB.ShopUI = SUI

------------------------------------------------------------------------------
-- GM : liste des magasins
------------------------------------------------------------------------------
local MROWS, MROW_H = 10, 22

StaticPopupDialogs["ADB_SHOP_DELETE"] = {
    text = "Supprimer définitivement le magasin « %s » ?",
    button1 = YES, button2 = NO, timeout = 0, whileDead = 1, hideOnEscape = 1, preferredIndex = 3,
    OnAccept = function(_, data)
        if not data then return end
        Shop.Delete(data)
        if ADB.shopMgr and ADB.shopMgr.sel == data then ADB.shopMgr.sel = nil end
        if ADB.shopEdit and ADB.shopEdit.shopId == data then ADB.shopEdit:Hide() end
        SUI.RefreshManager()
    end,
}

function SUI.RefreshManager()
    local f = ADB.shopMgr
    if not (f and f:IsShown() and ADB.db) then return end
    local list = ADB.db.shops
    FauxScrollFrame_Update(f.Scroll, #list, MROWS, MROW_H)
    local off = FauxScrollFrame_GetOffset(f.Scroll)
    for i, r in ipairs(f.rows) do
        local s = list[off + i]
        r.shopId = s and s.id
        r:SetShown(s ~= nil)
        if s then
            r.Text:SetText(format("%s |cff999999(%d)|r", s.name ~= "" and s.name or "Magasin", #s.entries))
            r.sel:SetShown(f.sel == s.id)
        end
    end
    local has = f.sel and Shop.Get(f.sel) ~= nil
    if not has then f.sel = nil end
    f.Edit:SetEnabled(has)
    f.Open:SetEnabled(has)
    f.Delete:SetEnabled(has)
end

local function CreateManager()
    local f = UI.BaseWindow("ADBShopMgrFrame", 330, 340, "Magasins")
    ADB.shopMgr = f
    f:SetPoint("CENTER", -300, 40)
    tinsert(UISpecialFrames, "ADBShopMgrFrame")
    f.Scroll = CreateFrame("ScrollFrame", "ADBShopMgrScroll", f, "FauxScrollFrameTemplate")
    f.Scroll:SetPoint("TOPLEFT", 16, -40)
    f.Scroll:SetSize(270, MROWS * MROW_H)
    f.Scroll:SetScript("OnVerticalScroll", function(self, offset)
        FauxScrollFrame_OnVerticalScroll(self, offset, MROW_H, SUI.RefreshManager)
    end)
    f.rows = {}
    for i = 1, MROWS do
        local r = CreateFrame("Button", nil, f)
        r:SetSize(270, MROW_H)
        r:SetPoint("TOPLEFT", 16, -40 - (i - 1) * MROW_H)
        r:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
        r.sel = r:CreateTexture(nil, "BACKGROUND")
        r.sel:SetAllPoints()
        r.sel:SetColorTexture(0.35, 0.28, 0.05, 0.9)
        r.sel:Hide()
        r.Text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        r.Text:SetPoint("LEFT", 6, 0)
        r:SetScript("OnClick", function(self)
            f.sel = self.shopId
            SUI.RefreshManager()
        end)
        f.rows[i] = r
    end
    local y = -(40 + MROWS * MROW_H + 10)
    UI.Button(f, "Créer", 16, y, 140, function()
        local s = Shop.Create()
        if s then
            f.sel = s.id
            SUI.RefreshManager()
            SUI.OpenEditor(s.id)
        end
    end)
    f.Edit = UI.Button(f, "Éditer", 160, y, 140, function() if f.sel then SUI.OpenEditor(f.sel) end end)
    f.Open = UI.Button(f, "Ouvrir", 16, y - 28, 140, function() if f.sel then Shop.Open(f.sel) end end)
    f.Delete = UI.Button(f, "Supprimer", 160, y - 28, 140, function()
        local s = f.sel and Shop.Get(f.sel)
        if s then StaticPopup_Show("ADB_SHOP_DELETE", s.name, nil, s.id) end
    end)
    f:SetScript("OnShow", SUI.RefreshManager)
    return f
end

function SUI.OpenManager()
    if not ADB.IsGM() then
        ADB.Print("Réservé au MJ.")
        return
    end
    local f = ADB.shopMgr or CreateManager()
    if f:IsShown() then f:Hide() else f:Show() end
end

------------------------------------------------------------------------------
-- GM : éditeur
------------------------------------------------------------------------------
local EROWS, EROW_H = 7, 42

function SUI.RefreshEditor()
    local f = ADB.shopEdit
    if not (f and f:IsShown()) then return end
    local s = Shop.Get(f.shopId)
    if not s then
        f:Hide()
        return
    end
    if not f.Name:HasFocus() then f.Name:SetText(s.name) end
    FauxScrollFrame_Update(f.Scroll, #s.entries, EROWS, EROW_H)
    local off = FauxScrollFrame_GetOffset(f.Scroll)
    for i, r in ipairs(f.rows) do
        local e = s.entries[off + i]
        r.idx = e and (off + i)
        r.entry = e
        r:SetShown(e ~= nil)
        if e then
            local _, tex = ADB.Items.Info(e.item)
            r.icon:SetTexture(tex)
            r.name:SetText(ADB.Items.ColoredName(e.item))
            if not r.Price:HasFocus() then r.Price:SetText(e.price) end
            if not r.Stock:HasFocus() then r.Stock:SetText(e.stock) end
            r.Money:SetText(ADB.FormatMoney(e.price))
        end
    end
    SUI.RefreshManager()
end

local function CreateEditRow(f, i)
    local r = CreateFrame("Frame", nil, f)
    r:SetSize(420, EROW_H - 2)
    r:SetPoint("TOPLEFT", 16, -118 - (i - 1) * EROW_H)
    r:EnableMouse(true)
    local bg = r:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0, 0, 0, 0.35)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(32, 32)
    r.icon:SetPoint("TOPLEFT", 4, -4)
    r.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.name:SetPoint("TOPLEFT", 44, -5)
    r.name:SetWidth(330)
    r.name:SetJustifyH("LEFT")
    r.name:SetWordWrap(false)
    UI.Label(r, "Prix", 44, -23, "GameFontNormalSmall")
    r.Price = UI.Input(r, 72, -19, 74, 9, true)
    r.Money = UI.Label(r, "", 152, -23, "GameFontHighlightSmall")
    UI.Label(r, "Stock", 282, -23, "GameFontNormalSmall")
    r.Stock = UI.Input(r, 318, -19, 34, 2, true)
    r.Price:SetScript("OnTextChanged", function(self, user)
        local e = r.entry
        if not (user and e) then return end
        e.price = Clamp(floor(tonumber(self:GetText()) or 0), 0, ADB.COPPER_MAX)
        r.Money:SetText(ADB.FormatMoney(e.price))
    end)
    r.Stock:SetScript("OnTextChanged", function(self, user)
        local e = r.entry
        if not (user and e) then return end
        e.stock = Clamp(floor(tonumber(self:GetText()) or 0), 0, 99)
        e.left = e.stock
    end)
    UI.Button(r, "X", 392, -6, 24, function()
        Shop.RemoveEntry(f.shopId, r.idx)
        SUI.RefreshEditor()
    end)
    r:SetScript("OnEnter", function(self)
        if not self.entry then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        ADB.Items.FillTooltip(self.entry.item)
        GameTooltip:Show()
    end)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return r
end

local function CreateEditor()
    local f = UI.BaseWindow("ADBShopEditFrame", 470, 490, "Édition du magasin")
    ADB.shopEdit = f
    f:SetPoint("CENTER", -80, 0)
    tinsert(UISpecialFrames, "ADBShopEditFrame")
    UI.Label(f, "Nom", 16, -38)
    f.Name = UI.Input(f, 60, -35, 240, 40)
    f.Name:SetScript("OnTextChanged", function(self, user)
        local s = f.shopId and Shop.Get(f.shopId)
        if user and s then
            s.name = CleanName(self:GetText()):sub(1, 40)
            SUI.RefreshManager()
        end
    end)
    UI.Label(f, "Objet générique", 16, -68, "GameFontNormalSmall")
    f.kind = ADB.CONSUMABLE_ORDER[1]
    f.Drop = CreateFrame("Frame", "ADBShopItemDrop", f, "UIDropDownMenuTemplate")
    f.Drop:SetPoint("TOPLEFT", 0, -80)
    UIDropDownMenu_SetWidth(f.Drop, 200)
    UIDropDownMenu_Initialize(f.Drop, function(_, level)
        for _, k in ipairs(ADB.CONSUMABLE_ORDER) do
            local info = UIDropDownMenu_CreateInfo()
            info.text = ADB.Items.ColoredName({ kind = k })
            info.checked = (f.kind == k)
            info.func = function()
                f.kind = k
                UIDropDownMenu_SetText(f.Drop, info.text)
            end
            UIDropDownMenu_AddButton(info, level)
        end
    end)
    UIDropDownMenu_SetText(f.Drop, ADB.Items.ColoredName({ kind = f.kind }))
    UI.Button(f, "Ajouter", 236, -83, 90, function()
        if Shop.AddEntry(f.shopId, { kind = f.kind }) then SUI.RefreshEditor() end
    end)
    UI.Button(f, "Équipement...", 332, -83, 124, function()
        local id = f.shopId
        ADB.ItemCreator.OpenForShop(function(it)
            if Shop.AddEntry(id, it) then
                ADB.Print("Équipement ajouté au magasin.")
                SUI.RefreshEditor()
            end
        end)
    end)
    f.Scroll = CreateFrame("ScrollFrame", "ADBShopEditScroll", f, "FauxScrollFrameTemplate")
    f.Scroll:SetPoint("TOPLEFT", 16, -118)
    f.Scroll:SetSize(420, EROWS * EROW_H)
    f.Scroll:SetScript("OnVerticalScroll", function(self, offset)
        FauxScrollFrame_OnVerticalScroll(self, offset, EROW_H, SUI.RefreshEditor)
    end)
    f.rows = {}
    for i = 1, EROWS do f.rows[i] = CreateEditRow(f, i) end
    local hint = UI.Label(f, "Prix en cuivre (10000 = 1 Po). Stock : 0 = illimité, 1 à 99 = limité (partagé par le groupe). " ..
        "« Ouvrir » (liste des magasins) diffuse le magasin au groupe.", 16, -420, "GameFontDisableSmall")
    hint:SetWidth(430)
    hint:SetJustifyV("TOP")
    f:SetScript("OnShow", SUI.RefreshEditor)
    return f
end

function SUI.OpenEditor(id)
    if not ADB.IsGM() or not Shop.Get(id) then return end
    local f = ADB.shopEdit or CreateEditor()
    f.shopId = id
    f:Show()
    SUI.RefreshEditor()
end

------------------------------------------------------------------------------
-- Joueur : fenêtre marchand
------------------------------------------------------------------------------
local PROWS, PROW_H = 8, 40

function SUI.RefreshPlayer()
    local f = ADB.shopFrame
    if not (f and f:IsShown() and ADB.db) then return end
    local s = Shop.current
    if not s then
        f:Hide()
        return
    end
    f.TitleText:SetText(s.name)
    FauxScrollFrame_Update(f.Scroll, #s.entries, PROWS, PROW_H)
    local off = FauxScrollFrame_GetOffset(f.Scroll)
    for i, r in ipairs(f.rows) do
        local e = s.entries[off + i]
        r.entry = e
        r:SetShown(e ~= nil)
        if e then
            local _, tex = ADB.Items.Info(e.item)
            r.icon:SetTexture(tex)
            r.name:SetText(ADB.Items.ColoredName(e.item))
            r.price:SetText(e.price > 0 and ADB.FormatMoney(e.price) or "Gratuit")
            r.stock:SetText(e.stock > 0 and (e.left > 0 and ("Stock : " .. e.left) or "|cffff4040Épuisé|r") or "")
            r.dark:SetShown((e.stock > 0 and e.left <= 0) or ADB.db.copper < e.price)
        end
    end
    f.Money:SetText("Or : " .. ADB.FormatMoney(ADB.db.copper))
end

local function CreateShopWindow()
    local f = UI.BaseWindow("ADBShopFrame", 360, 420, "Magasin")
    ADB.shopFrame = f
    f:SetPoint("CENTER", -200, 40)
    tinsert(UISpecialFrames, "ADBShopFrame")
    f.Scroll = CreateFrame("ScrollFrame", "ADBShopScroll", f, "FauxScrollFrameTemplate")
    f.Scroll:SetPoint("TOPLEFT", 16, -36)
    f.Scroll:SetSize(300, PROWS * PROW_H)
    f.Scroll:SetScript("OnVerticalScroll", function(self, offset)
        FauxScrollFrame_OnVerticalScroll(self, offset, PROW_H, SUI.RefreshPlayer)
    end)
    f.rows = {}
    for i = 1, PROWS do
        local r = CreateFrame("Button", nil, f)
        r:SetSize(300, PROW_H - 2)
        r:SetPoint("TOPLEFT", 16, -36 - (i - 1) * PROW_H)
        r:RegisterForClicks("RightButtonUp")
        r:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
        local bg = r:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(0, 0, 0, 0.35)
        r.icon = r:CreateTexture(nil, "ARTWORK")
        r.icon:SetSize(32, 32)
        r.icon:SetPoint("LEFT", 4, 0)
        r.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        r.dark = r:CreateTexture(nil, "OVERLAY")
        r.dark:SetAllPoints()
        r.dark:SetColorTexture(0, 0, 0, 0.5)
        r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        r.name:SetPoint("TOPLEFT", 44, -4)
        r.name:SetWidth(250)
        r.name:SetJustifyH("LEFT")
        r.name:SetWordWrap(false)
        r.price = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        r.price:SetPoint("BOTTOMLEFT", 44, 4)
        r.stock = r:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        r.stock:SetPoint("BOTTOMRIGHT", -6, 4)
        r:SetScript("OnClick", function(self)
            if self.entry then Shop.Buy(self.entry.idx) end
        end)
        r:SetScript("OnEnter", function(self)
            local e = self.entry
            if not e then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            ADB.Items.FillTooltip(e.item)
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Prix : " .. (e.price > 0 and ADB.FormatMoney(e.price) or "Gratuit"), 1, 1, 1)
            GameTooltip:AddLine("Clic droit : acheter", 0.6, 0.6, 0.6)
            GameTooltip:Show()
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        f.rows[i] = r
    end
    f.Money = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.Money:SetPoint("BOTTOMRIGHT", -16, 14)
    f:EnableMouseWheel(true)
    f:SetScript("OnMouseWheel", function(_, delta)
        local sb = _G["ADBShopScrollScrollBar"]
        sb:SetValue(sb:GetValue() - delta * PROW_H)
    end)
    f:SetScript("OnShow", SUI.RefreshPlayer)
    return f
end

function SUI.Show()
    if ADB.IsGM() then return end
    local f = ADB.shopFrame or CreateShopWindow()
    f:Show()
    SUI.RefreshPlayer()
end

hooksecurefunc(ADB.Sync, "AfterLocalChange", function() SUI.RefreshPlayer() end)

------------------------------------------------------------------------------
-- Bouton "Magasin" dans l'inventaire du MJ
------------------------------------------------------------------------------
hooksecurefunc(ADB.InventoryWindow, "Create", function()
    local f = ADB.invFrame
    f:SetHeight(480)
    f.ShopBtn = UI.Button(f, "Magasin", 16, -440, 100, SUI.OpenManager)
end)
hooksecurefunc(ADB.InventoryWindow, "Refresh", function()
    local f = ADB.invFrame
    if f and f.ShopBtn then f.ShopBtn:SetShown(ADB.IsGM()) end
end)