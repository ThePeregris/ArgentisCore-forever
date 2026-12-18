-- [[ Argentis |cff32CD32CORE|r ]]
-- Author:  ThePeregris
-- Version: 1.13-forever (port do 1.12 para o cliente do WoW Forever)
-- Target:  WoW Forever (UI da familia Mainline, Lua 5.1, Interface 16001)
--
-- Correcoes aplicadas nesta revisao:
--   * Core.ApplyDefaults movida para antes de eventFrame (evita erro nil no PLAYER_ENTERING_WORLD).
--   * Protecao em C_AddOns.GetAddOnInfo (trata retorno tabela ou tupla e valida tipo string).
--   * Protecao em Core.GetActionName para verificar existencia de C_ActionBar e C_Spell.
--   * Correcao em Core.GetDebuffStacks (retorna 0 quando stacks e nil/0/secret em vez de 1).
--   * Checagem de seguranca em Core.Ready para campos de cooldown (isActive ou startTime/duration).

Argentis = Argentis or {}
Argentis.Core = Argentis.Core or {}
Argentis.UI = Argentis.UI or {}

local Core = Argentis.Core
local UI = Argentis.UI

Core.IsAttacking = false
Core.Debug = false
Core.PanelCommands = Core.PanelCommands or {}
Core.ModuleCommands = Core.ModuleCommands or {}

local function IsSecret(value)
    return issecretvalue ~= nil and issecretvalue(value)
end

-- ==========================================
-- [0] HELPERS DE INICIALIZAÇÃO / DEFAULTS
-- ==========================================
-- Preenche recursivamente campos ausentes de 'target' com 'defaults',
-- sem sobrescrever o que já existe. Definida no topo para estar pronta
-- antes do disparo de PLAYER_ENTERING_WORLD.
function Core.ApplyDefaults(target, defaults)
    if type(target) ~= "table" or type(defaults) ~= "table" then return end
    for k, v in pairs(defaults) do
        if type(v) == "table" then
            if type(target[k]) ~= "table" then target[k] = {} end
            Core.ApplyDefaults(target[k], v)
        else
            if target[k] == nil then target[k] = v end
        end
    end
end

function Core.RegisterPanelCommand(keyword, toggleFunc)
    if not keyword or type(toggleFunc) ~= "function" then return end
    Core.PanelCommands[string.lower(keyword)] = toggleFunc
end

function Core.RegisterModuleCommand(addonName, commandText)
    if not addonName then return end
    Core.ModuleCommands[addonName] = commandText
end

Core.RegisterModuleCommand("ArgentisCore", "/agcore")

-- ==========================================
-- [1] EVENT HANDLER & INIT
-- ==========================================
local eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
eventFrame:RegisterEvent("PLAYER_ENTER_COMBAT")
eventFrame:RegisterEvent("PLAYER_LEAVE_COMBAT")

eventFrame:SetScript("OnEvent", function(self, event, ...)
    if event == "PLAYER_ENTERING_WORLD" then
        ArgentisCoreDB = ArgentisCoreDB or {}
        Core.ApplyDefaults(ArgentisCoreDB, { Debug = false })
        Core.Debug = ArgentisCoreDB.Debug
        DEFAULT_CHAT_FRAME:AddMessage("|cff32CD32[Argentis Core]|r v1.13-forever Loaded.")
        DEFAULT_CHAT_FRAME:AddMessage("|cff32CD32[Argentis Core]|r Configuração: |cffffffff/agcore|r")

    elseif event == "PLAYER_ENTER_COMBAT" then
        Core.IsAttacking = true

    elseif event == "PLAYER_LEAVE_COMBAT" then
        Core.IsAttacking = false
    end
end)

-- ==========================================
-- [2] AUTO ATTACK
-- ==========================================
function Core.StartAttack()
    if Core.Debug then
        DEFAULT_CHAT_FRAME:AddMessage("|cff32CD32[Argentis]|r StartAttack: use /startattack em uma macro.")
    end
    return false
end

SLASH_AGATTACK1 = "/agattack"
SlashCmdList["AGATTACK"] = function()
    DEFAULT_CHAT_FRAME:AddMessage("|cff32CD32[Argentis]|r /agattack foi descontinuado no Forever. Use |cffffffff/startattack|r na sua macro (comando nativo, sem toggle).")
end

