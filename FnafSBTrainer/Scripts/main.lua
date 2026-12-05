local menu = require("ModMenu.ModMenu")
local ue = require("UEHelpers")
local active = {}
local refills = {}
local debugCameraManager
local resetJumpscareGuard
local profileControls = {}
local awardPassByHint
local setBlasterShots
local setFazcamFlashes
local tabs = { "Speler", "Uitrusting", "Freddy", "Wereld", "Camera's", "AI", "Ruin", "Verzamelitems", "Voortgang", "Profielen" }
local cheatClass = "/Script/fnaf9.FNAFCheatManager"

local function valid(object)
    return object ~= nil and object:IsValid()
end

local function requireObject(object, message)
    if not valid(object) then error(message, 0) end
    return object
end

local function player()
    local viewport = requireObject(ue.GetGameViewportClient(), "De gamewereld wordt geladen.")
    local controller = requireObject(ue.GetGameplayStatics():GetPlayerController(viewport, 0),
        "De lokale speler is nog niet beschikbaar.")
    local pawn = requireObject(controller:K2_GetPawn(), "De lokale speler bestuurt nog geen personage.")
    local character = requireObject(StaticFindObject("/Script/fnaf9.FNAFBasePlayerCharacter"),
        "De personageklasse is nog niet geladen.")
    if not pawn:IsA(character) then
        error("De lokale speler bevindt zich in een menu of overgang.", 0)
    end
    return pawn, controller
end

local function subsystem(class, worldScoped)
    local pawn = player()
    local instance = requireObject(worldScoped and pawn:GetWorld() or ue.GetGameInstance(),
        "Geen actieve gamesessie.")
    for _, object in ipairs(FindAllOf(class) or {}) do
        if valid(object) then
            local outer = object:GetOuter()
            if valid(outer) and outer:GetAddress() == instance:GetAddress() then return object end
        end
    end
    error(class .. " is niet geladen in deze sessie.", 0)
end

local function inventory()
    return subsystem("FNAFInventorySystem")
end

local function cheatManager()
    local _, controller = player()
    local class = requireObject(StaticFindObject(cheatClass), "FNAF-cheatmanager ontbreekt.")
    local manager = controller.CheatManager
    if not valid(manager) or not manager:IsA(class) then
        manager = requireObject(StaticConstructObject(class, controller), "Cheatmanager kon niet starten.")
        controller.CheatManager = manager
    end
    return manager
end

local function setStatus(message)
    for _, tab in ipairs(tabs) do
        menu.SetLabel("status_" .. tab, "message", tostring(message))
    end
end

local function report(message)
    print("[FnafSBTrainer] " .. tostring(message) .. "\n")
    setStatus(message)
end

local function run(label, action)
    local ok, result = pcall(action)
    report(ok and (result or label .. " uitgevoerd.") or tostring(result))
    return ok
end

local function button(id, label, action)
    return { type = "button", id = id, label = label,
        onClick = function() run(label, action) end }
end

local function row(...)
    return { type = "row", items = { ... } }
end

local function number(id, label, default, min, max)
    return { type = "number", id = id, label = label,
        default = default, min = min, max = max, integer = true }
end

local function toggle(section, id, label, target, read, write, value)
    return { type = "checkbox", id = id, label = label, default = false, saveInProfile = true,
        onChange = function(enabled)
            local ok = run(label .. (enabled and " aan" or " uit"), function()
                if enabled then
                    local object = target()
                    object = requireObject(object, "Onderdeel is niet beschikbaar.")
                    local previous = read(object)
                    write(object, value, previous)
                    active[id] = { object = object, previous = previous, write = write, section = section }
                else
                    local entry = active[id]
                    if not entry then return end
                    if valid(entry.object) then entry.write(entry.object, entry.previous) end
                    active[id] = nil
                end
            end)
            if not ok then menu.Set(section, id, active[id] ~= nil) end
        end }
end

local function flag(section, id, label, target, property)
    return toggle(section, id, label, target,
        function(object) return object[property] end,
        function(object, value) object[property] = value end, true)
end

local function resetEffects()
    if resetJumpscareGuard then resetJumpscareGuard() end
    for id, entry in pairs(refills) do
        refills[id] = nil
        menu.Set(entry.section, id, false)
    end
    for id, entry in pairs(active) do
        if valid(entry.object) then entry.write(entry.object, entry.previous) end
        active[id] = nil
        menu.Set(entry.section, id, false)
    end
end

local function currentMap(pawn)
    return pawn:GetWorld():GetFullName()
end

local function location(pawn)
    pawn = pawn or player()
    local position = pawn:K2_GetActorLocation()
    return { X = position.X, Y = position.Y, Z = position.Z }
end

local function nearbyDoor()
    local pawn = player()
    local here = location()
    local nearest, best = nil, 450 ^ 2
    for _, door in ipairs(FindAllOf("DoorComponent") or {}) do
        if valid(door) and door:HasDoorInitialized() then
            local owner = door:GetOwner()
            if valid(owner) and owner:GetWorld():GetAddress() == pawn:GetWorld():GetAddress() then
                local point = owner:K2_GetActorLocation()
                local distance = (point.X - here.X)^2 + (point.Y - here.Y)^2 + (point.Z - here.Z)^2
                if distance < best then nearest, best = door, distance end
            end
        end
    end
    return requireObject(nearest, "Geen geladen deur binnen 4,5 meter.")
end

local function register(id, title, tab, items)
    for index, item in ipairs(items) do
        if item.type == "button" then items[index] = row(item) end
        for _, control in ipairs(item.items or { item }) do
            if control.saveInProfile then
                profileControls[#profileControls + 1] = {
                    section = id, id = control.id, onChange = control.onChange,
                    profileKey = (control.profileSection or id) .. "." .. control.id,
                }
            end
        end
    end
    menu.Register({ id = id, title = title, tab = tab, items = items })
end

local function rgba(red, green, blue, alpha)
    return { R = red, G = green, B = blue, A = alpha or 1.0 }
end

local text = rgba(0.82, 0.56, 1)
local muted = rgba(0.66, 0.43, 0.81)
local violet = text
local pink = rgba(1, 0.20, 0.64)
local panel = rgba(0.014, 0.008, 0.037, 0.96)
local field = rgba(0.050, 0.027, 0.096)
local buttonBg = rgba(0.065, 0.029, 0.121)
local selected = rgba(0.28, 0.032, 0.24)

