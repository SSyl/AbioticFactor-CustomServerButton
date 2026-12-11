print("=== [Custom Server Button] MOD LOADING ===\n")

local UEHelpers = require("UEHelpers")
local Config = require("../config")
local DEBUG = Config.Debug or false

local SERVER_IP = Config.IP or "127.0.0.1"
local SERVER_PORT = Config.Port or 7777
local SERVER_PASSWORD = Config.Password or ""
local BUTTON_TEXT = Config.ButtonText or "Custom Server Button"
local BUTTON_ICON = Config.Icon

local MENU_BLUEPRINT_PATH = "/Game/Blueprints/Widgets/MenuSystem/"
local PLAY_PAGE_CLASS = "W_MainMenu_Play_C"
local PLAY_PAGE_NAME = "W_MainMenu_Play"
local BUTTON_CLASS_PATH = MENU_BLUEPRINT_PATH .. "W_MainMenuButton.W_MainMenuButton_C"
local BUTTON_CLICK_FUNCTION = MENU_BLUEPRINT_PATH ..
    "W_MainMenuButton.W_MainMenuButton_C:BndEvt__AbioticButton_K2Node_ComponentBoundEvent_0_OnButtonClickedEvent__DelegateSignature"
local PLAY_CONSTRUCT_FUNCTION = MENU_BLUEPRINT_PATH .. "W_MainMenu_Play.W_MainMenu_Play_C:Construct"
local WIDGET_LIBRARY_PATH = "/Script/UMG.Default__WidgetBlueprintLibrary"
local CUSTOM_BUTTON_NAME = "Button_CustomServer"
local ANCHOR_BUTTON_NAME = "Button_ServerBrowser"
local NEXT_ROW_BUTTON_NAME = "Button_Back"

-- Cached references (cleared on gameplay enter)
local CustomServerBtn = CreateInvalidObject()
-- Every widget the mod has ever created. A single cached name can be
-- overwritten by a stale page from a previous menu world, so keep them all.
local CustomButtonNames = {}
local ButtonIconTexture = CreateInvalidObject()
local RegisteredHooks = {}

local function Log(message, level)
    level = level or "info"

    if level == "debug" and not DEBUG then
        return
    end

    local prefix = ""
    if level == "error" then
        prefix = "ERROR: "
    elseif level == "warning" then
        prefix = "WARNING: "
    end

    print("[Custom Server Button] " .. prefix .. tostring(message) .. "\n")
end


local function validateConfig()
    if SERVER_IP and type(SERVER_IP) ~= "string" then
        Log("Invalid server address in config, using 127.0.0.1", "error")
        SERVER_IP = "127.0.0.1"
    end

    if SERVER_PORT and (type(SERVER_PORT) ~= "number" or SERVER_PORT <= 0) then
        Log("Invalid port in config, using 7777", "error")
        SERVER_PORT = 7777
    end
end

validateConfig()

local function ConvertColor(colorConfig, defaultR, defaultG, defaultB)
    if not colorConfig or type(colorConfig) ~= "table" then
        return { R = defaultR / 255, G = defaultG / 255, B = defaultB / 255, A = 1.0 }
    end
    return {
        R = (tonumber(colorConfig.R) or defaultR) / 255,
        G = (tonumber(colorConfig.G) or defaultG) / 255,
        B = (tonumber(colorConfig.B) or defaultB) / 255,
        A = 1.0
    }
end

local BUTTON_TEXT_COLOR = ConvertColor(Config.TextColor, 42, 255, 45)

-- Clear cached references when entering gameplay (menu widgets destroyed)
RegisterInitGameStatePreHook(function()
    CustomServerBtn = CreateInvalidObject()
    ButtonIconTexture = CreateInvalidObject()
end)


local function IsLiveObject(object)
    if not object then
        return false
    end
    local ok, valid = pcall(function() return object:IsValid() end)
    return ok and valid
end

local function GetFullName(object)
    if not IsLiveObject(object) then
        return ""
    end
    local ok, fullName = pcall(function() return object:GetFullName() end)
    if ok and fullName then
        return fullName
    end
    return ""