-- ==========================================
-- [3] ESTADO COMPARTILHADO (POLLING SOB DEMANDA)
-- ==========================================
function Core.GetHealthPct(unit)
    unit = unit or "player"
    local hp, hpMax = UnitHealth(unit), UnitHealthMax(unit)
    if IsSecret(hp) or IsSecret(hpMax) then return nil end
    if not hpMax or hpMax == 0 then return 0 end
    return (hp / hpMax) * 100
end

-- Poder primario da unidade (mana, rage, energy...). UnitPower sem tipo = poder atual.
function Core.GetManaPct(unit)
    unit = unit or "player"
    local power, powerMax = UnitPower(unit), UnitPowerMax(unit)
    if IsSecret(power) or IsSecret(powerMax) then return nil end
    if not powerMax or powerMax == 0 then return 0 end
    return (power / powerMax) * 100
end

-- Varre as auras de uma unidade e devolve a primeira cujo nome contem 'auraName'.
-- filter: "HELPFUL" (buffs) ou "HARMFUL" (debuffs).
local function FindAura(unit, filter, matcher)
    if not (C_UnitAuras and C_UnitAuras.GetAuraDataByIndex) then return nil end
    for i = 1, 255 do
        local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, filter)
        if not ok or not aura then return nil end
        local good, hit = pcall(matcher, aura)
        if good and hit then return aura end
    end
    return nil
end

local function NameMatcher(auraName)
    return function(aura)
        local name = aura.name
        if not name or IsSecret(name) then return false end
        return string.find(name, auraName, 1, true) ~= nil
    end
end

-- auraName = NOME da aura (ex: "Hunter's Mark").
function Core.HasBuff(unit, auraName)
    return FindAura(unit, "HELPFUL", NameMatcher(auraName)) ~= nil
end

function Core.HasDebuff(unit, auraName)
    return FindAura(unit, "HARMFUL", NameMatcher(auraName)) ~= nil
end

-- Contagem de stacks (aura.applications). 0 se a aura nao existe ou se stacks for nil/0/secret.
function Core.GetDebuffStacks(unit, auraName)
    local aura = FindAura(unit, "HARMFUL", NameMatcher(auraName))
    if not aura then return 0 end
    local stacks = aura.applications
    if not stacks or IsSecret(stacks) or type(stacks) ~= "number" or stacks <= 0 then
        return 0
    end
    return stacks
end

-- Detecta debuff pelo TIPO (Magic/Curse/Disease/Poison) via aura.dispelName.
function Core.HasDebuffOfType(unit, debuffType)
    local aura = FindAura(unit, "HARMFUL", function(a)
        local dtype = a.dispelName
        if not dtype or IsSecret(dtype) then return false end
        return dtype == debuffType
    end)
    return aura ~= nil
end

-- Devolve o spellID de um feitico CONHECIDO pelo nome (ou nil).
function Core.FindSpellId(spellName)
    if not spellName or not (C_Spell and C_Spell.GetSpellInfo) then return nil end
    local ok, info = pcall(C_Spell.GetSpellInfo, spellName)
    if not ok or type(info) ~= "table" then return nil end
    local id = info.spellID
    if not id then return nil end
    if C_SpellBook and C_SpellBook.IsSpellKnown then
        local knownOk, isKnown = pcall(C_SpellBook.IsSpellKnown, id)
        if knownOk and not isKnown then
            return nil
        end
    end
    return id
end

-- Pronto para uso: conhecido, fora de cooldown (inclui GCD), usavel e com recurso.
function Core.Ready(spellName)
    local id = Core.FindSpellId(spellName)
    if not id then return false end

    if C_Spell and C_Spell.GetSpellCooldown then
        local ok, cd = pcall(C_Spell.GetSpellCooldown, id)
        if ok and type(cd) == "table" then
            if cd.isActive then return false end
            if cd.duration and cd.duration > 0 and cd.startTime and cd.startTime > 0 then
                return false
            end
        end
    end

    if C_Spell and C_Spell.IsSpellUsable then
        local ok, usable, insufficientPower = pcall(C_Spell.IsSpellUsable, id)
        if ok and usable and not insufficientPower then return true end
    end
    return false
end

-- Nome do feitico num slot de barra de acao.
function Core.GetActionName(slot)
    if not slot then return nil end
    if not (C_ActionBar and C_ActionBar.HasAction and C_ActionBar.GetSpell) then return nil end
    if not (C_Spell and C_Spell.GetSpellName) then return nil end
    if not C_ActionBar.HasAction(slot) then return nil end
    local spellID = C_ActionBar.GetSpell(slot)
    if not spellID then return nil end
    return C_Spell.GetSpellName(spellID)