-- The shell and input handling remain ModMenu's. These modules are loaded
-- per Lua mod, so the presentation changes apply only to this trainer.
local function applyMenuChrome()
    local umg = package.loaded["ModMenu.core.umg"]
    local dock = package.loaded["ModMenu.shell.dock"]
    local tabBar = package.loaded["ModMenu.shell.tabs"]
    if not (umg and dock and tabBar) then return end

    dock.BuildChrome = function(state, content)
        local titleRow = content:GetChildAt(0)
        local title = titleRow:GetChildAt(0)
        umg.StyleText(title, state.config.fontTitle, text)
        local hint = content:GetChildAt(1)
        umg.StyleText(hint, state.config.fontHint, muted)
        umg.SetLabelText(hint, "Insert / Sluiten")
    end

    tabBar.BuildStrip = function(state, content, suffix)
        tabBar.Ensure(state)
        umg.AddSpacer(content, "TrainerNavGap_" .. suffix, 18)
        local navigationRow
        for index, name in ipairs(state.config.tabs) do
            local widgetName = "TrainerNav_" .. index .. "_" .. suffix
            if (index - 1) % 5 == 0 then
                navigationRow = umg.Construct("/Script/UMG.HorizontalBox", content, widgetName .. "_Row")
                if index > 1 then umg.AddSpacer(content, widgetName .. "_Gap", 5) end
                content:AddChildToVerticalBox(navigationRow)
            end
            local activeTab = state.activeTab == name
            local widget, label = umg.CreateTextButton(navigationRow, widgetName, name,
                activeTab and selected or buttonBg, activeTab and text or violet, 19)
            pcall(function() widget:SetPadding({ Left = 5, Top = 5, Right = 5, Bottom = 5 }) end)
            local slot = navigationRow:AddChildToHorizontalBox(widget)
            pcall(function()
                slot:SetSize({ SizeRule = 1, Value = 1 })
                slot:SetPadding({ Left = 0, Top = 0, Right = 5, Bottom = 0 })
            end)
            table.insert(state.liveControls, {
                kind = "tab", widget = widget, label = label, tabId = name,
            })
        end
        local divider = umg.Construct("/Script/UMG.SizeBox", content, "TrainerNavDivider_" .. suffix)
        pcall(function() divider:SetHeightOverride(2) end)
        local line = umg.Construct("/Script/UMG.Border", divider, "TrainerNavLine_" .. suffix)
        pcall(function() line:SetBrushColor(pink) end)
        divider:SetContent(line)
        content:AddChildToVerticalBox(divider)
    end
end

applyMenuChrome()

menu.Init({
    title = "mvleest-code trainer", instanceId = "FnafSBTrainer",
    key = Key.INSERT or 0x2D, keyHint = "Insert",
    ignoreLook = true, dock = "right", widthFrac = 0.47,
    fontItem = 17, fontTitle = 30, fontSection = 20, theme = "dark",
    showClose = false,
    colors = {
        panelBg = panel, panelBorder = rgba(0.26, 0.09, 0.38, 0.85),
        textPrimary = text, textMuted = muted, textAccent = violet, textStatus = pink,
        buttonBg = buttonBg, buttonText = violet,
        buttonBgPrimary = selected, buttonTextPrimary = text,
        buttonTextSecondary = text, buttonTextInfo = text, buttonTextDisabled = muted,
        buttonBgActive = selected, buttonTextActive = text,
        buttonBgSuccess = rgba(0.09, 0.045, 0.17), buttonTextSuccess = violet,
        buttonBgWarning = rgba(0.23, 0.10, 0.08), buttonTextWarning = text,
        buttonBgDanger = rgba(0.26, 0.026, 0.12), buttonTextDanger = text,
        sectionHeaderBg = field, sectionMark = pink,
        fieldBg = field, fieldText = text, fieldHint = muted,
        dropdownHeaderBg = buttonBg, dropdownHeaderText = violet,
        dropdownOptionBg = panel, dropdownOptionText = text, dropdownMore = violet,
        confirmCardBg = panel, confirmDivider = pink,
    },
    canOpen = function()
        local ok, pawnOrReason = pcall(player)
        if not ok then return false, tostring(pawnOrReason) end
        return true
    end,
    tabs = tabs,
})

local jumpscareGuard = false
local possessHook
local jumpscareClassPath = "/Game/Blueprints/Player/JumpscarePawn.JumpscarePawn_C"

local function protectPossessedPawn(context, nextPawn)
    if not jumpscareGuard then return end
    local ok, message = pcall(function()
        local controller, pawn = context:get(), nextPawn:get()
        if not valid(controller) or not controller:IsLocalPlayerController() or not valid(pawn) then return end
        local jumpscareClass = StaticFindObject(jumpscareClassPath)
        if valid(jumpscareClass) and pawn:IsA(jumpscareClass) and pawn.IsLethal == true then
            pawn.IsLethal = false
            print("[FnafSBTrainer] Dodelijke jumpscare omgezet naar niet-dodelijk.\n")
        end
    end)
    if not ok then print("[FnafSBTrainer] Jumpscarebescherming: " .. tostring(message) .. "\n") end
end

local function setJumpscareGuard(enabled)
    local ok = run("Jumpscarebescherming", function()
        if enabled and not possessHook then
            local pre, post = RegisterHook("/Script/Engine.Controller:Possess", protectPossessedPawn)
            possessHook = { pre, post }
        end
        jumpscareGuard = enabled
        return enabled and "Bescherming voor jumpscare-pawns actief." or "Jumpscarebescherming uit."
    end)
    if not ok then menu.Set("player", "jumpscareGuard", jumpscareGuard) end
end

resetJumpscareGuard = function()
    jumpscareGuard = false
    menu.Set("player", "jumpscareGuard", false)
end

register("player", "Speler", "Speler", {
    { type = "checkbox", id = "jumpscareGuard", label = "Jumpscarebescherming (experimenteel)",
        default = false, saveInProfile = true, onChange = setJumpscareGuard },
    flag("player", "stamina", "Oneindig uithoudingsvermogen", inventory, "bUnlimitedStamina"),
    toggle("player", "damage", "Bescherming tegen gewone schade", player,
        function(pawn) return pawn.bCanBeDamaged end,
        function(pawn, value) pawn.bCanBeDamaged = value end, false),
    toggle("player", "cloak", "Onzichtbaar voor vijanden (debug)", cheatManager,
        function(object) return object:GetDebugCloaking() end,
        function(object, value) object:SetDebugCloaking(value) end, true),
    toggle("player", "collision", "Door muren lopen", player,
        function(pawn)
            return { collision = pawn:GetActorEnableCollision(), mode = pawn.CharacterMovement.MovementMode }
        end,
        function(pawn, state)
            pawn.CharacterMovement:SetMovementMode(state.mode, 0)
            pawn:SetActorEnableCollision(state.collision)
        end, { collision = false, mode = 5 }),
    toggle("player", "jump", "Hoge sprongen", function() return player().CharacterMovement end,
        function(movement) return movement.JumpZVelocity end,
        function(movement, value) movement.JumpZVelocity = value end, 900),
    toggle("player", "speed", "Sneller lopen", function() return player().CharacterMovement end,
        function(movement) return movement.MaxWalkSpeed end,
        function(movement, value) movement.MaxWalkSpeed = value end, 850),
    button("reset", "Tijdelijke opties terugzetten", resetEffects),
})

register("gear", "Batterijen en zaklamp", "Uitrusting", {
    flag("gear", "watch", "Oneindige Fazwatch-energie", inventory, "bUnlimitedFazwatchPower"),
    row(
        button("chargeWatch", "Fazwatch opladen", function()
            local inv = inventory()
            inv:SetPowerLevel_Fazwatch(inv.FazwatchMaxPowerLevel)
        end),
        button("chargeLight", "Zaklamp opladen", function() inventory():ResetFlashlightPower() end),
        button("flash", "Flitsen aanvullen", function() inventory():ResetFlashes() end)
    ),
})

local refillBlaster

local equipmentChoices = {
    { label = "Fazblaster — lading", value = "blaster" },
    { label = "FazCam — flitsen", value = "fazcam" },
    { label = "Zaklamp — energie", value = "flashlight" },
    { label = "Fazwatch — energie", value = "fazwatch" },
}

local function refillSelectedEquipment()
    local choice = menu.Get("equipment", "selected")
    if choice == "blaster" then
        local pawn = player()
        return refillBlaster(inventory(), pawn)
    elseif choice == "fazcam" then
        inventory():ResetFlashes()
        return "FazCam-flitsen aangevuld."
    elseif choice == "flashlight" then
        inventory():ResetFlashlightPower()
        return "Zaklampenergie aangevuld."
    elseif choice == "fazwatch" then
        local inv = inventory()
        inv:SetPowerLevel_Fazwatch(inv.FazwatchMaxPowerLevel)
        return "Fazwatch-energie aangevuld."
    end
    error("Kies eerst een uitrusting uit de lijst.", 0)
