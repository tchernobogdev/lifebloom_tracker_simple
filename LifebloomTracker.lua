local LIFEBLOOM_ID = 33763
local defaults = {
    threshold = 4.5,
    sound = 8959,       -- "RaidWarning"
    enabled = true,
    countdown = false,  -- if true, speak 5..1 instead of playing the alert sound
}

local tracked = {}      -- [unit] = auraInstanceID
local lastAlert = {}    -- [unit] = GetTime() of last alert (debounce)
local lastSpoken = 0    -- last countdown number announced (0 = none active)
local AnnounceCountdown -- forward declaration; defined after the panel section

local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("UNIT_AURA")
f:RegisterEvent("GROUP_ROSTER_UPDATE")

local function ScanUnit(unit)
    if not UnitExists(unit) then return end
    -- Find Lifebloom cast by player. "PLAYER" filter skips forbidden/secret
    -- auras that would taint spellId comparisons in modern retail.
    local i = 1
    while true do
        local data = C_UnitAuras.GetAuraDataByIndex(unit, i, "HELPFUL|PLAYER")
        if not data then break end
        local ok, match = pcall(function() return data.spellId == LIFEBLOOM_ID end)
        if ok and match then
            tracked[unit] = data.auraInstanceID
            return
        end
        i = i + 1
    end
    tracked[unit] = nil
end

f:SetScript("OnEvent", function(self, event, arg1, ...)
    if event == "ADDON_LOADED" and arg1 == "LifebloomTracker" then
        LBT_Settings = LBT_Settings or {}
        for k, v in pairs(defaults) do
            if LBT_Settings[k] == nil then LBT_Settings[k] = v end
        end
    elseif event == "UNIT_AURA" then
        ScanUnit(arg1)
    elseif event == "GROUP_ROSTER_UPDATE" then
        wipe(tracked)
        for i = 1, GetNumGroupMembers() do
            local unit = IsInRaid() and ("raid"..i) or ("party"..i)
            ScanUnit(unit)
        end
        ScanUnit("player")
    end
end)

-- Polling loop
local elapsed = 0
f:SetScript("OnUpdate", function(self, e)
    if not LBT_Settings or not LBT_Settings.enabled then return end
    elapsed = elapsed + e
    if elapsed < 0.1 then return end
    elapsed = 0

    local now = GetTime()
    local threshold = LBT_Settings.threshold
    local minRemaining = math.huge

    for unit, instanceID in pairs(tracked) do
        local data = C_UnitAuras.GetAuraDataByAuraInstanceID(unit, instanceID)
        if data and data.expirationTime then
            local remaining = data.expirationTime - now
            if remaining > 0 then
                if remaining < minRemaining then minRemaining = remaining end
                -- Threshold sound only fires when countdown mode is OFF
                if not LBT_Settings.countdown and remaining <= threshold then
                    if not lastAlert[unit] or (now - lastAlert[unit]) > threshold + 1 then
                        PlaySound(LBT_Settings.sound, "Master")
                        lastAlert[unit] = now
                    end
                end
            end
        else
            tracked[unit] = nil
        end
    end

    -- Spoken countdown for the most urgent tracked unit
    if LBT_Settings.countdown and minRemaining > 0 and minRemaining <= 5 then
        local n = math.ceil(minRemaining)
        if n ~= lastSpoken then
            lastSpoken = n
            AnnounceCountdown(n)
        end
    elseif minRemaining == math.huge or minRemaining > 5 then
        lastSpoken = 0
    end
end)

-- Sound options (Blizzard built-in sound kit IDs)
local SOUND_OPTIONS = {
    { id = 8959,  name = "Raid Warning" },
    { id = 8960,  name = "Ready Check" },
    { id = 12867, name = "Alarm Clock 2" },
    { id = 3175,  name = "Map Ping" },
    { id = 5274,  name = "Auction Window Open" },
    { id = 8174,  name = "PvP Flag Taken" },
    { id = 17316, name = "LFG Rewards" },
}

-- Ensure settings exist before building the panel (ADDON_LOADED fires after this file runs)
LBT_Settings = LBT_Settings or {}
-- Migration: collapse old raid/party split into a single threshold + sound
if LBT_Settings.raidThreshold and LBT_Settings.threshold == nil then
    LBT_Settings.threshold = LBT_Settings.raidThreshold
end
if LBT_Settings.raidSound and LBT_Settings.sound == nil then
    LBT_Settings.sound = LBT_Settings.raidSound
end
LBT_Settings.raidThreshold  = nil
LBT_Settings.partyThreshold = nil
LBT_Settings.raidSound      = nil
LBT_Settings.partySound     = nil
for k, v in pairs(defaults) do
    if LBT_Settings[k] == nil then LBT_Settings[k] = v end
end