end

-- ==========================================
-- [4] UI FRAMEWORK — PAINEL TABULADO REUTILIZÁVEL
-- ==========================================
function UI.CreatePanel(panelTitle, db, tabDefs)
    local panel = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
    panel:SetSize(420, 360)
    panel:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    panel:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 }
    })
    panel:SetMovable(true)
    panel:EnableMouse(true)
    panel:RegisterForDrag("LeftButton")
    panel:SetScript("OnDragStart", function(self) self:StartMoving() end)
    panel:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
    panel:Hide()

    local closeBtn = CreateFrame("Button", nil, panel, "UIPanelCloseButton")
    closeBtn:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -4, -4)

    local titleText = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    titleText:SetPoint("TOP", panel, "TOP", 0, -16)
    titleText:SetText(panelTitle)

    panel.tabs = {}
    panel.contents = {}

    local lastTabButton = nil

    for idx = 1, #tabDefs do
        local def = tabDefs[idx]

        local content = CreateFrame("Frame", nil, panel)
        content:SetPoint("TOPLEFT", panel, "TOPLEFT", 16, -50)
        content:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -16, 16)
        content:Hide()
        panel.contents[idx] = content

        if def.build then
            def.build(content, db)
        end

        local tabBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
        tabBtn:SetSize(90, 22)
        tabBtn:SetText(def.title)
        if lastTabButton then
            tabBtn:SetPoint("LEFT", lastTabButton, "RIGHT", 4, 0)
        else
            tabBtn:SetPoint("TOPLEFT", panel, "TOPLEFT", 16, -40)
        end
        lastTabButton = tabBtn

        tabBtn.tabIndex = idx
        tabBtn:SetScript("OnClick", function(self)
            UI.SelectTab(panel, self.tabIndex)
        end)
        panel.tabs[idx] = tabBtn
    end

    UI.SelectTab(panel, 1)
    return panel
end

function UI.SelectTab(panel, index)
    if not panel or not panel.contents then return end
    for i = 1, #panel.contents do
        if i == index then
            panel.contents[i]:Show()
        else
            panel.contents[i]:Hide()
        end
    end
end

function UI.TogglePanel(panel)
    if not panel then return end
    if panel:IsShown() then
        panel:Hide()
    else
        panel:Show()
    end
end

function UI.CreateToggle(parent, name, label, x, y, getValue, setValue)
    local check = CreateFrame("CheckButton", name, parent, "UICheckButtonTemplate")
    check:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    local labelFS = name and _G[name .. "Text"] or check.Text
    if labelFS then
        labelFS:SetText(label)
    end
    check:SetChecked(getValue() and true or false)
    check:SetScript("OnClick", function(self)
        setValue(self:GetChecked() and true or false)
    end)
    return check
end

function UI.CreateSlider(parent, name, label, x, y, min, max, step, getValue, setValue, defaultValue)
    local slider = CreateFrame("Slider", name, parent, "OptionsSliderTemplate")
    slider:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    slider:SetSize(180, 16)
    slider:SetMinMaxValues(min, max)
    slider:SetValueStep(step)
    if slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(true) end
    slider:SetOrientation("HORIZONTAL")

    if name and _G[name .. "Low"] then _G[name .. "Low"]:SetText(tostring(min)) end
    if name and _G[name .. "High"] then _G[name .. "High"]:SetText(tostring(max)) end

    local initial = getValue()
    if name and _G[name .. "Text"] then
        _G[name .. "Text"]:SetText(label .. ": " .. tostring(initial))
    end
    slider:SetValue(initial)

    slider:SetScript("OnValueChanged", function(self, val)
        setValue(val)
        if name and _G[name .. "Text"] then
            _G[name .. "Text"]:SetText(label .. ": " .. tostring(val))
        end
    end)

    if defaultValue then
        slider:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(label)
            GameTooltip:AddLine("Padrão recomendado: " .. tostring(defaultValue), 1, 1, 1)
            GameTooltip:Show()
        end)
        slider:SetScript("OnLeave", function()
            GameTooltip:Hide()
        end)
    end

    return slider
end

function UI.CreatePersistentAlert(text, x, y)
    local frame = CreateFrame("Frame", nil, UIParent)
    frame:SetSize(340, 24)
    frame:SetPoint("TOP", UIParent, "TOP", x, y)
    frame:Hide()

    local fs = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    fs:SetAllPoints(frame)
    fs:SetText(text)

    return frame
end