end

register("equipment", "Uitrusting kiezen", "Uitrusting", {
    { type = "dropdown", id = "selected", label = "Kies uitrusting", searchable = true,
        placeholder = "Fazblaster of FazCam...", options = equipmentChoices,
        default = "blaster", maxVisible = 4 },
    row(button("refillSelected", "Geselecteerde aanvullen", refillSelectedEquipment)),
    row(
        number("blasterShots", "Fazblaster-lading", 10, 0, 100),
        button("setBlasterShots", "Lading instellen", function() return setBlasterShots() end)
    ),
    row(
        number("fazcamFlashes", "FazCam-flitsen", 3, 0, 20),
        button("setFazcamFlashes", "Flitsen instellen", function() return setFazcamFlashes() end)
    ),
})

local function upgrade(index, label)
    return button("upgrade" .. index, label, function() cheatManager():UpgradeFreddy(index) end)
end

register("upgrades", "Upgrades", "Freddy", {
    row(upgrade(0, "Batterij-upgrade"), upgrade(1, "Monty's klauwen")),
    row(upgrade(2, "Chica's snavel"), upgrade(3, "Roxy's ogen")),
})

register("world", "Dichtstbijzijnde deur", "Wereld", {
    row(
        button("doorOpen", "Openen", function() nearbyDoor():ForceOpen() end),
        button("doorClose", "Sluiten", function() nearbyDoor():ForceClose() end),
        button("doorUnlock", "Ontgrendelen", function() nearbyDoor():SetLockedForPlayer(false) end)
    ),
})

register("progress", "Kan in je save terechtkomen", "Voortgang", {
    row(
        number("security", "Badgeniveau", 10, 0, 10),
        button("applySecurity", "Badge toepassen", function()
            inventory():SetSecurityLevel(menu.Get("progress", "security"))
        end)
    ),
    row(
        number("party", "Party Passes", 1, 0, 10),
        button("applyParty", "Passen toepassen", function()
            inventory():SetPartyLevel(menu.Get("progress", "party"))
        end)
    ),
    row(
        button("partyPass", "Party Pass", function() return awardPassByHint("party") end),
        button("fazerPass", "Fazer Blast Pass", function() return awardPassByHint("fazer") end),
        button("golfPass", "Monty Golf Pass", function() return awardPassByHint("golf") end)
    ),
    row(
        number("hour", "Uur", 6, 0, 23),
        number("minute", "Minuut", 0, 0, 59),
        button("clock", "Klok instellen", function()
            local clock = subsystem("GameClockSystem")
            clock:SetCurrentTime(menu.Get("progress", "hour"), menu.Get("progress", "minute"), false)
        end)
    ),
    { type = "checkbox", id = "confirm", label = "Alles geven op deze testsave", default = false },
    button("all", "Alle inventarisitems toevoegen", function()
        if not menu.Get("progress", "confirm") then error("Vink eerst de testsave-optie aan.", 0) end
        menu.Set("progress", "confirm", false)
        inventory():AddEverything()
    end),
})

local function systemToggle(section, id, label, target, getter, setter, value)
    return toggle(section, id, label, target,
        function(object) return object[getter](object) end,
        function(object, setting) object[setter](object, setting) end, value)
end

local function worldState()
    return subsystem("WorldStateSystem")
end

local function movement()
    return player().CharacterMovement
end

local function sprint(section, id, label, pawnType, minimum)
    return toggle(section, id, label, function()
        local pawn = player()
        if pawn:GetPlayerPawnType() ~= pawnType then
            error(pawnType == 3 and "Bestuur eerst Freddy." or "Bestuur eerst Gregory.", 0)
        end
        return pawn
    end, function(pawn)
        local state = {}
        for _, name in ipairs({ "RunSpeed", "SuperRunSpeed", "DefaultWalkSpeed" }) do
            local value = pawn[name]
            if type(value) == "number" and value > 0 then state[name] = value end
        end
        if not state.RunSpeed then error("De sprintsnelheid is hier niet beschikbaar.", 0) end
        state.MaxWalkSpeed = pawn.CharacterMovement.MaxWalkSpeed
        return state
    end, function(pawn, state, previous)
        for name, original in pairs(previous or state) do
            local value = state[name]
            if value and name == "MaxWalkSpeed" then
                pawn.CharacterMovement.MaxWalkSpeed = previous and math.max(original, value) or value
            elseif value then
                pawn[name] = previous and math.max(original, value) or value
            end
        end
    end, minimum)
end

register("movement", "Extra beweging", "Speler", {
    sprint("movement", "sprintGregory", "Gregory sneller sprinten", 2,
        { RunSpeed = 1050, SuperRunSpeed = 1350 }),
    toggle("movement", "gravity", "Lage zwaartekracht", movement,
        function(object) return object.GravityScale end,
        function(object, value) object.GravityScale = value end, 0.3),
    toggle("movement", "air", "Meer controle in de lucht", movement,
        function(object) return object.AirControl end,
        function(object, value) object.AirControl = value end, 1),
})

local function closeDebugCamera()
    if not valid(debugCameraManager) then debugCameraManager = nil; return end
    debugCameraManager:DisableDebugCamera()
    debugCameraManager = nil
    return "Vrije camera gesloten."
end

local function openDebugCamera()
    local manager = cheatManager()
    menu.Close()
    debugCameraManager = manager
    manager:EnableDebugCamera()
    if not valid(manager.DebugCameraControllerRef) then
        error("De debugcamera is niet bevestigd. F6 schakelt terug naar de speler.", 0)
    end
    return "Vrije camera actief. Druk op F6 om terug te keren."
end

if Key.F6 then
    RegisterKeyBind(Key.F6, function()
        ExecuteInGameThread(function()
            if debugCameraManager then run("Vrije camera sluiten", closeDebugCamera) end
        end)
    end)
end

register("camera", "Verkennen", "Wereld", {
    button("free", "Vrije camera (F6 terug)", openDebugCamera),
})

local cameraChoices = {}
local cameraPreview
local cameraSerial = 0
local noCameras = { { label = "Kies een camera", value = "" } }

local function objectLabel(value, fallback)
    local ok, name = pcall(function() return value:ToString() end)
    return ok and type(name) == "string" and name ~= "" and name or fallback
end