-- Resolve a usable TTS voice ID. Patch 12.0.0 changed SpeakText so the old
-- (voiceID=0, destination=enum) form silently misroutes the rate/volume args.
local function GetVoiceID()
    if C_TTSSettings and C_TTSSettings.GetVoiceOptionID then
        local id = C_TTSSettings.GetVoiceOptionID(0)  -- 0 = standard voice slot
        if id then return id end
    end
    if C_VoiceChat and C_VoiceChat.GetTtsVoices then
        local voices = C_VoiceChat.GetTtsVoices()
        if voices and voices[1] then return voices[1].voiceID end
    end
    return 0
end

AnnounceCountdown = function(n)
    if not (C_VoiceChat and C_VoiceChat.SpeakText) then return end
    -- Cancel any in-flight or queued speech so we always hear the LATEST number.
    -- Without this, slow voices queue up and the countdown drifts/reorders.
    if C_VoiceChat.StopSpeakingText then
        pcall(C_VoiceChat.StopSpeakingText)
    end
    -- New signature (12.0+): SpeakText(voiceID, text, rate, volume, overlap)
    -- rate=3 finishes a single digit comfortably within the 1s cadence.
    pcall(C_VoiceChat.SpeakText, GetVoiceID(), tostring(n), 3, 100, false)
end

local panel = CreateFrame("Frame", "LBT_ConfigFrame", UIParent, "BasicFrameTemplateWithInset")
panel:SetSize(380, 230)
panel:SetPoint("CENTER")
panel:SetMovable(true)
panel:EnableMouse(true)
panel:RegisterForDrag("LeftButton")
panel:SetScript("OnDragStart", panel.StartMoving)
panel:SetScript("OnDragStop", panel.StopMovingOrSizing)
panel:Hide()
panel.title = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
panel.title:SetPoint("TOP", 0, -6)
panel.title:SetText("Lifebloom Tracker")

-- Threshold slider
local slider = CreateFrame("Slider", "LBT_ThresholdSlider", panel, "OptionsSliderTemplate")
slider:SetPoint("TOPLEFT", 20, -40)
slider:SetSize(200, 16)
slider:SetMinMaxValues(1, 10)
slider:SetValueStep(0.5)
slider:SetObeyStepOnDrag(true)
slider:SetValue(LBT_Settings.threshold)
slider.Low:SetText("1s")
slider.High:SetText("10s")
slider.Text:SetText("Alert threshold: "..LBT_Settings.threshold.."s")
slider:SetScript("OnValueChanged", function(self, val)
    LBT_Settings.threshold = val
    self.Text:SetText("Alert threshold: "..val.."s")
end)

-- Sound dropdown
local dropdown = CreateFrame("Frame", "LBT_SoundDropdown", panel, "UIDropDownMenuTemplate")
dropdown:SetPoint("TOPLEFT", 0, -75)

local function GetSoundName(id)
    for _, s in ipairs(SOUND_OPTIONS) do
        if s.id == id then return s.name end
    end
    return "Unknown"
end

UIDropDownMenu_SetWidth(dropdown, 150)
UIDropDownMenu_SetText(dropdown, GetSoundName(LBT_Settings.sound))
UIDropDownMenu_Initialize(dropdown, function(self, level)
    for _, s in ipairs(SOUND_OPTIONS) do
        local info = UIDropDownMenu_CreateInfo()
        info.text = s.name
        info.func = function()
            LBT_Settings.sound = s.id
            UIDropDownMenu_SetText(dropdown, s.name)
        end
        UIDropDownMenu_AddButton(info)
    end
end)

local soundPreview = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
soundPreview:SetPoint("LEFT", dropdown, "RIGHT", -10, 2)
soundPreview:SetSize(70, 22)
soundPreview:SetText("Preview")
soundPreview:SetScript("OnClick", function()
    PlaySound(LBT_Settings.sound, "Master")
end)

-- Countdown checkbox (mutually exclusive with the sound alert above)
local countdownCheck = CreateFrame("CheckButton", "LBT_CountdownCheck", panel, "UICheckButtonTemplate")
countdownCheck:SetPoint("TOPLEFT", 20, -130)
_G["LBT_CountdownCheckText"]:SetText("Speak countdown (5..1) instead of playing sound")
countdownCheck:SetChecked(LBT_Settings.countdown)
countdownCheck:SetScript("OnClick", function(self)
    LBT_Settings.countdown = self:GetChecked() and true or false
end)

-- Countdown preview button
local countdownPreview = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
countdownPreview:SetPoint("TOPLEFT", 20, -160)
countdownPreview:SetSize(110, 22)
countdownPreview:SetText("Test countdown")
countdownPreview:SetScript("OnClick", function()
    for i = 5, 1, -1 do
        C_Timer.After(5 - i, function() AnnounceCountdown(i) end)
    end
end)

-- Slash command
SLASH_LBT1 = "/lbt"
SlashCmdList["LBT"] = function()
    if panel:IsShown() then panel:Hide() else panel:Show() end
end