end

local function GetProperty(object, propertyName)
    if not IsLiveObject(object) then
        return nil
    end
    local ok, value = pcall(function() return object[propertyName] end)
    if ok then
        return value
    end
    return nil
end

local function FindLiveWidget(className)
    local ok, objects = pcall(FindAllOf, className)
    if not ok or not objects then
        return nil
    end

    for _, object in ipairs(objects) do
        if IsLiveObject(object) then
            local fullName = GetFullName(object)
            if fullName ~= "" and not fullName:find("Default__", 1, true) and fullName:find("/Engine/Transient", 1, true) then
                return object
            end
        end
    end
    return nil
end

local function FindWidgetByName(className, widgetName, ownerName)
    local ok, objects = pcall(FindAllOf, className)
    if not ok or not objects then
        return nil
    end

    for _, object in ipairs(objects) do
        if IsLiveObject(object) then
            local fullName = GetFullName(object)
            if fullName:find(widgetName, 1, true) and (not ownerName or fullName:find(ownerName, 1, true)) and fullName:find("/Engine/Transient", 1, true) then
                return object
            end
        end
    end
    return nil
end

local function GetSlot(widget)
    local slot = GetProperty(widget, "Slot")
    if IsLiveObject(slot) then
        return slot
    end
    return nil
end

local function GetSlotPosition(slot)
    if not IsLiveObject(slot) then
        return nil
    end
    local ok, position = pcall(function() return slot:GetPosition() end)
    if ok and type(position) == "table" then
        return position
    end
    return nil
end

local function GetButtonTextString(widget)
    local text = GetProperty(widget, "ButtonText")
    if not text then
        return nil
    end

    local TextLibrary = UEHelpers.GetKismetTextLibrary()
    if not IsLiveObject(TextLibrary) then
        return nil
    end

    local ok, result = pcall(function() return TextLibrary:Conv_TextToString(text) end)
    if ok and result then
        return tostring(result)
    end
    return nil
end

local function IsCustomButton(widget)
    if not IsLiveObject(widget) then
        return false
    end
    local fullName = GetFullName(widget)
    if CustomButtonNames[fullName] then
        return true
    end
    if fullName:find(CUSTOM_BUTTON_NAME, 1, true) then
        return true
    end
    return GetButtonTextString(widget) == BUTTON_TEXT
end

local function FindCustomChild(parent)
    local ok, count = pcall(function() return parent:GetChildrenCount() end)
    if not ok or not count then
        return nil
    end

    for index = 0, count - 1 do
        local childOk, child = pcall(function() return parent:GetChildAt(index) end)
        if childOk and IsCustomButton(child) then
            return child
        end
    end
    return nil
end

-- Vertical distance from the anchor to the blank row between it and the next button
local function GetRowOffset(anchorSlot)
    local anchorPosition = GetSlotPosition(anchorSlot)
    if anchorPosition then
        local nextRow = FindWidgetByName("W_MainMenuButton_C", NEXT_ROW_BUTTON_NAME, PLAY_PAGE_NAME)
        local nextPosition = GetSlotPosition(GetSlot(nextRow))
        if nextPosition then
            local step = nextPosition.Y - anchorPosition.Y
            if step > 8 then
                -- The gap is two rows wide, so half of it is the blank row
                return step * 0.5
            end
        end
    end

    local ok, layout = pcall(function() return anchorSlot:GetLayout() end)
    if ok and type(layout) == "table" and layout.Offsets then
        local height = (layout.Offsets.Bottom or 0) - (layout.Offsets.Top or 0)
        if height > 8 then
            return height + 4
        end
    end

    return 64.0
end