function UI.CreateCycleButton(parent, name, label, x, y, options, getValue, setValue)
    local btn = CreateFrame("Button", name, parent, "UIPanelButtonTemplate")
    btn:SetSize(220, 22)
    btn:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)

    local function Refresh()
        btn:SetText(label .. ": " .. tostring(getValue()))
    end

    btn:SetScript("OnClick", function()
        local current = getValue()
        local idx = 1
        for i = 1, #options do
            if options[i] == current then idx = i; break end
        end
        idx = idx + 1
        if idx > #options then idx = 1 end
        setValue(options[idx])
        Refresh()
    end)

    Refresh()
    return btn
end

-- ==========================================
-- [5] PAINEL PRÓPRIO DO CORE (/agcore)
-- ==========================================
local corePanel = nil

local function GetAddOnNameAndTitle(index)
    local ok, a, b = pcall(C_AddOns.GetAddOnInfo, index)
    if not ok then return nil, nil end
    if type(a) == "table" then
        return a.name, a.title
    end
    if type(a) == "string" then
        return a, b
    end
    return nil, nil
end

local function BuildGeneralTab(content, db)
    local debugCheck = CreateFrame("CheckButton", "ArgentisCore_DebugCheck", content, "UICheckButtonTemplate")
    debugCheck:SetPoint("TOPLEFT", content, "TOPLEFT", 4, -4)
    local debugLabel = _G["ArgentisCore_DebugCheckText"] or debugCheck.Text
    if debugLabel then debugLabel:SetText("Debug Mode") end
    debugCheck:SetChecked(db.Debug and true or false)
    debugCheck:SetScript("OnClick", function(self)
        db.Debug = self:GetChecked() and true or false
        Core.Debug = db.Debug
    end)

    local header = content:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    header:SetPoint("TOPLEFT", content, "TOPLEFT", 4, -34)
    header:SetText("Módulos Argentis:")

    if C_AddOns and C_AddOns.GetNumAddOns and C_AddOns.GetAddOnInfo and C_AddOns.IsAddOnLoaded then
        local total = C_AddOns.GetNumAddOns()
        local yOffset = -50
        local found = false

        for i = 1, total do
            local name, title = GetAddOnNameAndTitle(i)
            if type(name) == "string" and string.find(name, "^Argentis") then
                found = true
                local loadedOk, loaded = pcall(C_AddOns.IsAddOnLoaded, i)
                local statusText = "|cffff0000Inativo|r"
                if loadedOk and loaded then statusText = "|cff00ff00Ativo|r" end

                local line = content:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                line:SetPoint("TOPLEFT", content, "TOPLEFT", 8, yOffset)
                line:SetText((title or name) .. "  " .. statusText)
                yOffset = yOffset - 14

                local cmd = Core.ModuleCommands[name]
                if cmd then
                    local cmdLine = content:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
                    cmdLine:SetPoint("TOPLEFT", content, "TOPLEFT", 14, yOffset)
                    cmdLine:SetText("Comando para config: |cffffffff" .. cmd .. "|r")
                    yOffset = yOffset - 14
                end

                yOffset = yOffset - 6
            end
        end

        if not found then
            local none = content:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
            none:SetPoint("TOPLEFT", content, "TOPLEFT", 8, yOffset)
            none:SetText("Nenhum outro módulo encontrado.")
        end
    else
        local warn = content:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        warn:SetPoint("TOPLEFT", content, "TOPLEFT", 8, -50)
        warn:SetText("(API de AddOns indisponível neste client)")
    end
end

SLASH_AGCORE1 = "/agcore"
SlashCmdList["AGCORE"] = function()
    if not corePanel then
        ArgentisCoreDB = ArgentisCoreDB or { Debug = false }
        corePanel = UI.CreatePanel("Argentis Core", ArgentisCoreDB, {
            { title = "Geral", build = BuildGeneralTab }
        })
    end
    UI.TogglePanel(corePanel)
end

-- ==========================================
-- [6] DISPATCHER CENTRAL "/ag <modulo>"
-- ==========================================
SLASH_AG1 = "/ag"
SlashCmdList["AG"] = function(msg)
    msg = string.lower(msg or "")
    local handler = Core.PanelCommands[msg]
    if handler then
        handler()
        return
    end

    DEFAULT_CHAT_FRAME:AddMessage("|cff32CD32[Argentis]|r Uso: /ag <modulo>")
    for key in pairs(Core.PanelCommands) do
        DEFAULT_CHAT_FRAME:AddMessage("  /ag " .. key)
    end
end