local function cameraList()
    local cameras = subsystem("SecurityCameraSystem", true):GetAllSecurityCameras()
    local choices = {}
    cameras:ForEach(function(_, param)
        local camera = param:get()
        if valid(camera) then
            local id = camera:GetFullName()
            local cameraName = objectLabel(camera.CameraName, camera:GetFName():ToString())
            choices[#choices + 1] = { label = cameraName, value = id, actor = camera }
        end
    end)
    table.sort(choices, function(a, b)
        if a.label == b.label then return a.value < b.value end
        return a.label:lower() < b.label:lower()
    end)
    return choices
end

local function refreshCameras()
    local cameras = cameraList()
    local options = { noCameras[1] }
    local counts = {}
    cameraChoices = {}
    for _, entry in ipairs(cameras) do
        counts[entry.label] = (counts[entry.label] or 0) + 1
        local name = entry.label
        if counts[name] > 1 then name = name .. " (" .. counts[name] .. ")" end
        options[#options + 1] = { label = name, value = entry.value }
        cameraChoices[entry.value] = entry
    end
    menu.SetOptions("securityCameras", "camera", options, "")
    menu.SetOptions("landmarks", "place", options, "")
    return ("%d geladen beveiligingscamera's."):format(#cameras)
end

local function selectedCamera(section, id)
    local choice = cameraChoices[menu.Get(section, id)]
    local pawn = player()
    if not choice or not valid(choice.actor) then error("Kies eerst een geladen camera.", 0) end
    local world = requireObject(choice.actor:GetWorld(), "Deze camera is niet meer geladen.")
    if world:GetAddress() ~= pawn:GetWorld():GetAddress() then error("Vernieuw de cameralijst voor deze kaart.", 0) end
    return choice, pawn
end

local function closeCameraFeed()
    if cameraPreview and valid(cameraPreview.widget) then cameraPreview.widget:RemoveFromParent() end
    cameraPreview = nil
    return "Camerafeed gesloten."
end

local function showCameraFeed()
    local choice, pawn = selectedCamera("securityCameras", "camera")
    local camera = choice.actor
    local capture = requireObject(camera:GetPlayerSceneCapture(), "Deze camera heeft geen actieve beeldbron.")
    camera:CaptureView()
    local target = requireObject(camera:GetCaptureTarget(), "De camera levert nog geen beeld.")
    local ui = assert(package.loaded["ModMenu.core.umg"], "De trainerinterface is niet beschikbaar.")
    closeCameraFeed()
    cameraSerial = cameraSerial + 1
    local name = "TrainerCameraFeed_" .. cameraSerial
    local widget = ui.Construct("/Script/UMG.UserWidget", pawn:GetWorld(), name)
    local tree = ui.Construct("/Script/UMG.WidgetTree", widget, name .. "_Tree")
    widget.WidgetTree = tree
    local canvas = ui.Construct("/Script/UMG.CanvasPanel", tree, name .. "_Canvas")
    tree.RootWidget = canvas
    local image = ui.Construct("/Script/UMG.Image", canvas, name .. "_Image")
    local brushSet = pcall(function() image:SetBrushResourceObject(target) end)
    if not brushSet then image.Brush.ResourceObject = target end
    local slot = canvas:AddChildToCanvas(image)
    slot:SetAnchors({ Minimum = { X = 0.04, Y = 0.14 }, Maximum = { X = 0.45, Y = 0.55 } })
    slot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
    widget:SetVisibility(3)
    widget:AddToViewport(90)
    cameraPreview = { widget = widget, capture = capture, world = pawn:GetWorld():GetAddress() }
    return "Camerafeed: " .. choice.label .. " (F7 sluiten)."
end

local function updateCameraFeed()
    if not cameraPreview then return end
    local ok, pawn = pcall(player)
    if not ok or not valid(cameraPreview.capture) or pawn:GetWorld():GetAddress() ~= cameraPreview.world then
        closeCameraFeed()
        return
    end
    local active, message = pcall(function() cameraPreview.capture:CaptureScene() end)
    if not active then
        closeCameraFeed()
        report(message)
    end
end

_G.FnafSBTrainerCameraTick = updateCameraFeed
LoopInGameThreadWithDelay(300, updateCameraFeed)
if Key.F7 then
    RegisterKeyBind(Key.F7, function()
        ExecuteInGameThread(function()
            if cameraPreview then run("Camerafeed sluiten", closeCameraFeed) end
        end)
    end)
end

if Key.F8 then
    RegisterKeyBind(Key.F8, function()
        ExecuteInGameThread(function()
            run("Geselecteerde uitrusting aanvullen", refillSelectedEquipment)
        end)
    end)
end

local function floorPoint(pawn, position, depth)
    local hit = {}
    local trace = { R = 0, G = 0, B = 0, A = 0 }
    local top = { X = position.X, Y = position.Y, Z = position.Z + 50 }
    local bottom = { X = position.X, Y = position.Y, Z = position.Z - depth }
    local found = ue.GetKismetSystemLibrary():LineTraceSingle(
        pawn, top, bottom, 0, false, { pawn }, 0, hit, true, trace, trace, 0)
    if not found or not hit.ImpactPoint or not hit.ImpactNormal or hit.ImpactNormal.Z < 0.65 then
        error("Geen geschikte, geladen vloer gevonden op deze bestemming.", 0)
    end
    return hit.ImpactPoint
end

local function teleportActor(actor, floor, yaw)
    local height = actor.CapsuleComponent:GetScaledCapsuleHalfHeight()
    local point = { X = floor.X, Y = floor.Y, Z = floor.Z + height + 5 }
    if not actor:K2_TeleportTo(point, { Pitch = 0, Yaw = yaw, Roll = 0 }) then
        error("Op deze plek past het personage niet.", 0)
    end
end

register("securityCameras", "Beveiligingscamera's", "Camera's", {
    { type = "dropdown", id = "camera", label = "Zoek op cameranaam", searchable = true,
        options = noCameras, default = "", maxVisible = 8 },
    row(button("refresh", "Laden", refreshCameras), button("view", "Bekijk feed", showCameraFeed),
        button("close", "Sluit feed", closeCameraFeed)),
})

register("landmarks", "Bestemmingen bij beveiligingscamera's", "Wereld", {
    { type = "dropdown", id = "place", label = "Zoek een plek op cameranaam", searchable = true,
        options = noCameras, default = "", maxVisible = 8 },
    row(button("refresh", "Laad bestemmingen", refreshCameras),
        button("teleport", "Ga naar bestemming", function()
            local choice, pawn = selectedCamera("landmarks", "place")
            local camera = choice.actor
            teleportActor(pawn, floorPoint(pawn, camera:K2_GetActorLocation(), 1600),
                camera:K2_GetActorRotation().Yaw)
            return "Bestemming: " .. choice.label
        end)),
})

local clock = function() return subsystem("GameClockSystem") end
register("time", "Tijd en speltempo", "Wereld", {
    systemToggle("time", "freeze", "Spelklok stilzetten", clock,
        "IsClockRunning", "SetClockRunning", false),
    toggle("time", "slow", "Slow motion", player,
        function(pawn) return ue.GetGameplayStatics():GetGlobalTimeDilation(pawn) end,
        function(pawn, value) ue.GetGameplayStatics():SetGlobalTimeDilation(pawn, value) end, 0.4),
    button("nextHour", "Begin het volgende verhaaluur", function() clock():StartNextHour() end),
})

register("freddy", "Bediening en laadstations", "Freddy", {
    sprint("freddy", "sprintFreddy", "Freddy sneller laten rennen", 3,
        { RunSpeed = 1000, DefaultWalkSpeed = 700, MaxWalkSpeed = 700 }),
    systemToggle("freddy", "call", "Freddy kunnen roepen", worldState,
        "CanCallFreddy", "SetCanCallFreddy", true),
    systemToggle("freddy", "enter", "In en uit Freddy kunnen stappen", worldState,
        "CanEnterExitFreddy", "SetCanEnterExitFreddy", true),
    systemToggle("freddy", "stations", "Laadstations beschikbaar", worldState,
        "IsPowerStationAvailable", "SetPowerStationAvailable", true),
})

local function refill(section, id, label, apply)
    return { type = "checkbox", id = id, label = label, default = false, saveInProfile = true, profileSection = "refill",
        onChange = function(enabled)
            if not enabled then refills[id] = nil; return end
            if run(label, function()
                local pawn = player()
                local message = apply(inventory(), pawn)
                refills[id] = { apply = apply, section = section, world = pawn:GetWorld():GetAddress() }
                return message
            end) then return end
            menu.Set(section, id, false)
        end }
end

register("freddyPower", "Batterij", "Freddy", {
    row(
        button("chargeFreddy", "Freddy opladen", function() inventory():ResetFreddyPower() end),
        refill("freddyPower", "freddy", "Oneindige Freddy-energie", function(inv)
            local maximum = inv:GetFreddyMaxPower()
            if maximum > 0 and inv.FreddyPowerLevel < maximum then inv:SetPowerLevel_Freddy(maximum) end
        end)
    ),
})

refillBlaster = function(_, pawn)
    local className = "EQ_LaserGun_C"
    local pawnAddress = pawn:GetAddress()
    local worldAddress = pawn:GetWorld():GetAddress()
    for _, gun in ipairs(FindAllOf(className) or {}) do
        if valid(gun) and gun:GetWorld():GetAddress() == worldAddress then
            local parent = gun:GetAttachParentActor()
            local owner = gun:GetOwner()
            local attached = valid(parent) and parent:GetAddress() == pawnAddress
            local owned = valid(owner) and owner:GetAddress() == pawnAddress
            if attached or owned then
                local shots, capacity = gun.ShotsLeft, gun.TotalShots
                if type(shots) ~= "number" or type(capacity) ~= "number" or capacity < 1 then
                    error("De Fazblaster-lading is hier niet beschikbaar.", 0)
                end
                if shots < capacity then gun.ShotsLeft = capacity end
                return "Oneindige Fazblaster-lading actief."
            end
        end
    end
    return "Rust de Fazblaster uit om oneindige lading te gebruiken."
end

setBlasterShots = function()
    local pawn = player()
    local wanted = menu.Get("equipment", "blasterShots")
    for _, gun in ipairs(FindAllOf("EQ_LaserGun_C") or {}) do
        if valid(gun) and gun:GetWorld():GetAddress() == pawn:GetWorld():GetAddress() then
            local parent, owner = gun:GetAttachParentActor(), gun:GetOwner()
            if (valid(parent) and parent:GetAddress() == pawn:GetAddress())
                or (valid(owner) and owner:GetAddress() == pawn:GetAddress()) then
                local capacity = gun.TotalShots
                if type(capacity) ~= "number" or capacity < 1 then error("De Fazblaster-lading is hier niet beschikbaar.", 0) end
                gun.ShotsLeft = math.min(math.max(0, wanted), capacity)
                return ("Fazblaster-lading ingesteld op %d/%d."):format(gun.ShotsLeft, capacity)
            end
        end
    end
    error("Rust de Fazblaster uit om de lading in te stellen.", 0)
end

setFazcamFlashes = function()
    local inv = inventory()
    local wanted, maximum = menu.Get("equipment", "fazcamFlashes"), inv:GetMaxFlashes()
    if type(inv.NumAvailableFlash) ~= "number" or type(maximum) ~= "number" or maximum < 1 then
        error("De FazCam-flitsen zijn hier niet beschikbaar.", 0)
    end
    inv.NumAvailableFlash = math.min(math.max(0, wanted), maximum)
    return ("FazCam-flitsen ingesteld op %d/%d."):format(inv.NumAvailableFlash, maximum)
end

register("refill", "Automatisch bijvullen", "Uitrusting", {
    refill("refill", "blaster", "Oneindige Fazblaster-lading", refillBlaster),
    refill("refill", "light", "Zaklamp bijvullen", function(inv) inv:ResetFlashlightPower() end),
    refill("refill", "flash", "Flitsen bijvullen", function(inv)
        if inv.NumAvailableFlash < inv:GetMaxFlashes() then inv:ResetFlashes() end
    end),
})

local function refillTick()
    if not next(refills) then return end
    local ok, pawn = pcall(player)
    for id, entry in pairs(refills) do
        if not ok or pawn:GetWorld():GetAddress() ~= entry.world then
            refills[id] = nil
            menu.Set(entry.section, id, false)
        else
            local filled, message = pcall(function() entry.apply(inventory(), pawn) end)
            if not filled then
                refills[id] = nil
                menu.Set(entry.section, id, false)
                report(message)
            end
        end
    end
end
_G.FnafSBTrainerRefillTick = refillTick
LoopInGameThreadWithDelay(150, refillTick)

local function ai()
    return subsystem("AIManagementSystem", true)
end

register("ai", "Animatronicbeheer", "AI", {
    systemToggle("ai", "spawn", "Nieuwe AI-spawns blokkeren", ai,
        "IsSpawningEnabled", "SetSpawningEnabled", false),
    systemToggle("ai", "worldSpawn", "Wereldspawns blokkeren", ai,
        "IsWorldSpawnEnabled", "SetWorldSpawnEnabled", false),
    systemToggle("ai", "teleport", "AI-teleports blokkeren", ai,
        "IsAITeleportEnabled", "SetAITeleportEnabled", false),
    row(
        button("pause", "AI pauzeren", function() ai():PauseManager() end),
        button("start", "AI starten", function() ai():StartManager() end)
    ),
    button("vannyMeter", "Vanny-meter uitlezen", function()
        return ("Vanny-meter: %.3f"):format(ai():GetCurrentVannyMeterPercentage())
    end),
})

local function freezeAnimatronic(id, character, index)
    return toggle("animatronics", id, character .. " bevriezen", function()
        return requireObject(ai():GetPawnForType(index), character .. " is nog niet geladen.")
    end, function(actor) return actor.CustomTimeDilation end,
    function(actor, value) actor.CustomTimeDilation = value end, 0.001)
end

register("animatronics", "Individuele animatronics", "AI", {
    freezeAnimatronic("chica", "Chica", 0),
    freezeAnimatronic("roxy", "Roxy", 1),
    freezeAnimatronic("monty", "Monty", 2),
})

local noAnimatronics = { { label = "Kies een animatronic", value = "" } }
local trackedAnimatronics = {}
local aiNames = {
    [0] = "Chica", [1] = "Roxy", [2] = "Monty", [3] = "Vanessa", [4] = "DJ Music Man",
    [5] = "Endo", [6] = "Map Bot", [7] = "Freddy", [8] = "Little Music Man",
    [9] = "Vanny STAFF Bots", [10] = "M.X.E.S.", [11] = "Sun / Moon", [12] = "Mask Bot",
    [13] = "Headless Freddy", [14] = "Mimic",
}

local function refreshAnimatronics()
    local pawn = player()
    local worldAddress = pawn:GetWorld():GetAddress()
    local list = {}
    local actors = {}
    ai():GetAllRegisteredAI():ForEach(function(_, remote)
        local actor = remote:get()
        if not valid(actor) or actor:GetAddress() == pawn:GetAddress() then return end
        local world = actor:GetWorld()
        if not valid(world) or world:GetAddress() ~= worldAddress then return end
        local ok, index = pcall(function() return actor:GetManagedAIType() end)
        local name = (ok and aiNames[index]) or actor:GetFName():ToString():gsub("_C_%d+$", "")
        local id = actor:GetFullName()
        if not actors[id] then
            list[#list + 1] = { label = ("%s / %.1f m"):format(name, pawn:GetDistanceTo(actor) / 100), value = id }
            actors[id] = { actor = actor, name = name }
        end
    end)
    table.sort(list, function(a, b) return a.label < b.label end)
    table.insert(list, 1, noAnimatronics[1])
    trackedAnimatronics = actors
    menu.SetOptions("aiManager", "actor", list, "")
    return ("%d geregistreerde AI-personages."):format(#list - 1)
end

local function selectedAnimatronic()
    local pawn = player()
    local match = trackedAnimatronics[menu.Get("aiManager", "actor")]
    if not match or not valid(match.actor) then error("Kies eerst een geladen AI-personage.", 0) end
    local world = requireObject(match.actor:GetWorld(), "Dit personage is niet meer geladen.")
    if world:GetAddress() ~= pawn:GetWorld():GetAddress() then error("Vernieuw de lijst voor deze kaart.", 0) end
    return match, pawn
end

register("aiManager", "Geladen animatronics", "AI", {
    { type = "dropdown", id = "actor", label = "Zoek op naam", searchable = true,
        options = noAnimatronics, default = "", maxVisible = 8 },
    row(button("refresh", "Laden", refreshAnimatronics),
        button("stop", "Achtervolging stoppen", function()
            local match = selectedAnimatronic()
            match.actor:EndTrackToPlayer()
            local controller = match.actor:GetController()
            if valid(controller) then controller:StopMovement() end
            return "Achtervolging gestopt voor " .. match.name .. "."
        end),
        button("move", "Naar mijn buurt", function()
            local match, pawn = selectedAnimatronic()
            local here, direction = pawn:K2_GetActorLocation(), pawn:GetActorForwardVector()
            local position = { X = here.X + 440 * direction.X, Y = here.Y + 440 * direction.Y, Z = here.Z + 120 }
            local hit = floorPoint(pawn, position, 750)
            teleportActor(match.actor, hit, pawn:K2_GetActorRotation().Yaw)
            return "Verplaatst: " .. match.name
        end)),
})

local function rabbit()
    if player():GetPlayerPawnType() ~= 5 then error("Laad een Ruin-hoofdstuk als Cassie.", 0) end
    return subsystem("AIDLC_RabbitSystem", true)
end

register("rabbit", "M.X.E.S. en AR", "Ruin", {
    systemToggle("rabbit", "soft", "Minder schrikmomenten buiten AR", rabbit,
        "GetSoftJumpscareChance", "SetSoftJumpscareChance", 0),
    systemToggle("rabbit", "arSoft", "Minder schrikmomenten in AR", rabbit,
        "GetARSoftJumpscareChance", "SetARSoftJumpscareChance", 0),
    systemToggle("rabbit", "arSpawn", "AR-spawn uitstellen", rabbit,
        "GetARSpawnTime", "SetARSpawnTime", 3600),
    systemToggle("rabbit", "arClose", "Nabije AR-spawnkans op nul", rabbit,
        "GetARSpawnCloseChance", "SetARSpawnCloseChance", 0),
    row(
        button("cancelAlert", "Pseudo-alarm stoppen", function() rabbit():StopPsuedoAlert() end),
        button("spawnTime", "Spawntijd uitlezen", function()
            return ("Spawntijd: %.1f s"):format(rabbit():GetRemainingSpawnTime())
        end)
    ),
})

local function maskSystem()
    if player():GetPlayerPawnType() ~= 5 then error("Laad een Ruin-hoofdstuk als Cassie.", 0) end
    return subsystem("TeleportationSubsystem", true)
end

register("mask", "V.A.N.N.I.-masker", "Ruin", {
    flag("mask", "restrictions", "Maskerbeperkingen uitschakelen", maskSystem, "bDisableRestrictions"),
    row(button("swap", "Wissel AR / echte wereld", function()
        local pawn = player()
        local teleport = maskSystem()
        if pawn.SecurityMaskObtained ~= true then error("Verzamel eerst het V.A.N.N.I.-masker.", 0) end
        if teleport.bIsTeleporting then error("Wacht tot de overgang klaar is.", 0) end
        if not teleport.bDisableRestrictions and not teleport:CanTeleport() then
            error("Het spel blokkeert de maskerwissel op deze plek.", 0)
        end
        teleport:ForceTeleport()
        return "Maskerwissel gestart."
    end), button("status", "Maskerstatus", function()
        return maskSystem():IsPlayerInNormal() and "Cassie is in de echte wereld." or "Cassie is in AR."
    end)),
})

register("mxes", "M.X.E.S.-timers", "Ruin", {
    row(button("pause", "Pauzeren", function() rabbit():PauseTimers() end),
        button("resume", "Hervatten", function() rabbit():UnpauseTimers() end)),
    systemToggle("mxes", "spawn", "Spawn buiten AR uitstellen", rabbit,
        "GetSpawnTime", "SetSpawnTime", 3600),
    systemToggle("mxes", "close", "Nabije spawnkans buiten AR op nul", rabbit,
        "GetSpawnCloseChance", "SetSpawnCloseChance", 0),
})

local function nameInput(section, id)
    local value = tostring(menu.Get(section, id) or "")
    if #value > 120 or not value:match("^[%w_%.%-]+$") then
        error("Vul een geldige interne ID in.", 0)
    end
    return FName(value)
end

local itemCategories = {
    [1] = "Bericht", [2] = "Uitrusting", [3] = "Eten", [4] = "Speelgoed",
    [5] = "Trofee", [6] = "Gevonden voorwerpen", [7] = "Personage",
    [8] = "Kleding", [9] = "Beveiligingsbadge", [10] = "Party Pass",
    [11] = "Retro-cd", [12] = "Ruin", [13] = "Ruin echt", [14] = "Ruin AR",
}
local emptyItems = { { label = "Kies een verzamelitem", value = "" } }
local listedItems = {}

local function displayText(value, fallback)
    local ok, label = pcall(function() return value:ToString() end)
    if ok and label ~= "" then return label end
    return fallback:gsub("_", " "):gsub("(%l)(%u)", "%1 %2")
end

local catalog = {}

local function refreshCollectibleFilter()
    local options = { emptyItems[1] }
    local current = {}
    local category = menu.Get("collectibles", "category") or ""
    local missingOnly = menu.Get("collectibles", "missing") == true
    local owned, total = 0, 0
    for _, entry in ipairs(catalog) do
        if category == "" or entry.category == category then
            total = total + 1
            if entry.owned then owned = owned + 1 end
            if not missingOnly or not entry.owned then
                options[#options + 1] = {
                    label = entry.label .. " / " .. entry.category .. (entry.owned and " / Al in bezit" or ""),
                    value = entry.value,
                }
                current[entry.value] = entry
            end
        end
    end
    local previous = menu.Get("collectibles", "selected")
    menu.SetOptions("collectibles", "selected", options, current[previous] and previous or "")
    listedItems = current
    local message = ("%d/%d verzameld. Nog %d te gaan."):format(owned, total, total - owned)
    menu.SetLabel("collectibles", "count", message)
    return message
end

local function refreshCollectibles()
    local inv = inventory()
    local list = {}
    local function add(kind, id, label, category, owned)
        list[#list + 1] = {
            label = label, category = category, owned = owned,
            value = kind .. ":" .. id, kind = kind, id = id,
        }
    end

    local itemTable = inv.InventoryDataTable
    local hasItemRows = false
    if valid(itemTable) then
        local ok = pcall(function()
            itemTable:ForEachRow(function(id, data)
                local name = FName(id)
                if inv:IsItemValid(name) then
                    add("item", id, displayText(data.ItemDisplayName, id),
                        itemCategories[data.Category] or "Item", inv:HasItem(name))
                end
            end)
        end)
        hasItemRows = ok and #list > 0
    end
    if not hasItemRows then
        list = {}
        inv:GetAllItems():ForEach(function(_, item)
            local name = item:get()
            local id = name:ToString()
            if inv:IsItemValid(name) then
                add("item", id, displayText(nil, id), "Item", inv:HasItem(name))
            end
        end)
    end

    local messageTable = inv.MessageDataTable
    if valid(messageTable) then
        local ok, message = pcall(function()
            messageTable:ForEachRow(function(id, data)
                local name = FName(id)
                if data.InGame and inv:IsMessageValid(name) then
                    add("message", id, displayText(data.Title, id), "Bericht", inv:HasMessage(name))
                end
            end)
        end)
        if not ok then print("[FnafSBTrainer] Berichtenlijst: " .. tostring(message) .. "\n") end
    end

    table.sort(list, function(a, b)
        if a.label == b.label then return a.value < b.value end
        return a.label:lower() < b.label:lower()
    end)
    catalog = list
    local categoryOptions = { { label = "Alle categorieen", value = "" } }
    local counts = {}
    for _, entry in ipairs(list) do
        local count = counts[entry.category]
        if not count then
            count = { owned = 0, total = 0 }
            counts[entry.category] = count
        end
        count.total = count.total + 1
        if entry.owned then count.owned = count.owned + 1 end
    end
    local names = {}
    for name in pairs(counts) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
        local count = counts[name]
        categoryOptions[#categoryOptions + 1] = {
            label = ("%s (%d/%d)"):format(name, count.owned, count.total), value = name,
        }
    end
    local selected = menu.Get("collectibles", "category")
    if not counts[selected] then selected = "" end
    menu.SetOptions("collectibles", "category", categoryOptions, selected)
    return refreshCollectibleFilter()
end

local function awardCollectible()
    local value = menu.Get("collectibles", "selected")
    local entry = listedItems[value]
    if not entry then error("Kies eerst een verzamelitem.", 0) end
    local inv, name = inventory(), FName(entry.id)
    if entry.kind == "message" then
        if not inv:IsMessageValid(name) then error("Dit bericht is hier niet beschikbaar.", 0) end
        if inv:HasMessage(name) then return "Je hebt dit bericht al." end
        inv:AwardMessage(name, true)
        if not inv:HasMessage(name) then error("De game heeft dit bericht niet toegevoegd.", 0) end
    else
        if not inv:IsItemValid(name) then error("Dit item is hier niet beschikbaar.", 0) end
        if inv:HasItem(name) then return "Je hebt dit item al." end
        inv:AwardItem(name, true)
        if not inv:HasItem(name) then error("De game heeft dit item niet toegevoegd.", 0) end
    end
    refreshCollectibles()
    return "Toegevoegd: " .. entry.label
end

awardPassByHint = function(kind)
    local inv = inventory()
    local wantedCategory = kind == "party" and "Party Pass" or nil
    local hints = kind == "fazer" and { "fazerblastpass", "fazerblast" }
        or kind == "golf" and { "montygolfpass", "montygolf", "golfpass" }
        or { "partypass" }
    -- Refresh first so the button also works before the Verzamelitems list was opened.
    pcall(refreshCollectibles)
    local match
    for _, entry in ipairs(catalog) do
        local haystack = (entry.id .. " " .. entry.label):lower():gsub("[^%w]", "")
        local categoryMatch = not wantedCategory or entry.category == wantedCategory
        if entry.kind == "item" and categoryMatch then
            for _, hint in ipairs(hints) do
                if haystack:find(hint, 1, true) then match = entry; break end
            end
        end
        if match then break end
    end
    if not match then
        error("Deze pass bestaat niet als los item in deze gameversie of catalogus.", 0)
    end
    local name = FName(match.id)
    if not inv:IsItemValid(name) then error("De game accepteert deze pass niet.", 0) end
    if inv:HasItem(name) then return match.label .. " is al in bezit." end
    inv:AwardItem(name, true)
    if not inv:HasItem(name) then error("De pass kon niet aan de inventaris worden toegevoegd.", 0) end
    refreshCollectibles()
    return "Toegevoegd: " .. match.label
end

register("collectibles", "Verzameltracker", "Verzamelitems", {
    { type = "dropdown", id = "category", label = "Categorie en voortgang", searchable = true,
        options = { { label = "Alle categorieen", value = "" } }, default = "", maxVisible = 8,
        onChange = refreshCollectibleFilter },
    { type = "checkbox", id = "missing", label = "Alleen ontbrekende items", default = false,
        onChange = refreshCollectibleFilter },
    { type = "label", id = "count", label = "Laad de lijst om voortgang te zien." },
    { type = "dropdown", id = "selected", label = "Zoek op naam of categorie", searchable = true,
        options = emptyItems, default = "", maxVisible = 10 },
    row(button("award", "Gekozen item toevoegen", awardCollectible),
        button("refresh", "Lijst vernieuwen", refreshCollectibles)),
})

register("mission", "Missies op een testsave", "Voortgang", {
    { type = "textinput", id = "name", label = "Interne missie-ID", default = "" },
    { type = "checkbox", id = "confirm", label = "Wijzig de missie op deze testsave", default = false },
    button("complete", "Actieve missie afronden", function()
        if not menu.Get("mission", "confirm") then error("Vink eerst de testsave-optie aan.", 0) end
        local missions = subsystem("FNAFMissionSystem")
        local name = nameInput("mission", "name")
        if not missions:IsValidMission(name) or not missions:IsActiveMission(name) then
            error("Deze missie bestaat niet of is niet actief.", 0)
        end
        menu.Set("mission", "confirm", false)
        missions:CompleteMission(name)
    end),
})
local function writeSettings(path, data)
    local file, openError = io.open(path .. ".tmp", "wb")
    if not file then error(openError, 0) end
    local wrote, writeError = file:write(data)
    local closed, closeError = file:close()
    if not wrote or not closed then
        os.remove(path .. ".tmp")
        error(writeError or closeError, 0)
    end

    local existing = io.open(path, "rb")
    if existing then
        existing:close()
        os.remove(path .. ".bak")
        local backedUp, backupError = os.rename(path, path .. ".bak")
        if not backedUp then
            os.remove(path .. ".tmp")
            error(backupError, 0)
        end
    end
    local replaced, replaceError = os.rename(path .. ".tmp", path)
    if not replaced then
        if existing then os.rename(path .. ".bak", path) end
        os.remove(path .. ".tmp")
        error(replaceError, 0)
    end
    os.remove(path .. ".bak")
end

local function settingsDirectory()
    local appData = os.getenv("LOCALAPPDATA")
    if not appData then error("De lokale instellingenmap is niet beschikbaar.", 0) end
    return appData .. "/fnaf9/Saved/"
end

local locationHeader = "mvleest-code FNAFSB locations 1"
local emptyLocations = { { label = "Geen locatie geselecteerd", value = "" } }

local function validLocationName(name)
    return type(name) == "string" and #name > 0 and #name <= 80 and not name:find("%c")
end

local function finiteCoordinate(value)
    return value and value == value and math.abs(value) <= 10000000
end

local function locationMap(pawn)
    local mode = pawn:GetPlayerPawnType() == 5 and "Ruin" or "SB"
    return mode .. " " .. currentMap(pawn)
end

local function readLocations()
    local path = settingsDirectory() .. "mvleest-locations.txt"
    local file, openError, errno = io.open(path, "rb")
    if not file then
        local backup = io.open(path .. ".bak", "rb")
        if not backup and errno ~= 2 then error(openError, 0) end
        file = backup
    end
    if not file then return {}, path end
    local data = file:read(65537) or ""
    file:close()
    local header, contents = data:match("^([^\n]+)\n(.*)$")
    if #data > 65536 or header ~= locationHeader then
        error("Het locatiebestand is ongeldig.", 0)
    end
    local locations = {}
    for line in contents:gmatch("[^\n]+") do
        local map, name, x, y, z, yaw = line:match("^([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]+)$")
        x, y, z, yaw = tonumber(x), tonumber(y), tonumber(z), tonumber(yaw)
        if not validLocationName(name) or not finiteCoordinate(x) or not finiteCoordinate(y)
            or not finiteCoordinate(z) or not finiteCoordinate(yaw) then
            error("Het locatiebestand bevat een ongeldige markering.", 0)
        end
        locations[#locations + 1] = { map = map, name = name, position = { X = x, Y = y, Z = z }, yaw = yaw }
    end
    return locations, path
end

local function refreshLocations(locations, map, selected)
    local options = { emptyLocations[1] }
    for _, mark in ipairs(locations) do
        if mark.map == map then options[#options + 1] = { label = mark.name, value = mark.name } end
    end
    table.sort(options, function(a, b) return a.value:lower() < b.value:lower() end)
    menu.SetOptions("locations", "saved", options, selected or "")
end

local function saveLocation()
    local pawn = player()
    local name = tostring(menu.Get("locations", "name") or ""):match("^%s*(.-)%s*$")
    if not validLocationName(name) then error("Vul een locatienaam van maximaal 80 bytes in.", 0) end
    local map = locationMap(pawn)
    local saved, path = readLocations()
    local position, yaw = location(pawn), pawn:K2_GetActorRotation().Yaw
    if not finiteCoordinate(position.X) or not finiteCoordinate(position.Y)
        or not finiteCoordinate(position.Z) or not finiteCoordinate(yaw) then
        error("Deze positie kan niet worden opgeslagen.", 0)
    end
    local lines, locations = { locationHeader }, {}
    for _, mark in ipairs(saved) do
        if mark.map ~= map or mark.name:lower() ~= name:lower() then locations[#locations + 1] = mark end
    end
    locations[#locations + 1] = { map = map, name = name, position = position, yaw = yaw }
    for _, mark in ipairs(locations) do
        local pos = mark.position
        lines[#lines + 1] = ("%s\t%s\t%.9g\t%.9g\t%.9g\t%.9g"):format(
            mark.map, mark.name, pos.X, pos.Y, pos.Z, mark.yaw)
    end
    local data = table.concat(lines, "\n") .. "\n"
    if #data > 65536 then error("De locatielijst is vol.", 0) end
    writeSettings(path, data)
    refreshLocations(locations, map, name)
    return "Locatie opgeslagen: " .. name
end

local function teleportToLocation()
    local pawn = player()
    local map, name = locationMap(pawn), menu.Get("locations", "saved")
    if not validLocationName(name) then error("Kies eerst een opgeslagen locatie.", 0) end
    for _, mark in ipairs(readLocations()) do
        if mark.map == map and mark.name == name then
            pawn:TeleportPlayer(mark.position, mark.yaw)
            return "Geteleporteerd naar " .. name
        end
    end
    error("Deze locatie hoort niet bij de huidige kaart.", 0)
end

register("locations", "Opgeslagen locaties", "Wereld", {
    row(
        { type = "textinput", id = "name", label = "Locatienaam", default = "", fill = false, fieldWidth = 210 },
        button("save", "Hier opslaan", saveLocation)
    ),
    { type = "dropdown", id = "saved", label = "Locaties op deze kaart", searchable = true,
        options = emptyLocations, default = "", maxVisible = 8 },
    button("teleport", "Ga naar locatie", teleportToLocation),
})

local profileHeader = "mvleest-code FNAFSB profile 1"

local function profilePath()
    local name = tostring(menu.Get("profiles", "name") or "")
    if #name > 40 or not name:match("^[%w_%-]+$") then
        error("Gebruik 1-40 letters, cijfers, streepjes of underscores.", 0)
    end
    return settingsDirectory() .. "mvleest-profile-" .. name .. ".txt", name
end

local function saveProfile()
    local path, name = profilePath()
    local lines = { profileHeader }
    for _, control in ipairs(profileControls) do
        if menu.Get(control.section, control.id) == true then
            lines[#lines + 1] = control.profileKey
        end
    end
    writeSettings(path, table.concat(lines, "\n") .. "\n")
    return "Profiel " .. name .. " opgeslagen."
end

local function loadProfile()
    player()
    local path, name = profilePath()
    local file = io.open(path, "rb") or io.open(path .. ".bak", "rb")
    if not file then error("Profiel " .. name .. " bestaat nog niet.", 0) end
    local data = file:read(8193) or ""
    file:close()
    if #data > 8192 then error("Het profielbestand is te groot.", 0) end
    local header, contents = data:match("^([^\n]+)\n(.*)$")
    if header ~= profileHeader then error("Onbekend profielbestand.", 0) end

    local enabled = {}
    for entry in contents:gmatch("[^\n]+") do
        if not entry:match("^[%w_]+%.[%w_]+$") then error("Het profielbestand is ongeldig.", 0) end
        enabled[entry] = true
    end
    local failed = 0
    for _, control in ipairs(profileControls) do
        local desired = enabled[control.profileKey] == true
        if (menu.Get(control.section, control.id) == true) ~= desired then
            menu.Set(control.section, control.id, desired)
            control.onChange(desired)
            if (menu.Get(control.section, control.id) == true) ~= desired then failed = failed + 1 end
        end
    end
    if failed > 0 then
        return ("Profiel %s geladen. %d opties waren niet beschikbaar."):format(name, failed)
    end
    return "Profiel " .. name .. " geladen."
end

register("profiles", "Trainerprofielen", "Profielen", {
    { type = "textinput", id = "name", label = "Profielnaam", default = "standaard" },
    row(button("save", "Opslaan", saveProfile), button("load", "Laden", loadProfile)),
})

local function copySaveFile(source, destination)
    local input = io.open(source, "rb")
    if not input then return false end
    local data = input:read("*a") or ""
    input:close()
    local output, openError = io.open(destination, "wb")
    if not output then error(openError, 0) end
    local wrote, writeError = output:write(data)
    local closed, closeError = output:close()
    if not wrote or not closed then error(writeError or closeError, 0) end
    return true
end

local function backupSaves()
    if not menu.Get("backup", "confirm") then
        error("Vink eerst de back-upbevestiging aan.", 0)
    end
    local directory = settingsDirectory()
    local stamp = os.date("%Y%m%d-%H%M%S")
    local copied = 0
    for slot = 0, 9 do
        local source = directory .. "SaveGameSlot" .. slot .. ".sav"
        local destination = source .. ".mvleest-" .. stamp .. ".bak"
        if copySaveFile(source, destination) then copied = copied + 1 end
    end
    menu.Set("backup", "confirm", false)
    if copied == 0 then error("Geen SaveGameSlot*.sav gevonden in de game-opslagmap.", 0) end
    return ("%d savegame(s) geback-upt (%s). Laden gebeurt handmatig door de backup terug te zetten."):format(copied, stamp)
end

register("backup", "Savegame-back-up", "Voortgang", {
    { type = "checkbox", id = "confirm", label = "Ik wil een back-up maken", default = false },
    button("save", "Savegames back-uppen", backupSaves),
})

for _, tab in ipairs(tabs) do
    register("status_" .. tab, "Status", tab, {
        { type = "label", id = "message", label = "Speelsessie actief." },
    })
end

menu.OnOpen(function()
    local ok, pawnOrReason = pcall(player)
    if ok then
        local listed, message = pcall(function()
            refreshLocations(readLocations(), locationMap(pawnOrReason))
        end)
        report(listed and "Speelsessie actief." or message)
        local loaded, itemStatus = pcall(refreshCollectibles)
        menu.SetLabel("status_Verzamelitems", "message", loaded and itemStatus or tostring(itemStatus))
    else
        report(pawnOrReason)
    end
end)

print("[FnafSBTrainer] mvleest-code trainer geladen. Druk op Insert.\n")
