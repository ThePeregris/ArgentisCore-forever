-- [[ Argentis |cff32CD32CORE|r ]]
-- Author:  ThePeregris
-- Version: 1.13-forever (port do 1.12 para o cliente do WoW Forever)
-- Target:  WoW Forever (UI da familia Mainline, Lua 5.1, Interface 16001)
--
-- Mudancas em relacao ao 1.12 (Vanilla / Lua 5.0):
--   * Scripts recebem (self, event, ...) - nao existem mais 'this', 'event', 'arg1' globais.
--   * SetBackdrop exige o template "BackdropTemplate".
--   * UnitMana/UnitManaMax -> UnitPower/UnitPowerMax.
--   * UnitBuff/UnitDebuff (textura) -> C_UnitAuras.GetAuraDataByIndex (busca por NOME).
--   * GetSpellName/GetSpellCooldown/IsUsableSpell -> C_Spell.*  (cooldown agora e' uma tabela).
--   * GetNumAddOns/GetAddOnInfo/IsAddOnLoaded -> C_AddOns.*
--   * HasAction + tooltip scanner -> C_ActionBar.HasAction / C_ActionBar.GetSpell.
--   * table.getn / getglobal -> '#' / _G[...].
--   * StartAttack/AttackTarget: a documentacao oficial nao as marca como restritas, mas o
--     /startattack da Blizzard e' um comando seguro; por precaucao o Core nao as chama.
--     Use /startattack em macros.
--   * Valores "secret" (auras em combate restrito) sao tratados com issecretvalue + pcall.

Argentis = Argentis or {}
Argentis.Core = Argentis.Core or {}
Argentis.UI = Argentis.UI or {}

local Core = Argentis.Core
local UI = Argentis.UI

Core.IsAttacking = false
Core.Debug = false

local function IsSecret(value)
    return issecretvalue ~= nil and issecretvalue(value)
end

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
-- StartAttack()/AttackTarget(): a documentacao oficial do Forever NAO as marca como
-- restritas, mas o /startattack da Blizzard e' registrado como comando seguro e eu
-- nao consegui confirmar se um addon pode chama-las. Por precaucao o Core nao as
-- chama. O /startattack nativo ja inicia o ataque sem alternar (toggle), entao nao
-- ha necessidade de um wrapper: use-o direto em macros.
-- A funcao abaixo e' mantida so por compatibilidade com modulos antigos.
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
-- Em contextos restritos de combate, os dados podem vir como "secret"; nesse caso
-- a funcao devolve nil (desconhecido) em vez de gerar erro.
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

-- auraName = NOME da aura (ex: "Hunter's Mark"). Texturas nao funcionam mais:
-- aura.icon agora e' um numero (fileID), nao um caminho de arquivo.
function Core.HasBuff(unit, auraName)
    return FindAura(unit, "HELPFUL", NameMatcher(auraName)) ~= nil
end

function Core.HasDebuff(unit, auraName)
    return FindAura(unit, "HARMFUL", NameMatcher(auraName)) ~= nil
end

-- Contagem de stacks (aura.applications). 0 se a aura nao existe.
function Core.GetDebuffStacks(unit, auraName)
    local aura = FindAura(unit, "HARMFUL", NameMatcher(auraName))
    if not aura then return 0 end
    local stacks = aura.applications
    if not stacks or IsSecret(stacks) or stacks == 0 then return 1 end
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
    if not (C_Spell and C_Spell.GetSpellInfo) then return nil end
    local info = C_Spell.GetSpellInfo(spellName)
    local id = info and info.spellID
    if not id then return nil end
    if C_SpellBook and C_SpellBook.IsSpellKnown and not C_SpellBook.IsSpellKnown(id) then
        return nil
    end
    return id
end

-- Pronto para uso: conhecido, fora de cooldown (inclui GCD), usavel e com recurso.
function Core.Ready(spellName)
    local id = Core.FindSpellId(spellName)
    if not id then return false end

    local cd = C_Spell.GetSpellCooldown(id)
    if cd and cd.isActive then return false end -- isActive nunca e' "secret"

    local usable, insufficientPower = C_Spell.IsSpellUsable(id)
    if usable and not insufficientPower then return true end
    return false
end

-- Nome do feitico num slot de barra de acao. Nao usa mais tooltip scanner
-- (tooltips podem devolver valores "secret"). Slots de macro/item retornam nil.
function Core.GetActionName(slot)
    if not C_ActionBar.HasAction(slot) then return nil end
    local spellID = C_ActionBar.GetSpell(slot)
    if not spellID then return nil end
    return C_Spell.GetSpellName(spellID)
end

-- ==========================================
-- [4] UI FRAMEWORK — PAINEL TABULADO REUTILIZÁVEL
-- ==========================================
-- tabDefs = { { title = "Geral", build = function(content, db) ... end }, ... }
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
    for i = 1, #panel.contents do
        if i == index then
            panel.contents[i]:Show()
        else
            panel.contents[i]:Hide()
        end
    end
end

function UI.TogglePanel(panel)
    if panel:IsShown() then
        panel:Hide()
    else
        panel:Show()
    end
end

-- Checkbox reutilizável. 'name' precisa ser único global (o template cria $parentText).
function UI.CreateToggle(parent, name, label, x, y, getValue, setValue)
    local check = CreateFrame("CheckButton", name, parent, "UICheckButtonTemplate")
    check:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    _G[name .. "Text"]:SetText(label)
    check:SetChecked(getValue() and true or false)
    check:SetScript("OnClick", function(self)
        setValue(self:GetChecked() and true or false)
    end)
    return check
end

-- Slider numérico reutilizável. 'name' precisa ser único global.
-- (OptionsSliderTemplate esta em DeprecatedTemplates.xml na UI da Blizzard; se um dia
-- for removido, trocar por MinimalSliderTemplate.)
function UI.CreateSlider(parent, name, label, x, y, min, max, step, getValue, setValue, defaultValue)
    local slider = CreateFrame("Slider", name, parent, "OptionsSliderTemplate")
    slider:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    slider:SetSize(180, 16)
    slider:SetMinMaxValues(min, max)
    slider:SetValueStep(step)
    if slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(true) end
    slider:SetOrientation("HORIZONTAL")

    _G[name .. "Low"]:SetText(tostring(min))
    _G[name .. "High"]:SetText(tostring(max))

    local initial = getValue()
    _G[name .. "Text"]:SetText(label .. ": " .. tostring(initial))
    slider:SetValue(initial)

    slider:SetScript("OnValueChanged", function(self, val)
        setValue(val)
        _G[name .. "Text"]:SetText(label .. ": " .. tostring(val))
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

-- Alerta persistente: fica visível enquanto o chamador mantiver :Show().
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

-- Botão que cicla entre um conjunto fixo de opções (strings).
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

local function BuildGeneralTab(content, db)
    local debugCheck = CreateFrame("CheckButton", "ArgentisCore_DebugCheck", content, "UICheckButtonTemplate")
    debugCheck:SetPoint("TOPLEFT", content, "TOPLEFT", 4, -4)
    _G["ArgentisCore_DebugCheckText"]:SetText("Debug Mode")
    debugCheck:SetChecked(db.Debug and true or false)
    debugCheck:SetScript("OnClick", function(self)
        db.Debug = self:GetChecked() and true or false
        Core.Debug = db.Debug
    end)

    -- Módulos Argentis instalados / ativos (API C_AddOns).
    local header = content:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    header:SetPoint("TOPLEFT", content, "TOPLEFT", 4, -34)
    header:SetText("Módulos Argentis:")

    if C_AddOns and C_AddOns.GetNumAddOns and C_AddOns.GetAddOnInfo and C_AddOns.IsAddOnLoaded then
        local total = C_AddOns.GetNumAddOns()
        local yOffset = -50
        local found = false

        for i = 1, total do
            local name, title = C_AddOns.GetAddOnInfo(i)
            if name and string.find(name, "^Argentis") then
                found = true
                local loaded = C_AddOns.IsAddOnLoaded(i)
                local statusText = "|cffff0000Inativo|r"
                if loaded then statusText = "|cff00ff00Ativo|r" end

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
Core.PanelCommands = Core.PanelCommands or {}
Core.ModuleCommands = Core.ModuleCommands or {}

function Core.RegisterPanelCommand(keyword, toggleFunc)
    Core.PanelCommands[string.lower(keyword)] = toggleFunc
end

function Core.RegisterModuleCommand(addonName, commandText)
    Core.ModuleCommands[addonName] = commandText
end

Core.RegisterModuleCommand("ArgentisCore", "/agcore")

-- Preenche recursivamente campos ausentes de 'target' com 'defaults',
-- sem sobrescrever o que já existe.
function Core.ApplyDefaults(target, defaults)
    for k, v in pairs(defaults) do
        if type(v) == "table" then
            if type(target[k]) ~= "table" then target[k] = {} end
            Core.ApplyDefaults(target[k], v)
        else
            if target[k] == nil then target[k] = v end
        end
    end
end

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