local function PositionSlot(slot, anchor)
    local anchorSlot = GetSlot(anchor)
    if not anchorSlot then
        Log("Anchor slot not found", "debug")
        return
    end

    local offset = GetRowOffset(anchorSlot)
    local anchorPosition = GetSlotPosition(anchorSlot)
    if anchorPosition then
        pcall(function() slot:SetPosition({ X = anchorPosition.X, Y = anchorPosition.Y + offset }) end)
    end

    local anchorsOk, anchors = pcall(function() return anchorSlot:GetAnchors() end)
    if anchorsOk then
        pcall(function() slot:SetAnchors(anchors) end)
    end

    local alignmentOk, alignment = pcall(function() return anchorSlot:GetAlignment() end)
    if alignmentOk then
        pcall(function() slot:SetAlignment(alignment) end)
    end

    local sizeOk, size = pcall(function() return anchorSlot:GetSize() end)
    if sizeOk then
        pcall(function() slot:SetSize(size) end)
    end

    Log("Positioned button between rows (offset " .. tostring(offset) .. ")", "debug")
end

local function FindPlayPage()
    return FindLiveWidget(PLAY_PAGE_CLASS)
end

local function FindAnchorButton(playPage)
    local anchor = GetProperty(playPage, ANCHOR_BUTTON_NAME)
    if IsLiveObject(anchor) then
        return anchor
    end

    anchor = FindWidgetByName("W_MainMenuButton_C", ANCHOR_BUTTON_NAME, PLAY_PAGE_NAME)
    if IsLiveObject(anchor) then
        return anchor
    end

    return nil
end

-- Use the engine's own widget factory when possible: it initializes the widget
-- tree properly, which a bare StaticConstructObject does not do.
local function CreateButtonWidget(playPage)
    local ButtonClass = StaticFindObject(BUTTON_CLASS_PATH)
    if not IsLiveObject(ButtonClass) then
        Log("Button class not found", "error")
        return nil
    end

    local WidgetLibrary = StaticFindObject(WIDGET_LIBRARY_PATH)
    if IsLiveObject(WidgetLibrary) then
        local playerController = UEHelpers.GetPlayerController()
        if IsLiveObject(playerController) then
            local ok, widget = pcall(function()
                return WidgetLibrary:Create(playPage, ButtonClass, playerController)
            end)
            if ok and IsLiveObject(widget) then
                Log("Created button via WidgetBlueprintLibrary", "debug")
                return widget
            end
        end
    end

    Log("Falling back to StaticConstructObject", "debug")
    local button = StaticConstructObject(ButtonClass, playPage, FName(CUSTOM_BUTTON_NAME))
    if IsLiveObject(button) then
        return button
    end

    Log("Failed to create button", "error")
    return nil
end

local function SetupButton(btn)
    if BUTTON_ICON and BUTTON_ICON ~= "" then
        if not IsLiveObject(ButtonIconTexture) then
            local texture = StaticFindObject("/Game/Textures/GUI/Icons/" .. BUTTON_ICON .. "." .. BUTTON_ICON)
            if IsLiveObject(texture) then
                ButtonIconTexture = texture
            end
        end
        if IsLiveObject(ButtonIconTexture) then
            pcall(function() btn.Icon = ButtonIconTexture end)
        end
    end

    pcall(function() btn.RenderTransform.Scale = { X = 0.8, Y = 0.8 } end)
    pcall(function() btn.DefaultTextColor = BUTTON_TEXT_COLOR end)

    -- The button widget formats its label from ButtonText. Set the property
    -- before the widget is added; the label itself is rebuilt after the add,
    -- because adding the widget runs its Construct and resets the text block.
    pcall(function() btn.ButtonText = FText(BUTTON_TEXT) end)
end

local function CreateButton(pageHint)
    local playPage = pageHint
    if not IsLiveObject(playPage) then
        playPage = FindPlayPage()
    end
    if not playPage then
        Log("Play page not found", "debug")
        return nil
    end

    local anchor = FindAnchorButton(playPage)
    if not anchor then
        Log("Server browser button not found", "warning")
        return nil
    end

    local parentOk, parent = pcall(function() return anchor:GetParent() end)
    if not parentOk or not IsLiveObject(parent) then
        Log("Anchor button has no parent panel", "warning")
        return nil
    end

    local existing = FindCustomChild(parent)
    if IsLiveObject(existing) then
        CustomServerBtn = existing
        CustomButtonNames[GetFullName(existing)] = true
        return existing
    end

    local btn = CreateButtonWidget(playPage)
    if not btn then
        return nil
    end

    SetupButton(btn)

    local slot = nil
    local addOk, result = pcall(function() return parent:AddChildToCanvas(btn) end)
    if addOk and IsLiveObject(result) then
        slot = result
    end
    if not slot then
        addOk, result = pcall(function() return parent:AddChild(btn) end)
        if addOk and IsLiveObject(result) then
            slot = result
        end
    end

    if not slot then
        Log("Failed to add button to " .. GetFullName(parent), "error")
        return nil
    end

    PositionSlot(slot, anchor)

    pcall(function() btn:ChangeLabelText() end)
    local labelOk, labelText = pcall(function() return btn.ButtonLabelText end)
    if labelOk and IsLiveObject(labelText) then
        pcall(function() labelText:SetText(FText(BUTTON_TEXT)) end)
    end

    CustomServerBtn = btn
    CustomButtonNames[GetFullName(btn)] = true
    Log("Added custom server button to " .. GetFullName(parent), "debug")
    return btn
end

local function ConnectToServer()
    local worldContext = nil

    local Master = FindLiveWidget("W_MainMenu_Master_C")
    if Master then
        local serverBrowser = GetProperty(Master, "W_ServerBrowser")
        if IsLiveObject(serverBrowser) then
            worldContext = serverBrowser
        end
    end
    if not worldContext then
        worldContext = FindLiveWidget("W_ServerBrowser_C")
    end
    if not worldContext then
        worldContext = FindPlayPage()
    end

    if not worldContext then
        Log("No world context found for connect command", "error")
        return
    end

    local KismetSystemLibrary = UEHelpers.GetKismetSystemLibrary()
    if not IsLiveObject(KismetSystemLibrary) then
        Log("KismetSystemLibrary not found", "error")
        return
    end

    local cmd = "open " .. SERVER_IP .. ":" .. tostring(SERVER_PORT)
    if SERVER_PASSWORD ~= "" then
        cmd = cmd .. "?pw=" .. SERVER_PASSWORD
    end

    Log("Connecting to " .. SERVER_IP .. ":" .. tostring(SERVER_PORT))
    pcall(function()
        KismetSystemLibrary:ExecuteConsoleCommand(worldContext, cmd, nil)
    end)
end

local function RegisterHookWithRetry(path, callback, retries)
    if RegisteredHooks[path] then
        return true
    end

    local success, errorMsg = pcall(RegisterHook, path, callback)
    if success then
        RegisteredHooks[path] = true
        Log("Registered hook: " .. path, "debug")
        return true
    end

    Log("Hook registration failed: " .. tostring(errorMsg), "debug")
    if retries and retries > 0 then
        ExecuteWithDelay(2000, function()
            RegisterHookWithRetry(path, callback, retries - 1)
        end)
    end
    return false
end

-- Add the button after the Play page has finished constructing. Creating a
-- widget re-entrantly from inside Construct leaves it in a half-built state.
local function ScheduleButtonCreation(pageHint, attempts)
    attempts = attempts or 20
    ExecuteWithDelay(500, function()
        local function try(remaining)
            if CreateButton(pageHint) or remaining <= 0 then
                return
            end
            ExecuteWithDelay(250, function()
                try(remaining - 1)
            end)
        end
        try(attempts)
    end)
end

-- The page passed by Construct is the exact live instance. Looking it up by
-- class can return a stale page from a previous menu world until GC runs.
RegisterHookWithRetry(PLAY_CONSTRUCT_FUNCTION, function(Context)
    local playPage = Context:get()
    if not IsLiveObject(playPage) then
        return
    end
    ScheduleButtonCreation(playPage)
end, 10)

-- Fallback trigger and click handling for our own button
RegisterHookWithRetry(BUTTON_CLICK_FUNCTION, function(Context)
    local btn = Context:get()
    if not IsLiveObject(btn) then
        return
    end

    Log("Clicked: " .. GetFullName(btn), "debug")

    if IsCustomButton(btn) then
        ConnectToServer()
    end
end, 10)

Log("Mod loaded", "debug")
