local menu = require("ModMenu.ModMenu")
local ue = require("UEHelpers")
local active = {}
local refills = {}
local debugCameraManager
local resetJumpscareGuard
local profileControls = {}
local profileKeys = {}
local awardPassByHint, giveEquipment
local setBlasterShots
local setFazcamFlashes
local tabs = { "Player", "Equipment", "Freddy", "World", "Cameras", "AI", "Ruin", "Collectibles", "Progress", "Profiles" }
local cheatClass = "/Script/fnaf9.FNAFCheatManager"

local function valid(object)
    return object ~= nil and object:IsValid()
end

local function requireObject(object, message)
    if not valid(object) then error(message, 0) end
    return object
end

-- UE4SS geeft bij GetWorld() voor actors in een gestreamd subniveau de wereld van dat
-- subniveau terug, niet de speelwereld. Het niveau (de outer van een actor) weet wel in
-- welke wereld het geladen is: OwningWorld. Dat is dus de echte wereld van een actor.
local function worldOf(actor)
    local ok, owning = pcall(function() return actor:GetOuter().OwningWorld end)
    if ok and valid(owning) then return owning end
    return actor:GetWorld()
end

local function sameWorld(actor, other)
    if not valid(actor) or not valid(other) then return false end
    local first, second = worldOf(actor), worldOf(other)
    return valid(first) and valid(second) and first:GetAddress() == second:GetAddress()
end

local function player()
    local viewport = requireObject(ue.GetGameViewportClient(), "The game world is loading.")
    local controller = requireObject(ue.GetGameplayStatics():GetPlayerController(viewport, 0),
        "The local player is not available yet.")
    local pawn = requireObject(controller:K2_GetPawn(), "The local player is not controlling a character yet.")
    local character = requireObject(StaticFindObject("/Script/fnaf9.FNAFBasePlayerCharacter"),
        "The character class is not loaded yet.")
    if not pawn:IsA(character) then
        error("The local player is in a menu or transition.", 0)
    end
    return pawn, controller
end


-- Is het spel echt speelbaar? Tijdens het laden bestaat het personage al, maar dan is het beeld
-- zwart ingefade of staat er een laadscherm van de game. De HUD-onderdelen wachten hierop.
-- Het resultaat wordt 0,5 s bewaard; het zoeken naar een laadscherm (FindAllOf) maar 1x per s.
local readyState = { checked = -1, value = false, widgetsChecked = -1, loading = false, logged = {} }
local function gameReady()
    local now = os.clock()
    if now - readyState.checked < .5 then return readyState.value end
    readyState.checked = now
    local ok, _, controller = pcall(player)
    local ready = ok
    if ready then
        pcall(function()
            local fade = controller.PlayerCameraManager.FadeAmount
            if type(fade) == "number" and fade > .9 then ready = false end
        end)
    end
    -- Alleen in de eerste minuut na een nieuwe wereld zoeken (daar staan de laadschermen).
    if ok then
        pcall(function()
            local address = controller:GetWorld():GetAddress()
            if readyState.world ~= address then readyState.world, readyState.worldSince = address, now end
        end)
    end
    if not (readyState.worldSince and now - readyState.worldSince < 60) then readyState.loading = false end
    if ready and readyState.worldSince and now - readyState.worldSince < 60
        and now - readyState.widgetsChecked >= 1 then
        readyState.widgetsChecked = now
        readyState.loading = false
        pcall(function()
            for _, widget in ipairs(FindAllOf("UserWidget") or {}) do
                local className = widget:GetClass():GetFName():ToString()
                local lower = className:lower()
                if (lower:find("loading", 1, true) or lower:find("loadscreen", 1, true))
                    and widget:IsInViewport() and widget:IsVisible() then
                    readyState.loading = true
                    if not readyState.logged[className] then
                        readyState.logged[className] = true
                        print("[FnafSBTrainer] HUD waits for loading screen: " .. className .. "\n")
                    end
                    break
                end
            end
        end)
    end
    if readyState.loading then ready = false end
    -- Het laadscherm van de game is geen UMG-scherm en de spelklok loopt al. Wel betrouwbaar:
    -- tijdens het laden beweegt de speler niet. Pas na de eerste stap of kijkbeweging in een
    -- nieuwe wereld is de HUD welkom.
    if ok then
        pcall(function()
            local pawn = select(2, pcall(player))
            local here = pawn:K2_GetActorLocation()
            local yaw = controller:GetControlRotation().Yaw
            if readyState.startWorld ~= readyState.world then
                readyState.startWorld, readyState.moved = readyState.world, false
                readyState.start = { X = here.X, Y = here.Y, yaw = yaw }
            end
            if not readyState.moved then
                local start = readyState.start
                local dx, dy = here.X - start.X, here.Y - start.Y
                local turned = math.abs((yaw - start.yaw + 180) % 360 - 180)
                if dx * dx + dy * dy > 40 * 40 or turned > 3 then readyState.moved = true end
            end
        end)
        if not readyState.moved then ready = false end
    end
    readyState.value = ready
    return ready
end

-- Doorzichtigheid van de vaste HUD-blokken (kompas, minimap, afstands-HUD, batterij). Elk blok
-- meldt zijn widget hier aan; een lus zet de ingestelde dekking (instelling HUD appearance).
local hudRoots = {}
local function registerHudRoot(widget)
    hudRoots[#hudRoots + 1] = { widget = widget }
end
local function applyHudOpacity()
    local opacity = math.max(20, math.min(100, tonumber(menu.Get("hudLook", "opacity")) or 70)) / 100
    for index = #hudRoots, 1, -1 do
        local entry = hudRoots[index]
        if not valid(entry.widget) then
            table.remove(hudRoots, index)
        elseif entry.opacity ~= opacity then
            entry.opacity = opacity
            pcall(function() entry.widget:SetRenderOpacity(opacity) end)
        end
    end
end
_G.FnafSBTrainerHudOpacityTick = function() pcall(applyHudOpacity) end
LoopInGameThreadWithDelay(250, _G.FnafSBTrainerHudOpacityTick)

-- Kleur van de neonranden van alle HUD-blokken. Standaard rood; de nacht- en thermische kijker
-- zetten hudTheme.name, waarna de randen meekleuren (de doorzichtigheid van elke rand blijft).
local hudTheme = { name = "default" }
local hudThemeColors = {
    default = { 1, .10, .16 }, night = { .25, 1, .35 }, whiteHot = { .88, .9, .92 }, ironbow = { 1, .55, .1 }, rainbow = { 1, .85, .1 },
}
local hudFrames = {}
local function registerHudFrame(widget, alpha)
    hudFrames[#hudFrames + 1] = { widget = widget, alpha = alpha or .9 }
    return widget
end
local function applyHudTheme()
    local color = hudThemeColors[hudTheme.name] or hudThemeColors.default
    for index = #hudFrames, 1, -1 do
        local entry = hudFrames[index]
        if not valid(entry.widget) then
            table.remove(hudFrames, index)
        elseif entry.theme ~= hudTheme.name then
            entry.theme = hudTheme.name
            pcall(function() entry.widget:SetBrushColor({ R = color[1], G = color[2], B = color[3], A = entry.alpha }) end)
        end
    end
end
_G.FnafSBTrainerHudThemeTick = function() pcall(applyHudTheme) end
-- Neonrand als vier dunne lijnen (geen vol rood vlak eronder), zodat het vlak erbinnen
-- echt donker en doorzichtig kan zijn zonder roze te kleuren.
_G.FnafSBTrainerHudOutline = function(place, x, y, w, h, color)
    for _, side in ipairs({ { x, y, w, 2 }, { x, y + h - 2, w, 2 }, { x, y, 2, h }, { x + w - 2, y, 2, h } }) do
        registerHudFrame((place("Border", side[1], side[2], side[3], side[4])), color.A):SetBrushColor(color)
    end
end
LoopInGameThreadWithDelay(250, _G.FnafSBTrainerHudThemeTick)
-- FindAllOf doorloopt alle objecten van de game en is daardoor duur. Subsystemen veranderen
-- alleen bij een nieuwe wereld of sessie, dus de trainer onthoudt ze zolang de outer klopt.
local subsystemCache = {}

local function subsystem(class, worldScoped)
    local pawn = player()
    local instance = requireObject(worldScoped and pawn:GetWorld() or ue.GetGameInstance(),
        "No active game session.")
    local key = class .. (worldScoped and "@world" or "@game")
    local cached = subsystemCache[key]
    if cached and valid(cached.object) and cached.outer == instance:GetAddress() then return cached.object end
    for _, object in ipairs(FindAllOf(class) or {}) do
        if valid(object) then
            local outer = object:GetOuter()
            if valid(outer) and outer:GetAddress() == instance:GetAddress() then
                subsystemCache[key] = { object = object, outer = outer:GetAddress() }
                return object
            end
        end
    end
    subsystemCache[key] = nil
    error(class .. " is not loaded in this session.", 0)
end

local function inventory()
    return subsystem("FNAFInventorySystem")
end

local function cheatManager()
    local _, controller = player()
    local class = requireObject(StaticFindObject(cheatClass), "The FNAF cheat manager is missing.")
    local manager = controller.CheatManager
    if not valid(manager) or not manager:IsA(class) then
        manager = requireObject(StaticConstructObject(class, controller), "The cheat manager could not start.")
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
    report(ok and (result or label .. " done.") or tostring(result))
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

-- Actieve schakelaars staan onder "sectie.id": verschillende secties gebruiken soms dezelfde
-- id (zoals "spawn" bij AI en bij M.X.E.S.), en die mogen elkaars oude waarde niet overschrijven.
local function toggle(section, id, label, target, read, write, value)
    local key = section .. "." .. id
    return { type = "checkbox", id = id, label = label, default = false, saveInProfile = true,
        onChange = function(enabled)
            local ok = run(label .. (enabled and " on" or " off"), function()
                if enabled then
                    local object = target()
                    object = requireObject(object, "This feature is not available.")
                    local previous = read(object)
                    write(object, value, previous)
                    active[key] = { object = object, previous = previous, write = write, section = section,
                        id = id, target = target, read = read, value = value }
                else
                    local entry = active[key]
                    if not entry then return end
                    if valid(entry.object) then entry.write(entry.object, entry.previous) end
                    active[key] = nil
                end
            end)
            if not ok then menu.Set(section, id, active[key] ~= nil) end
        end }
end

local function flag(section, id, label, target, property)
    return toggle(section, id, label, target,
        function(object) return object[property] end,
        function(object, value) object[property] = value end, true)
end

local function refreshActiveEffects()
    for _, entry in pairs(active) do
        pcall(function()
            local object = entry.target()
            if not valid(object) then return end
            if not valid(entry.object) or object:GetAddress() ~= entry.object:GetAddress() then
                local previous = entry.read(object)
                entry.write(object, entry.value, previous)
                if valid(entry.object) then entry.write(entry.object, entry.previous) end
                entry.object, entry.previous = object, previous
            end
        end)
    end
end
_G.FnafSBTrainerEffectsTick = refreshActiveEffects
LoopInGameThreadWithDelay(1000, refreshActiveEffects)

local function resetEffects()
    if resetJumpscareGuard then resetJumpscareGuard() end
    for id, entry in pairs(refills) do
        refills[id] = nil
        menu.Set(entry.section, id, false)
    end
    for key, entry in pairs(active) do
        if valid(entry.object) then entry.write(entry.object, entry.previous) end
        active[key] = nil
        menu.Set(entry.section, entry.id, false)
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
            if sameWorld(owner, pawn) then
                local point = owner:K2_GetActorLocation()
                local distance = (point.X - here.X)^2 + (point.Y - here.Y)^2 + (point.Z - here.Z)^2
                if distance < best then nearest, best = door, distance end
            end
        end
    end
    return requireObject(nearest, "No loaded door within 4.5 meters.")
end

local function register(id, title, tab, items)
    for index, item in ipairs(items) do
        if item.type == "button" then items[index] = row(item) end
        for _, control in ipairs(item.items or { item }) do
            local profileKey = (control.profileSection or id) .. "." .. tostring(control.id)
            if control.saveInProfile and not profileKeys[profileKey] then
                -- Een sectie die opnieuw wordt geregistreerd (HUD-camera's) telt maar één keer mee.
                profileKeys[profileKey] = true
                profileControls[#profileControls + 1] = {
                    section = id, id = control.id, onChange = control.onChange, profileKey = profileKey,
                }
            end
        end
    end
    menu.Register({ id = id, title = title, tab = tab, items = items })
end

local function rgba(red, green, blue, alpha)
    return { R = red, G = green, B = blue, A = alpha or 1.0 }
end

-- Neonstijl, gelijk aan de cameravensters: diepzwart, rode neonaccenten en zilverwitte tekst.
local text = rgba(0.90, 0.91, 0.95)
local muted = rgba(0.58, 0.58, 0.64)
local violet = rgba(0.84, 0.85, 0.90) -- knoptekst
local pink = rgba(1, 0.12, 0.20) -- neonrood accent
local panel = rgba(0.012, 0.006, 0.010, 0.96)
local field = rgba(0.060, 0.030, 0.038)
local buttonBg = rgba(0.085, 0.034, 0.046)
local selected = rgba(0.46, 0.035, 0.085)

-- The shell and input handling remain ModMenu's. These modules are loaded
-- per Lua mod, so the presentation changes apply only to this trainer.
local function applyMenuChrome()
    local umg = package.loaded["ModMenu.core.umg"]
    local dock = package.loaded["ModMenu.shell.dock"]
    local tabBar = package.loaded["ModMenu.shell.tabs"]
    if not (umg and dock and tabBar) then return end

    -- Knoppen in een rij delen de breedte gelijk, zodat rijen strak uitgelijnd zijn.
    if not umg.trainerFill then
        umg.trainerFill = true
        local originalAdd = umg.AddToContent
        umg.AddToContent = function(ctx, widget, opts)
            if ctx and ctx.layout == "horizontal" and ctx.item and ctx.item.type == "button" then
                opts = opts or {}
                if opts.fill == nil then opts.fill = true end
            end
            return originalAdd(ctx, widget, opts)
        end
    end

    -- Keuzelijsten zijn geen pull-down meer: de lijst (met zoekveld) staat altijd open en
    -- scrollt zelf als hij langer is dan zijn maximale hoogte. Een keuze klapt hem niet dicht.
    local dropdown = package.loaded["ModMenu.widgets.dropdown"]
    if dropdown and not dropdown.trainerInline then
        dropdown.trainerInline = true
        local originalBuild, originalPoll = dropdown.build, dropdown.poll
        local originalOptionClick, originalCollapseAll = dropdown.pollOptionClick, dropdown.collapseAll
        local originalHeaderClick = dropdown.pollHeaderClick

        -- Lijst openzetten en de rijen opnieuw tekenen met de huidige keuze gemarkeerd.
        -- Een ingetypte zoekterm blijft staan: de volgende poll filtert er opnieuw op.
        local function openInline(ctrl, ctx)
            local filter = ctrl.searchFilter or ""
            ctrl.expanded = true
            pcall(function() ctrl.optionsBox:SetVisibility(0) end)
            pcall(function() ctrl.headerBtn:SetVisibility(1) end)
            dropdown.refreshLive(ctrl, ctrl.list, ctrl.selectedValue or false, ctx.values, ctrl.valueKey)
            if filter ~= "" and ctrl.searchBox then pcall(function() ctrl.searchBox:SetText(FText(filter)) end) end
        end

        dropdown.build = function(ctx)
            local item = ctx.item
            item.maxVisible = item.inlineRows or 150
            item.listMaxHeight = item.listMaxHeight or 230
            originalBuild(ctx)
            local ctrl = ctx.liveControls[#ctx.liveControls]
            if ctrl and ctrl.kind == "dropdown" then
                ctrl.inline = true
                openInline(ctrl, ctx)
            end
        end
        dropdown.poll = function(ctrl, ctx)
            originalPoll(ctrl, ctx)
            if ctrl.inline and not ctrl.expanded then openInline(ctrl, ctx) end
        end
        dropdown.pollOptionClick = function(ctrl, ctx)
            local consumed = originalOptionClick(ctrl, ctx)
            if ctrl.inline and not ctrl.expanded then openInline(ctrl, ctx) end
            return consumed
        end
        dropdown.pollHeaderClick = function(ctrl, ctx)
            if ctrl.inline then return false end -- de kop is verborgen
            return originalHeaderClick(ctrl, ctx)
        end
        dropdown.collapseAll = function(liveControls, exceptCtrl)
            local others = {}
            for _, ctrl in ipairs(liveControls or {}) do
                if not ctrl.inline then others[#others + 1] = ctrl end
            end
            return originalCollapseAll(others, exceptCtrl)
        end
    end

    -- Het paneel horizontaal in het midden van het scherm in plaats van tegen een rand.
    local dockMath = package.loaded["ModMenu.core.dockmath"]
    if dockMath then
        dockMath.PercentRect = function(config)
            local width = config.widthFrac or 0.32
            local left = (1 - width) / 2
            return { minX = left, maxX = left + width, minY = config.topFrac or 0, maxY = 1 - (config.bottomFrac or 0) }
        end
    end

    -- Selectievakjes met cell = true worden toggle-knoppen die de rij gelijk verdelen,
    -- zodat een lijst in twee nette, even brede kolommen staat.
    local checkbox = package.loaded["ModMenu.widgets.checkbox"]
    local buttonWidget = package.loaded["ModMenu.widgets.button"]
    if checkbox and buttonWidget and not checkbox.trainerCells then
        checkbox.trainerCells = true
        local originalBuild = checkbox.build
        checkbox.build = function(ctx)
            local item = ctx.item
            if not item.cell or ctx.layout ~= "horizontal" then return originalBuild(ctx) end
            local vkey = ctx.ValueKey(ctx.section.id, item.id)
            local current = ctx.values[vkey]
            if current == nil then
                current = item.default and true or false
                ctx.values[vkey] = current
            end
            local widget, label = ctx.umg.CreateTextButton(ctx.contentBox, ctx.namePrefix, checkbox.Caption(item, current))
            ctx.umg.AddToContent(ctx, widget, { fill = true })
            local ctrl = {
                kind = "checkbox", sectionId = ctx.section.id, item = item, widget = widget,
                label = label, labelWidget = label, valueKey = vkey, asButton = true, wasPressed = false,
                paintItem = { active = current == true, enabled = true, variant = "default" },
            }
            pcall(buttonWidget.applyChrome,
                { kind = "checkbox", widget = widget, labelWidget = label, item = ctrl.paintItem }, ctx)
            table.insert(ctx.liveControls, ctrl)
        end
    end

    dock.BuildChrome = function(state, content)
        local titleRow = content:GetChildAt(0)
        local title = titleRow:GetChildAt(0)
        umg.StyleText(title, state.config.fontTitle, pink)
        local hint = content:GetChildAt(1)
        umg.StyleText(hint, state.config.fontHint, muted)
        umg.SetLabelText(hint, "Insert / Close")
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
    cursorMode = "modmenu",
    ignoreLook = true, dock = "right", widthFrac = 0.47,
    fontItem = 16, fontTitle = 28, fontSection = 19, theme = "dark",
    showClose = false,
    colors = {
        panelBg = panel, panelBorder = rgba(1, 0.12, 0.20, 0.85),
        textPrimary = text, textMuted = muted, textAccent = pink, textStatus = pink,
        buttonBg = buttonBg, buttonText = violet,
        buttonBgPrimary = selected, buttonTextPrimary = text,
        buttonBgSecondary = buttonBg, buttonTextSecondary = text,
        buttonBgInfo = buttonBg, buttonTextInfo = text,
        buttonBgDisabled = rgba(0.04, 0.03, 0.035), buttonTextDisabled = muted,
        buttonBgActive = selected, buttonTextActive = text,
        buttonBgSuccess = buttonBg, buttonTextSuccess = violet,
        buttonBgWarning = rgba(0.20, 0.08, 0.03), buttonTextWarning = text,
        buttonBgDanger = rgba(0.30, 0.02, 0.05), buttonTextDanger = text,
        overlayDim = rgba(0, 0, 0, 0.6),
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

-- Vaste volgorde van de secties per tab. De ModMenu toont secties in registratievolgorde;
-- een latere Register met dezelfde id vervangt de inhoud maar houdt deze plek.
for _, entry in ipairs({
    { "player", "Player" }, { "movement", "Player" }, { "vision", "Player" }, { "interaction", "Player" },
    { "equipment", "Equipment" }, { "crosshair", "Equipment" }, { "aimAssist", "Equipment" }, { "rapidFire", "Equipment" }, { "blasterScope", "Equipment" }, { "blasterSkin", "Equipment" }, { "batteryHud", "Equipment" }, { "flashlightBoost", "Equipment" }, { "refill", "Equipment" },
    { "freddyPower", "Freddy" }, { "freddyHud", "Freddy" }, { "freddy", "Freddy" }, { "upgrades", "Freddy" },
    { "hudLook", "World" }, { "minimap", "World" }, { "locations", "World" }, { "landmarks", "World" }, { "world", "World" },
    { "time", "World" }, { "camera", "World" },
    { "hudCameras", "Cameras" }, { "cameraLook", "Cameras" },
    { "ai", "AI" }, { "aiManager", "AI" }, { "animatronics", "AI" },
    { "compass", "AI" }, { "edgeWarning", "AI" }, { "targetHud", "AI" }, { "distanceHud", "AI" },
    { "rabbit", "Ruin" }, { "mxes", "Ruin" }, { "mask", "Ruin" },
    { "collectibles", "Collectibles" },
    { "progress", "Progress" }, { "mission", "Progress" }, { "backup", "Progress" },
    { "profiles", "Profiles" },
}) do
    menu.Register({ id = entry[1], title = entry[1], tab = entry[2], items = {} })
end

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
            print("[FnafSBTrainer] Lethal jumpscare made non-lethal.\n")
        end
    end)
    if not ok then print("[FnafSBTrainer] Jumpscare protection: " .. tostring(message) .. "\n") end
end

local function setJumpscareGuard(enabled)
    local ok = run("Jumpscare protection", function()
        if enabled and not possessHook then
            local pre, post = RegisterHook("/Script/Engine.Controller:Possess", protectPossessedPawn)
            possessHook = { pre, post }
        end
        jumpscareGuard = enabled
        return enabled and "Jumpscare protection active." or "Jumpscare protection off."
    end)
    if not ok then menu.Set("player", "jumpscareGuard", jumpscareGuard) end
end

resetJumpscareGuard = function()
    jumpscareGuard = false
    menu.Set("player", "jumpscareGuard", false)
end

register("player", "Basics", "Player", {
    { type = "checkbox", id = "jumpscareGuard", label = "Jumpscare protection (experimental)",
        default = false, saveInProfile = true, onChange = setJumpscareGuard },
    flag("player", "stamina", "Infinite stamina", inventory, "bUnlimitedStamina"),
    toggle("player", "damage", "Protection from normal damage", player,
        function(pawn) return pawn.bCanBeDamaged end,
        function(pawn, value) pawn.bCanBeDamaged = value end, false),
    toggle("player", "cloak", "Invisible to enemies (debug)", cheatManager,
        function(object) return object:GetDebugCloaking() end,
        function(object, value) object:SetDebugCloaking(value) end, true),
    toggle("player", "collision", "Walk through walls", player,
        function(pawn)
            return { collision = pawn:GetActorEnableCollision(), mode = pawn.CharacterMovement.MovementMode }
        end,
        function(pawn, state)
            pawn.CharacterMovement:SetMovementMode(state.mode, 0)
            pawn:SetActorEnableCollision(state.collision)
        end, { collision = false, mode = 5 }),
    toggle("player", "jump", "High jumps", function() return player().CharacterMovement end,
        function(movement) return movement.JumpZVelocity end,
        function(movement, value) movement.JumpZVelocity = value end, 900),
    toggle("player", "speed", "Faster walking", function() return player().CharacterMovement end,
        function(movement) return movement.MaxWalkSpeed end,
        function(movement, value) movement.MaxWalkSpeed = value end, 850),
    button("reset", "Reset temporary options", resetEffects),
})

do
    local instant = false
    local changed = {}
    local tapTime = 0.001

    local function restore()
        for key, entry in pairs(changed) do
            if valid(entry.component) and entry.component.HoldToCollectTime == entry.applied then
                entry.component.HoldToCollectTime = entry.previous
            end
            changed[key] = nil
        end
    end

    local function update()
        local ready, pawn = pcall(player)
        if not ready then return end
        for key, entry in pairs(changed) do
            if not valid(entry.component) then changed[key] = nil end
        end
        for _, component in ipairs(FindAllOf("PlayerInteractHoldComponent_C") or {}) do
            local owner = valid(component) and component:GetOwner()
            if owner and sameWorld(owner, pawn) then
                local duration = component.HoldToCollectTime
                if type(duration) == "number" and duration > tapTime * 1.01 then
                    local key = component:GetAddress()
                    component.HoldToCollectTime = tapTime
                    changed[key] = { component=component, previous=duration, applied=component.HoldToCollectTime }
                end
            end
        end
    end

    local function tick()
        if not instant then return end
        local ok, reason = pcall(update)
        if not ok then
            instant = false
            restore()
            menu.Set("interaction", "instant", false)
            report("Instant interaction: " .. tostring(reason))
        end
    end
    register("interaction", "Interaction", "Player", {
        { type="checkbox", id="instant", label="Instant pickups and save stations",
            default=false, saveInProfile=true, onChange=function(enabled)
                instant = enabled
                if not enabled then restore() end
            end },
    })
    _G.FnafSBTrainerInteractionTick = tick
    LoopInGameThreadWithDelay(2000, tick)
end

local refillBlaster

local equipmentChoices = {
    { label = "Fazblaster", value = "blaster" },
    { label = "FazCam", value = "fazcam" },
    { label = "Flashlight", value = "flashlight" },
    { label = "Fazwatch", value = "fazwatch" },
}

local function refillSelectedEquipment()
    local choice = menu.Get("equipment", "selected")
    if choice == "blaster" then
        local pawn = player()
        return refillBlaster(inventory(), pawn)
    elseif choice == "fazcam" then
        inventory():ResetFlashes()
        return "FazCam flashes refilled."
    elseif choice == "flashlight" then
        inventory():ResetFlashlightPower()
        return "Flashlight power refilled."
    elseif choice == "fazwatch" then
        local inv = inventory()
        inv:SetPowerLevel_Fazwatch(inv.FazwatchMaxPowerLevel)
        return "Fazwatch power refilled."
    end
    error("Choose equipment from the list first.", 0)
end

register("equipment", "Equipment", "Equipment", {
    { type = "dropdown", id = "selected", label = "Choose equipment", searchable = true,
        placeholder = "Fazblaster or FazCam...", options = equipmentChoices,
        default = "blaster", maxVisible = 4 },
    row(button("giveSelected", "Give item", function() return giveEquipment() end),
        button("refillSelected", "Refill (F8)", refillSelectedEquipment)),
    row(
        number("blasterShots", "Fazblaster ammo", 10, 0, 100),
        button("setBlasterShots", "Set ammo", function() return setBlasterShots() end)
    ),
    row(
        number("fazcamFlashes", "FazCam flashes", 3, 0, 20),
        button("setFazcamFlashes", "Set flashes", function() return setFazcamFlashes() end)
    ),
})

local function upgrade(index, label)
    return button("upgrade" .. index, label, function() cheatManager():UpgradeFreddy(index) end)
end

register("upgrades", "Upgrades", "Freddy", {
    row(upgrade(0, "Power upgrade"), upgrade(1, "Monty's Claws")),
    row(upgrade(2, "Chica's Voice Box"), upgrade(3, "Roxy's Eyes")),
})

register("world", "Nearest door", "World", {
    row(
        button("doorOpen", "Open", function() nearbyDoor():ForceOpen() end),
        button("doorClose", "Close", function() nearbyDoor():ForceClose() end),
        button("doorUnlock", "Unlock", function() nearbyDoor():SetLockedForPlayer(false) end)
    ),
})

register("progress", "Progress (written to your save)", "Progress", {
    row(
        number("security", "Badge level", 10, 0, 10),
        button("applySecurity", "Apply badge", function()
            inventory():SetSecurityLevel(menu.Get("progress", "security"))
        end)
    ),
    row(
        number("party", "Party Passes", 1, 0, 10),
        button("applyParty", "Apply passes", function()
            inventory():SetPartyLevel(menu.Get("progress", "party"))
        end)
    ),
    row(
        button("partyPass", "Party Pass", function() return awardPassByHint("party") end),
        button("fazerPass", "Fazer Blast Pass", function() return awardPassByHint("fazer") end),
        button("golfPass", "Monty Golf Pass", function() return awardPassByHint("golf") end)
    ),
    row(
        number("hour", "Hour", 6, 0, 23),
        number("minute", "Minute", 0, 0, 59),
        button("clock", "Set clock", function()
            local clock = subsystem("GameClockSystem")
            clock:SetCurrentTime(menu.Get("progress", "hour"), menu.Get("progress", "minute"), false)
        end)
    ),
    { type = "checkbox", id = "confirm", label = "Give everything on this test save", default = false },
    button("all", "Add all inventory items", function()
        if not menu.Get("progress", "confirm") then error("Tick the test save option first.", 0) end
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
        if pawn:GetPlayerPawnType() == pawnType then return pawn end
        -- Freddy kan ook aan terwijl je als Gregory loopt: dan geldt het voor Freddy in de wereld
        -- en blijft het gelden als je instapt.
        if pawnType == 3 then
            local freddy = subsystem("AIManagementSystem", true):GetPawnForType(7)
            if valid(freddy) then return freddy end
            error("Freddy is not loaded here.", 0)
        end
        error("Control Gregory first.", 0)
    end, function(pawn)
        local state = {}
        for _, name in ipairs({ "RunSpeed", "SuperRunSpeed", "DefaultWalkSpeed" }) do
            local value = pawn[name]
            if type(value) == "number" and value > 0 then state[name] = value end
        end
        if not state.RunSpeed then error("Sprint speed is not available here.", 0) end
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

register("movement", "Movement", "Player", {
    sprint("movement", "sprintGregory", "Faster Gregory sprint", 2,
        { RunSpeed = 1050, SuperRunSpeed = 1350 }),
    toggle("movement", "gravity", "Low gravity", movement,
        function(object) return object.GravityScale end,
        function(object, value) object.GravityScale = value end, 0.3),
    toggle("movement", "air", "More air control", movement,
        function(object) return object.AirControl end,
        function(object, value) object.AirControl = value end, 1),
})

local function closeDebugCamera()
    if not valid(debugCameraManager) then debugCameraManager = nil; return end
    debugCameraManager:DisableDebugCamera()
    debugCameraManager = nil
    return "Free camera closed."
end

local function openDebugCamera()
    local manager = cheatManager()
    menu.Close()
    debugCameraManager = manager
    manager:EnableDebugCamera()
    if not valid(manager.DebugCameraControllerRef) then
        error("The debug camera did not attach. F6 returns to the player.", 0)
    end
    return "Free camera active. Press F6 to return."
end

if Key.F6 then
    RegisterKeyBind(Key.F6, function()
        ExecuteInGameThread(function()
            if debugCameraManager then run("Close free camera", closeDebugCamera) end
        end)
    end)
end

register("camera", "Free camera", "World", {
    button("free", "Free camera (F6 to return)", openDebugCamera),
})

local cameraChoices = {}
local cameraPreview
local cameraSerial = 0
local cameraHud = {}
local observedCameraFeeds = {}
local noCameras = { { label = "Choose a camera", value = "" } }

-- Onthoudt welke beeldbron uit de pool bij welke camera hoort. De trainer gebruikt dat om het
-- opname-onderdeel te vinden dat de game zelf voor die camera gebruikt. De blueprint laadt pas
-- met een speelwereld, dus de hook wordt geregistreerd zodra die bestaat.
do
    local path = "/Game/Blueprints/AI/CameraRenderTargetManager.CameraRenderTargetManager_C:GetPooledRenderTarget"
    local registered = false
    local function registerPoolHook()
        if registered then return end
        local found, fn = pcall(StaticFindObject, path)
        if not found or not valid(fn) then return end
        registered = true
        local ok, message = pcall(function()
            RegisterHook(path, function(_, cameraParam, poolParam)
                pcall(function()
                    local camera, pool = cameraParam:get(), poolParam:get()
                    if not valid(camera) or not valid(pool) then return end
                    local address = pool:GetAddress()
                    for id, entry in pairs(observedCameraFeeds) do
                        if entry.poolAddress == address then observedCameraFeeds[id] = nil end
                    end
                    observedCameraFeeds[camera:GetFullName()] = { pool = pool, poolAddress = address }
                end)
            end)
        end)
        if not ok then print("[FnafSBTrainer] Camera pool hook: " .. tostring(message) .. "\n") end
    end
    _G.FnafSBTrainerCameraHooksTick = registerPoolHook
    LoopInGameThreadWithDelay(3000, registerPoolHook)
end

local function objectLabel(value, fallback)
    local ok, name = pcall(function() return value:ToString() end)
    return ok and type(name) == "string" and name ~= "" and name or fallback
end

local function cameraList(quiet)
    local pawn = player()
    local choices = {}
    local seen = {}
    local searchCounts = {}
    local diagnostics = { valid = 0, class = 0, matching = 0 }
    local securityClass = requireObject(StaticFindObject("/Script/fnaf9.SecurityCamera"),
        "The security camera class is not loaded yet.")
    for _, className in ipairs({ "SecurityCamera" }) do
        local found = FindAllOf(className) or {}
        searchCounts[#searchCounts + 1] = className .. "=" .. #found
        for _, camera in ipairs(found) do
            local isValid = valid(camera)
            local isCamera = isValid and camera:IsA(securityClass)
            local inWorld = isCamera and sameWorld(camera, pawn)
            if isValid then diagnostics.valid = diagnostics.valid + 1 end
            if isCamera then diagnostics.class = diagnostics.class + 1 end
            if inWorld then diagnostics.matching = diagnostics.matching + 1 end
            if inWorld and not seen[camera:GetAddress()] then
                local id = camera:GetFullName()
                local cameraName = objectLabel(camera.CameraName, camera:GetFName():ToString())
                local distance = pawn:GetDistanceTo(camera) / 100
                -- Zelfde voorwaarden als de Fazwatch: de camera mag op de Fazwatch staan en is
                -- vrijgespeeld (false = alle ontgrendelde camera's, niet alleen die van de missie).
                local accessibleOk, accessible = pcall(function() return camera.FazwatchAccessible end)
                local unlockedOk, unlocked = pcall(function() return camera:IsCameraUnlocked(false) end)
                local fazwatch = (not accessibleOk or accessible ~= false) and (not unlockedOk or unlocked ~= false)
                if fazwatch then diagnostics.fazwatch = (diagnostics.fazwatch or 0) + 1 end
                choices[#choices + 1] = { label = cameraName, value = id, actor = camera, distance = distance,
                    fazwatch = fazwatch }
                seen[camera:GetAddress()] = true
            end
        end
    end
    if not quiet then print("[FnafSBTrainer] Camera search: " .. table.concat(searchCounts, ", ")
        .. "; valid=" .. diagnostics.valid .. "; class=" .. diagnostics.class
        .. "; same world=" .. diagnostics.matching .. "; on Fazwatch=" .. (diagnostics.fazwatch or 0)
        .. "; found=" .. #choices .. "\n") end
    table.sort(choices, function(a, b)
        if a.distance == b.distance then return a.value < b.value end
        return a.distance < b.distance
    end)
    return choices
end

-- Vinklijst voor de HUD: één selectievakje per geladen camera. De ModMenu kent geen
-- meervoudige keuzelijst, dus de sectie wordt bij elke cameralijst opnieuw geregistreerd.
local hudPickIds = {} -- camera-ID -> id van het selectievakje
local hudPickCameras = {} -- id van het selectievakje -> camera-ID
local syncHudCameras, clearHudCameras

local function hudPickerItems(options)
    local inHud = {}
    for _, entry in ipairs(cameraHud) do inHud[entry.id] = true end
    hudPickIds, hudPickCameras = {}, {}
    local items, boxes = {}, {}
    for index, option in ipairs(options) do
        local id = "cam" .. index
        hudPickIds[option.value], hudPickCameras[id] = id, option.value
        boxes[#boxes + 1] = { type = "checkbox", id = id, label = option.label, cell = true, showState = false,
            default = inHud[option.value] == true }
    end
    items[1] = { type = "checkbox", id = "auto", label = "Auto: show nearby Fazwatch cameras",
        default = false, saveInProfile = true }
    items[2] = number("autoCount", "Number of automatic cameras (1-6)", 4, 1, 6)
    items[3] = { type = "checkbox", id = "spotAlert", label = "Alert when an animatronic is in view (blinking frame and message)",
        default = true, saveInProfile = true }
    items[4] = row(number("opacity", "Camera opacity in % (20-100)", 75, 20, 100),
        number("size", "Camera size in % (50-100)", 70, 50, 100))
    items[5] = { type = "label", id = "grow",
        label = "A camera with an animatronic in view becomes fully visible and full size." }
    if #boxes == 0 then
        items[#items + 1] = { type = "label", id = "hint", label = "Open the menu in a game world to load cameras." }
    else
        items[#items + 1] = { type = "label", id = "hint", label = "Or pick your own: turn on up to 6 cameras and choose Update HUD." }
        for index = 1, #boxes, 2 do
            items[#items + 1] = row(boxes[index], boxes[index + 1])
        end
    end
    items[#items + 1] = row(
        button("apply", "Update HUD", function() return syncHudCameras() end),
        button("clear", "Clear HUD cameras", function() return clearHudCameras() end))
    return items, inHud
end

local function refreshHudPicker(options)
    local items, inHud = hudPickerItems(options)
    register("hudCameras", "HUD cameras", "Cameras", items)
    -- Een hergebruikt vakje kan nog de waarde van een andere camera hebben.
    for value, id in pairs(hudPickIds) do menu.Set("hudCameras", id, inHud[value] == true) end
end

local function refreshCameras()
    local cameras = cameraList()
    local options = { noCameras[1] }
    local places = { noCameras[1] }
    local counts = {}
    cameraChoices = {}
    for _, entry in ipairs(cameras) do
        counts[entry.label] = (counts[entry.label] or 0) + 1
        local name = entry.label
        if counts[name] > 1 then name = name .. " (" .. counts[name] .. ")" end
        local option = { label = ("%s — %.0f m"):format(name, entry.distance), value = entry.value }
        places[#places + 1] = option
        options[#options + 1] = option
        cameraChoices[entry.value] = entry
    end
    local checklist = {}
    for index = 2, #options do checklist[#checklist + 1] = options[index] end
    -- De lijsten staan open; een lege keuzeregel is alleen nodig als er geen camera is.
    if #checklist > 0 then table.remove(options, 1); table.remove(places, 1) end
    local selectedPlace = menu.Get("landmarks", "place")
    menu.SetOptions("landmarks", "place", places, cameraChoices[selectedPlace] and selectedPlace or "")
    refreshHudPicker(checklist)
    if #checklist == 0 then return "No loaded security cameras found." end
    return ("%d loaded cameras, sorted by distance."):format(#checklist)
end

local function selectedCamera(section, id)
    local choice = cameraChoices[menu.Get(section, id)]
    local pawn = player()
    if not choice or not valid(choice.actor) then error("Choose a loaded camera first.", 0) end
    if not sameWorld(choice.actor, pawn) then error("This camera is not in your current world. Choose Refresh list.", 0) end
    return choice, pawn
end

local function closeCameraFeed()
    if cameraPreview and valid(cameraPreview.widget) then cameraPreview.widget:RemoveFromParent() end
    cameraPreview = nil
    return "Camera feed closed."
end

local function closeHudCamera(index)
    local entry = table.remove(cameraHud, index)
    if entry and valid(entry.widget) then entry.widget:RemoveFromParent() end
    -- Houd de vinklijst gelijk met wat er echt in de HUD staat.
    if entry and hudPickIds[entry.id] then menu.Set("hudCameras", hudPickIds[entry.id], false) end
end

clearHudCameras = function()
    while #cameraHud > 0 do closeHudCamera(#cameraHud) end
    return "All cameras removed from the HUD."
end

-- Vraagt de camera een beeldbron uit de pool aan, zoals de Fazwatch doet. De trainer gebruikt
-- die alleen om het opname-onderdeel te vinden dat de game zelf voor deze camera gebruikt.
local function pooledCameraFeed(camera)
    local id = camera:GetFullName()
    local ok, reason = pcall(function() camera:GetRenderTarget() end)
    if not ok then error("Requesting the camera image failed: " .. tostring(reason), 0) end
    local feed = observedCameraFeeds[id]
    local pooled = feed and feed.pool
    if not valid(pooled) then error("This camera feed is no longer available. Choose Refresh list.", 0) end
    local targetOk, target = pcall(function() return pooled.RenderTarget end)
    if not targetOk or not valid(target) then
        error("The camera has an image source but no image yet.", 0)
    end
    return pooled, target
end

local function setImageTarget(image, target)
    local brushSet = pcall(function() image:SetBrushResourceObject(target) end)
    if not brushSet then image.Brush.ResourceObject = target end
end

local function cameraCaptures(camera)
    local _, target = pooledCameraFeed(camera)
    local matching, owned = {}, {}
    local owner, targetAddress = camera:GetAddress(), target:GetAddress()
    for _, component in ipairs(FindAllOf("SceneCaptureComponent2D") or {}) do
        local componentOwner = valid(component) and component:GetOwner()
        if componentOwner and valid(componentOwner) and componentOwner:GetAddress() == owner then
            owned[#owned + 1] = component
            local current = component.TextureTarget
            if valid(current) and current:GetAddress() == targetAddress then matching[#matching + 1] = component end
        end
    end
    if #matching == 0 and owned[1] then matching[1] = owned[1] end
    print(("[FnafSBTrainer] Camera capture %s: %d capture(s), %d linked\n")
        :format(camera:GetFName():ToString(), #owned, #matching))
    if #matching == 0 then error("This camera has no capture component.", 0) end
    return matching
end

local renderingLibrary

local function rendering()
    if not valid(renderingLibrary) then
        renderingLibrary = requireObject(StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary"),
            "The rendering library is not loaded.")
    end
    return renderingLibrary
end

-- Het Fazwatch-scherm toont het HDR-beeld van de camera via dit materiaal (parameter
-- RenderTarget); het materiaal zet het om naar een helder beeld met scanlines en flikkering.
local fazwatchMaterialPath = "/Game/ShadingAssets/Materials/CaptureTarget_MaterialPass_Inst.CaptureTarget_MaterialPass_Inst"
local materialLibrary
-- De HUD-camera's tonen een schoon beeld: alle effecten van het materiaal op 0 (ook namen die
-- misschien niet bestaan; dat kan geen kwaad).
local effectNames = { "ScanLineIntensity", "FlickeringIntensity", "PixelsIntensity", "ScanlineIntensity",
    "ScanLinesIntensity", "NoiseIntensity", "GrainIntensity", "DistortionIntensity", "VignetteIntensity",
    "ChromaticAberration", "GlitchIntensity", "InterferenceIntensity" }
local loggedMaterialParameters = false

-- Helderheid 0-10 wordt GlobalIntensity 0-2,5 (4 = 1,0, zoals de Fazwatch zelf).
local function styleFeedMaterial(entry)
    local material = entry.material
    if not valid(material) then return end
    local brightness = tonumber(menu.Get("cameraLook", "brightness")) or 4
    -- Echte nacht (nachtkijker, lampen uit): camerabeelden bijna zwart.
    if _G.FnafSBTrainerBlackout then brightness = brightness * .1 end
    if entry.styledBrightness == brightness then return end
    entry.styledBrightness = brightness
    pcall(function()
        material:SetScalarParameterValue(FName("GlobalIntensity"), brightness / 4)
        for _, name in ipairs(effectNames) do
            material:SetScalarParameterValue(FName(name), 0)
        end
        -- Deze horen bij de beeldberekening zelf (op 0: wit of zwart beeld): originele waarden.
        for name, value in pairs({ EffectBlend = 1, EffectMult = 1, PixelSim = 1, Curve = .8, Vignette = 0 }) do
            material:SetScalarParameterValue(FName(name), value)
        end
    end)
    if not loggedMaterialParameters then
        loggedMaterialParameters = true
        pcall(function()
            local names = {}
            local parent = StaticFindObject(fazwatchMaterialPath)
            parent.ScalarParameterValues:ForEach(function(_, value)
                local parameter = value:get()
                names[#names + 1] = parameter.ParameterInfo.Name:ToString() .. "=" .. tostring(parameter.ParameterValue)
            end)
            print("[FnafSBTrainer] Camera material parameters: " .. table.concat(names, ", ") .. string.char(10))
        end)
    end
end

-- Elk venster krijgt een eigen beeldbuffer, los van de pool van de game. Zo delen HUD-camera's
-- nooit een beeld en blijft de Fazwatch ongemoeid. Met het Fazwatch-materiaal is de buffer
-- HDR (RGBA16f) en blijft de opnamebron van de game gelijk; zonder materiaal valt de trainer
-- terug op een LDR-buffer (RGBA8) met FinalColorLDR.
local function createFeed(pawn, width, height)
    local world = pawn:GetWorld()
    local parent = StaticFindObject(fazwatchMaterialPath)
    local hdr = valid(parent)
    local target = requireObject(rendering():CreateRenderTarget2D(world, width, height, hdr and 6 or 2,
        { R = 0, G = 0, B = 0, A = 1 }, false), "Could not create an image buffer.")
    if not hdr then return target end
    local ok, material = pcall(function()
        materialLibrary = materialLibrary or StaticFindObject("/Script/Engine.Default__KismetMaterialLibrary")
        local instance = materialLibrary:CreateDynamicMaterialInstance(world, parent, FName("None"), 0)
        instance:SetTextureParameterValue(FName("RenderTarget"), target)
        return instance
    end)
    if ok and valid(material) then return target, material end
    print("[FnafSBTrainer] Fazwatch material unavailable, using LDR feed: " .. tostring(material) .. "\n")
    return requireObject(rendering():CreateRenderTarget2D(world, width, height, 2,
        { R = 0, G = 0, B = 0, A = 1 }, false), "Could not create an image buffer.")
end

local cameraLayout

-- Schermgrootte in UMG-eenheden (zonder DPI-schaal), zoals de doel-HUD die ook gebruikt.
local function viewportSize(pawn)
    cameraLayout = cameraLayout or StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary")
    local view = cameraLayout:GetViewportSize(pawn)
    local dpi = cameraLayout:GetViewportScale(pawn)
    if type(dpi) ~= "number" or dpi <= 0 then dpi = 1 end
    return view.X / dpi, view.Y / dpi
end

-- Neonstijl in de sfeer van het Security Breach-logo: diepzwart vlak, rode neonlijn met
-- gloed (gestapelde randen met afnemende dekking) en zilverwitte tekst in hoofdletters.
local neon = {
    line = rgba(1, 0.10, 0.16, 1),
    glow = { rgba(1, 0.10, 0.16, 0.08), rgba(1, 0.10, 0.16, 0.16), rgba(1, 0.12, 0.18, 0.34) },
    panel = rgba(0.015, 0.005, 0.01, 0.97),
    text = rgba(0.86, 0.87, 0.92, 1),
    rec = rgba(1, 0.12, 0.12, 1),
}

-- Zelfde opbouw als de afstands-HUD: een schermvullende widget met een canvas. Het venster
-- zelf is een frame in dat canvas dat via de slot wordt geplaatst. De *InViewport-functies
-- (ankers en grootte) plaatsten het venster buiten beeld.
local function buildCameraWindow(pawn, name, zOrder, width, height, caption, target)
    local ui = assert(package.loaded["ModMenu.core.umg"], "The trainer interface is not available.")
    local widget = ui.Construct("/Script/UMG.UserWidget", pawn:GetWorld(), name)
    local total = height + 30
    local ok, result = pcall(function()
        local tree = ui.Construct("/Script/UMG.WidgetTree", widget, name .. "_Tree")
        widget.WidgetTree = tree
        local canvas = ui.Construct("/Script/UMG.CanvasPanel", tree, name .. "_Canvas")
        tree.RootWidget = canvas
        local frame = ui.Construct("/Script/UMG.CanvasPanel", canvas, name .. "_Frame")
        local frameSlot = canvas:AddChildToCanvas(frame)
        frameSlot:SetSize({ X = width, Y = total })
        local count = 0
        local function place(kind, left, top, w, h)
            count = count + 1
            local child = ui.Construct("/Script/UMG." .. kind, frame, name .. "_" .. kind .. count)
            frame:AddChildToCanvas(child):SetOffsets({ Left = left, Top = top, Right = w, Bottom = h })
            return child
        end
        for index, color in ipairs(neon.glow) do
            local spread = (#neon.glow - index + 1) * 3
            registerHudFrame(place("Border", -spread, -spread, width + spread * 2, total + spread * 2), color.A)
                :SetBrushColor(color)
        end
        registerHudFrame(place("Border", 0, 0, width, total), 1):SetBrushColor(neon.line)
        place("Border", 2, 2, width - 4, total - 4):SetBrushColor(neon.panel)
        local image = place("Image", 6, 6, width - 12, height - 8)
        setImageTarget(image, target)
        registerHudFrame(place("Border", 6, height, width - 12, 1), neon.glow[3].A):SetBrushColor(neon.glow[3])
        local rec = place("Border", 14, 14, 9, 9)
        rec:SetBrushColor(neon.rec)
        local recLabel = place("TextBlock", 28, 9, 60, 20)
        ui.StyleText(recLabel, 12, neon.rec)
        ui.SetLabelText(recLabel, "REC")
        local label = place("TextBlock", 10, height + 4, width - 20, 24)
        ui.StyleText(label, 14, neon.text)
        ui.SetLabelText(label, caption:upper())
        -- Rode rand en naam voor als er een animatronic in beeld is; standaard verborgen.
        local alert = { strips = {} }
        for _, edge in ipairs({ { 0, 0, width, 7 }, { 0, total - 7, width, 7 }, { 0, 0, 7, total }, { width - 7, 0, 7, total } }) do
            local strip = place("Border", edge[1], edge[2], edge[3], edge[4])
            strip:SetBrushColor(neon.rec)
            strip:SetVisibility(1)
            alert.strips[#alert.strips + 1] = strip
        end
        alert.label = place("TextBlock", width - 236, 9, 226, 20)
        ui.StyleText(alert.label, 12, neon.rec)
        alert.label:SetJustification(2)
        alert.label:SetVisibility(1)
        widget:SetVisibility(3)
        widget:AddToViewport(zOrder)
        return { slot = frameSlot, frame = frame, image = image, rec = { rec, recLabel }, alert = alert }
    end)
    if not ok then
        if valid(widget) then pcall(function() widget:RemoveFromParent() end) end
        error(result, 0)
    end
    return widget, result.slot, result.image, result.rec, result.alert, result.frame
end

local hudWidth, hudHeight = 384, 216

local hudSlots = 6

-- Grootte van een HUD-camera zonder animatronic in beeld (0,5-1); met animatronic: 1.
local function hudIdleScale()
    return math.max(50, math.min(100, tonumber(menu.Get("hudCameras", "size")) or 70)) / 100
end

-- Plek 1-3: rechtsboven van boven naar beneden. Plek 4-6: linksonder van onder naar boven.
-- De vensters staan gestapeld op hun kleine formaat; groeit er een, dan groeit hij vanuit
-- zijn hoek aan de schermrand (rechtsboven of linksonder) over de buren heen.
local function placeHudCamera(entry, pawn)
    local screenWidth, screenHeight = viewportSize(pawn)
    local total = hudHeight + 30
    local small = hudIdleScale()
    local step = total * small + 14
    local x, y, pivot
    if entry.position <= 3 then
        x = screenWidth - hudWidth - 20
        y = 35 + (entry.position - 1) * step
        pivot = { X = 1, Y = 0 }
    else
        x = 20
        y = screenHeight - 20 - (entry.position - 4) * step - total
        pivot = { X = 0, Y = 1 }
    end
    entry.slot:SetPosition({ X = x, Y = y })
    entry.placedScale = small
    if entry.frame then pcall(function() entry.frame:SetRenderTransformPivot(pivot) end) end
end

local function addHudCamera(choice, pawn)
    if not valid(choice.actor) or not sameWorld(choice.actor, pawn) then
        error(choice.label .. " is no longer loaded. Choose Refresh list.", 0)
    end
    if #cameraHud >= hudSlots then error(("The HUD holds at most %d cameras."):format(hudSlots), 0) end
    local positions = {}
    for _, entry in ipairs(cameraHud) do
        if entry.id == choice.value then error("This camera is already in the HUD.", 0) end
        positions[entry.position] = true
    end
    if cameraPreview and cameraPreview.id == choice.value then closeCameraFeed() end
    local captures = cameraCaptures(choice.actor)
    local target, material = createFeed(pawn, 512, 288)
    local position = 1
    while positions[position] do position = position + 1 end
    cameraSerial = cameraSerial + 1
    local widget, slot, image, rec, alert, frame = buildCameraWindow(pawn, "TrainerCameraHud_" .. cameraSerial, 85,
        hudWidth, hudHeight, choice.label, material or target)
    local entry = {
        id = choice.value, label = choice.label, widget = widget, slot = slot, camera = choice.actor, alert = alert,
        frame = frame,
        captures = captures, target = target, material = material, width = 512, height = 288, rec = rec,
        world = pawn:GetWorld():GetAddress(), position = position, image = image,
    }
    placeHudCamera(entry, pawn)
    cameraHud[#cameraHud + 1] = entry
end

-- Maakt de HUD gelijk aan de vinklijst: uitgevinkte camera's gaan eruit, aangevinkte erin.
syncHudCameras = function()
    local pawn = player()
    local wanted, order = {}, {}
    for id, value in pairs(hudPickCameras) do
        if menu.Get("hudCameras", id) == true then wanted[value] = true; order[#order + 1] = id end
    end
    table.sort(order, function(a, b) return tonumber(a:sub(4)) < tonumber(b:sub(4)) end)
    local removed, added, failed = 0, 0, {}
    for index = #cameraHud, 1, -1 do
        if not wanted[cameraHud[index].id] then closeHudCamera(index); removed = removed + 1 end
    end
    local present = {}
    for _, entry in ipairs(cameraHud) do present[entry.id] = true end
    for _, id in ipairs(order) do
        local value = hudPickCameras[id]
        local choice = cameraChoices[value]
        if not present[value] then
            local ok, reason = pcall(function()
                if not choice then error("This camera is no longer in the list.", 0) end
                addHudCamera(choice, pawn)
            end)
            if ok then added = added + 1
            else
                failed[#failed + 1] = (choice and choice.label or id) .. ": " .. tostring(reason)
                menu.Set("hudCameras", id, false)
            end
        end
    end
    local message = ("HUD updated: %d added, %d removed, %d shown."):format(added, removed, #cameraHud)
    if #failed > 0 then message = message .. " Failed: " .. table.concat(failed, "; ") end
    return message
end

-- Automatisch wisselen: elke 5 s de N dichtstbijzijnde camera's die de Fazwatch toont in de HUD.
-- Camera's die al in de HUD staan en nog in die selectie vallen, blijven op hun plek.
do
    local lastError

    local function update()
        if menu.Get("hudCameras", "auto") ~= true then return end
        local ok, pawn = pcall(player)
        if not ok then return end
        local wanted = math.max(1, math.min(hudSlots, tonumber(menu.Get("hudCameras", "autoCount")) or 4))
        local nearest, keep = {}, {}
        for _, entry in ipairs(cameraList(true)) do
            if #nearest >= wanted then break end
            if entry.fazwatch then
                nearest[#nearest + 1] = entry
                keep[entry.value] = true
            end
        end
        local changed = false
        for index = #cameraHud, 1, -1 do
            if not keep[cameraHud[index].id] then closeHudCamera(index); changed = true end
        end
        local present = {}
        for _, entry in ipairs(cameraHud) do present[entry.id] = true end
        for _, choice in ipairs(nearest) do
            if not present[choice.value] then
                local added, reason = pcall(addHudCamera, choice, pawn)
                if added then
                    changed = true
                    if hudPickIds[choice.value] then menu.Set("hudCameras", hudPickIds[choice.value], true) end
                elseif tostring(reason) ~= lastError then
                    lastError = tostring(reason)
                    print("[FnafSBTrainer] Auto HUD: " .. choice.label .. ": " .. lastError .. "\n")
                end
            end
        end
        if changed then
            local names = {}
            for _, entry in ipairs(cameraHud) do names[#names + 1] = entry.label end
            report("Auto HUD: " .. (#names > 0 and table.concat(names, ", ") or "no cameras nearby"))
        end
    end

    local function tick()
        local ok, reason = pcall(update)
        if not ok and tostring(reason) ~= lastError then
            lastError = tostring(reason)
            print("[FnafSBTrainer] Auto HUD: " .. lastError .. "\n")
        end
    end
    _G.FnafSBTrainerAutoHudTick = tick
    LoopInGameThreadWithDelay(5000, tick)
end

local function showCameraFeed()
    local choice, pawn = selectedCamera("securityCameras", "camera")
    local captures = cameraCaptures(choice.actor)
    local target, material = createFeed(pawn, 1024, 576)
    closeCameraFeed()
    cameraSerial = cameraSerial + 1
    local widget, slot, image, rec, alert = buildCameraWindow(pawn, "TrainerCameraFeed_" .. cameraSerial, 90,
        640, 360, choice.label .. "  (F7 to close)", material or target)
    slot:SetPosition({ X = 35, Y = 80 })
    cameraPreview = {
        id = choice.value, label = choice.label, widget = widget, slot = slot, camera = choice.actor, alert = alert,
        captures = captures, target = target, material = material, width = 1024, height = 576, rec = rec,
        world = pawn:GetWorld():GetAddress(), image = image,
    }
    return "Camera feed: " .. choice.label .. " (F7 to close)."
end

-- Geeft de reden terug waarom een feed niet meer bruikbaar is, of nil als alles klopt.
local function feedProblem(entry, world)
    if world ~= entry.world then return "different world" end
    if not valid(entry.camera) then return "camera no longer loaded" end
    if not valid(entry.target) then return "image buffer released" end
    return nil
end

local recBlink = 0

-- Laat het REC-lampje knipperen: ~0,9 s aan, ~0,3 s gedimd (lus draait elke 300 ms).
local function blinkRec(entry)
    if not entry or not entry.rec then return end
    local opacity = recBlink % 4 == 3 and 0.15 or 1
    for _, part in ipairs(entry.rec) do
        if valid(part) then pcall(function() part:SetRenderOpacity(opacity) end) end
    end
end

local function updateCameraFeed()
    if not cameraPreview and #cameraHud == 0 then return end
    local ok, pawn = pcall(player)
    if not ok then
        return
    end
    recBlink = recBlink + 1
    blinkRec(cameraPreview)
    for _, entry in ipairs(cameraHud) do blinkRec(entry) end
    local world = pawn:GetWorld():GetAddress()
    local problem = cameraPreview and feedProblem(cameraPreview, world)
    if problem then
        closeCameraFeed()
        report("Camera feed closed: " .. problem .. ".")
    end
    for index = #cameraHud, 1, -1 do
        local entry = cameraHud[index]
        problem = feedProblem(entry, world)
        if problem then
            closeHudCamera(index)
            report(entry.label .. " removed from the HUD: " .. problem .. ".")
        else
            pcall(placeHudCamera, entry, pawn)
        end
    end
end

_G.FnafSBTrainerCameraTick = updateCameraFeed
LoopInGameThreadWithDelay(300, updateCameraFeed)

do
    local finalColorLdr = 2 -- ESceneCaptureSource.SCS_FinalColorLDR: RGB met dekkende alpha

    -- Leest na een paar frames één pixel uit de buffer, zodat het log laat zien of er beeld is.
    local function logPixel(entry)
        local ok, color = pcall(function()
            return rendering():ReadRenderTargetPixel(entry.camera, entry.target,
                math.floor(entry.width / 2), math.floor(entry.height / 2))
        end)
        local text = ok and color and ("R=%s G=%s B=%s A=%s"):format(
            tostring(color.R), tostring(color.G), tostring(color.B), tostring(color.A)) or tostring(color)
        print("[FnafSBTrainer] Camera capture " .. entry.label .. ": center pixel " .. text .. "\n")
    end

    -- De opname gebruikt het onderdeel van de game en schrijft tijdelijk naar de eigen buffer.
    -- Met het Fazwatch-materiaal blijft de HDR-bron van de game gelijk, net als in de Fazwatch;
    -- anders wordt tijdelijk FinalColorLDR gebruikt. Daarna gaan de instellingen direct terug.
    local function capture(entry)
        if not valid(entry.camera) or not valid(entry.target) then return end
        styleFeedMaterial(entry)
        local captured = 0
        for _, component in ipairs(entry.captures or {}) do
            if valid(component) then
                local previousTarget, previousSource = component.TextureTarget, component.CaptureSource
                if not entry.loggedSource then
                    entry.loggedSource = true
                    print(("[FnafSBTrainer] Camera capture %s: original source %s, %s\n")
                        :format(entry.label, tostring(previousSource),
                            valid(entry.material) and "Fazwatch material (HDR)" or "LDR fallback"))
                end
                component.TextureTarget = entry.target
                if not valid(entry.material) then component.CaptureSource = finalColorLdr end
                -- Sommige camera's hebben eigen post-processing of een lens/schermpje met scanlines
                -- voor de opname: post-processing telt even niet mee en de camera neemt zijn eigen
                -- onderdelen niet op.
                entry.hidOwn = entry.hidOwn or {}
                if not entry.hidOwn[component:GetAddress()] then
                    entry.hidOwn[component:GetAddress()] = true
                    local hid, reason = pcall(function() component:HideActorComponents(component:GetOwner(), false) end)
                    print(("[FnafSBTrainer] Camera capture %s: hide own parts %s%s"):format(entry.label,
                        hid and "ok" or "failed: ", hid and "" or tostring(reason)) .. string.char(10))
                end
                local previousWeight
                do
                    pcall(function()
                        previousWeight = component.PostProcessBlendWeight
                        if not entry.loggedBlend then
                            entry.loggedBlend = true
                            local blendables = -1
                            pcall(function() blendables = component.PostProcessSettings.WeightedBlendables.Array:GetArrayNum() end)
                            print(("[FnafSBTrainer] Camera capture %s: post-process weight %s, %s blendable(s)\n")
                                :format(entry.label, tostring(previousWeight), tostring(blendables)))
                        end
                        component.PostProcessBlendWeight = 0
                    end)
                end
                local ok, reason = pcall(function() component:CaptureScene() end)
                if type(previousWeight) == "number" then component.PostProcessBlendWeight = previousWeight end
                if valid(previousTarget) then component.TextureTarget = previousTarget end
                component.CaptureSource = previousSource
                if not ok then error(reason, 0) end
                captured = captured + 1
            end
        end
        if captured == 0 then error("no valid capture component", 0) end
        entry.frames = (entry.frames or 0) + 1
        if entry.frames == 5 then logPixel(entry) end
    end

    local function safeCapture(entry)
        local ok, reason = pcall(capture, entry)
        if not ok and entry.lastError ~= tostring(reason) then
            entry.lastError = tostring(reason)
            print("[FnafSBTrainer] Camera capture failed: " .. entry.lastError .. "\n")
        end
    end

    -- De lus draait ~30 keer per seconde en legt per tick hooguit één camera vast, zodat opnames
    -- nooit samen in één frame vallen (dat gaf haperingen). Eerlijke beurtrol: de camera die het
    -- langst niet is vastgelegd gaat voor, mits zijn fps dat toelaat. Een nieuwe camera (nog nooit
    -- vastgelegd) is dus meteen aan de beurt; vragen ze samen meer dan 30 per seconde, dan
    -- krijgt elke camera evenveel.
    local loopRate, tickCount = 30, 0
    local function tick()
        if not gameReady() then return end -- geen opnames tijdens het laden
        tickCount = tickCount + 1
        local fps = math.max(1, math.min(loopRate, tonumber(menu.Get("cameraLook", "fps")) or 10))
        local interval = loopRate / fps
        local entries = {}
        if cameraPreview then entries[1] = cameraPreview end
        for _, entry in ipairs(cameraHud) do entries[#entries + 1] = entry end
        local chosen, chosenAt
        for _, entry in ipairs(entries) do
            local last = entry.lastTick or -math.huge
            if tickCount - last >= interval and (not chosen or last < chosenAt) then chosen, chosenAt = entry, last end
        end
        if chosen then
            chosen.lastTick = tickCount
            safeCapture(chosen)
        end
    end

    _G.FnafSBTrainerCameraCaptureTick = tick
    LoopInGameThreadWithDelay(math.floor(1000 / loopRate), tick)
end

if Key.F7 then
    RegisterKeyBind(Key.F7, function()
        ExecuteInGameThread(function()
            if cameraPreview then run("Close camera feed", closeCameraFeed) end
        end)
    end)
end

if Key.F8 then
    RegisterKeyBind(Key.F8, function()
        ExecuteInGameThread(function()
            run("Refill selected equipment", refillSelectedEquipment)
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
        error("No suitable loaded floor found at this destination.", 0)
    end
    return hit.ImpactPoint
end

local function teleportActor(actor, floor, yaw)
    local height = actor.CapsuleComponent:GetScaledCapsuleHalfHeight()
    local point = { X = floor.X, Y = floor.Y, Z = floor.Z + height + 5 }
    if not actor:K2_TeleportTo(point, { Pitch = 0, Yaw = yaw, Roll = 0 }) then
        error("The character does not fit here.", 0)
    end
end

register("cameraLook", "Image settings", "Cameras", {
    row(number("brightness", "Brightness (0-10, 4 = Fazwatch)", 4, 0, 10),
        number("fps", "Frames per second per camera (1-30)", 10, 1, 30)),
})

-- Lege vinklijst op de juiste plek in het menu; refreshCameras vult hem met camera's.
refreshHudPicker({})

register("landmarks", "Camera destinations", "World", {
    { type = "dropdown", id = "place", label = "Destinations (type to filter)", searchable = true,
        options = noCameras, default = "", maxVisible = 8 },
    button("teleport", "Go to destination", function()
        local choice, pawn = selectedCamera("landmarks", "place")
        local camera = choice.actor
        teleportActor(pawn, floorPoint(pawn, camera:K2_GetActorLocation(), 1600),
            camera:K2_GetActorRotation().Yaw)
        return "Destination: " .. choice.label
    end),
})

local clock = function() return subsystem("GameClockSystem") end
register("time", "Time and game speed", "World", {
    systemToggle("time", "freeze", "Freeze game clock", clock,
        "IsClockRunning", "SetClockRunning", false),
    -- De wereld als doel: tijdsdilatatie is per wereld, niet per personage. Met de speler als
    -- doel zette de controle elke seconde de oude waarde terug na in of uit Freddy stappen.
    toggle("time", "slow", "Slow motion", function() return player():GetWorld() end,
        function(world) return ue.GetGameplayStatics():GetGlobalTimeDilation(world) end,
        function(world, value) ue.GetGameplayStatics():SetGlobalTimeDilation(world, value) end, 0.4),
    button("nextHour", "Start the next story hour", function() clock():StartNextHour() end),
})

register("freddy", "Controls and charging stations", "Freddy", {
    sprint("freddy", "sprintFreddy", "Faster Freddy sprint", 3,
        { RunSpeed = 1000, DefaultWalkSpeed = 700, MaxWalkSpeed = 700 }),
    systemToggle("freddy", "call", "Allow calling Freddy", worldState,
        "CanCallFreddy", "SetCanCallFreddy", true),
    systemToggle("freddy", "enter", "Allow entering and exiting Freddy", worldState,
        "CanEnterExitFreddy", "SetCanEnterExitFreddy", true),
    systemToggle("freddy", "stations", "Charging stations available", worldState,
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

register("freddyPower", "Battery", "Freddy", {
    row(
        button("chargeFreddy", "Charge Freddy", function() inventory():ResetFreddyPower() end),
        refill("freddyPower", "freddy", "Infinite Freddy power", function(inv)
            local maximum = inv:GetFreddyMaxPower()
            if maximum > 0 and inv.FreddyPowerLevel < maximum then inv:SetPowerLevel_Freddy(maximum) end
        end)
    ),
})

-- De Fazblaster van de speler. FindAllOf doorloopt alle objecten van de game; de oneindige
-- lading vraagt dit elke 150 ms op, dus de trainer onthoudt het wapen en zoekt hooguit eens
-- per seconde opnieuw zolang er geen is.
local blasterCache, blasterNextScan = nil, 0

local function ownedByPawn(gun, pawn)
    local pawnAddress = pawn:GetAddress()
    local parent, owner = gun:GetAttachParentActor(), gun:GetOwner()
    return (valid(parent) and parent:GetAddress() == pawnAddress)
        or (valid(owner) and owner:GetAddress() == pawnAddress)
end

local function findBlaster(pawn)
    if valid(blasterCache) and sameWorld(blasterCache, pawn) and ownedByPawn(blasterCache, pawn) then
        return blasterCache
    end
    blasterCache = nil
    local now = os.time()
    if now < blasterNextScan then return nil end
    blasterNextScan = now + 1
    for _, gun in ipairs(FindAllOf("EQ_LaserGun_C") or {}) do
        if sameWorld(gun, pawn) and ownedByPawn(gun, pawn) then
            blasterCache = gun
            return gun
        end
    end
end

-- Tijdelijke meting voor blaster-skins: welke meshonderdelen, materialen en materiaalparameters.
do
    local logged = false
    local function names(list, field)
        local out = {}
        pcall(function()
            list:ForEach(function(_, element)
                local entry = element:get()
                local ok, text = pcall(function()
                    local info = entry.ParameterInfo.Name:ToString()
                    local value = entry[field]
                    if type(value) ~= "number" then
                        value = ("%.2f,%.2f,%.2f,%.2f"):format(value.R, value.G, value.B, value.A)
                    end
                    return info .. "=" .. tostring(value)
                end)
                out[#out + 1] = ok and text or "?"
            end)
        end)
        return table.concat(out, " ")
    end
    LoopInGameThreadWithDelay(3000, function()
        if logged then return end
        pcall(function()
            local ok, pawn = pcall(player)
            if not ok then return end
            local gun = findBlaster(pawn)
            if not gun then return end
            logged = true
            local class = StaticFindObject("/Script/Engine.MeshComponent")
            local components = {}
            gun:K2_GetComponentsByClass(class):ForEach(function(_, element) components[#components + 1] = element:get() end)
            for _, component in ipairs(components) do
                local count = component:GetNumMaterials()
                print(("[FnafSBTrainer] Blaster mesh: %s (%d materials)\n"):format(component:GetFullName(), count))
                for slot = 0, count - 1 do
                    local material = component:GetMaterial(slot)
                    if valid(material) then
                        print(("[FnafSBTrainer] Blaster material %d: %s\n"):format(slot, material:GetFullName()))
                        pcall(function()
                            print(("[FnafSBTrainer]   scalars: %s\n"):format(names(material.ScalarParameterValues, "ParameterValue")))
                            print(("[FnafSBTrainer]   vectors: %s\n"):format(names(material.VectorParameterValues, "ParameterValue")))
                            local parent = material.Parent
                            if valid(parent) then print(("[FnafSBTrainer]   parent: %s\n"):format(parent:GetFullName())) end
                        end)
                    end
                end
            end
        end)
    end)
end

-- The Fazblaster the local player is holding or owns, or nil when none is equipped.
local function equippedBlaster(pawn)
    local gun = findBlaster(pawn)
    if not gun then return nil end
    local capacity = gun.TotalShots
    if type(gun.ShotsLeft) ~= "number" or type(capacity) ~= "number" or capacity < 1 then
        error("Fazblaster ammo is not available here.", 0)
    end
    return gun, capacity
end

refillBlaster = function(_, pawn)
    local gun, capacity = equippedBlaster(pawn)
    if not gun then return "Equip the Fazblaster to use infinite ammo." end
    if gun.ShotsLeft < capacity then gun.ShotsLeft = capacity end
    return "Infinite Fazblaster ammo active."
end

setBlasterShots = function()
    blasterNextScan = 0 -- een knop mag altijd direct zoeken
    local gun, capacity = equippedBlaster(player())
    if not gun then error("Equip the Fazblaster to set its ammo.", 0) end
    gun.ShotsLeft = math.min(math.max(0, menu.Get("equipment", "blasterShots")), capacity)
    return ("Fazblaster ammo set to %d/%d."):format(gun.ShotsLeft, capacity)
end

setFazcamFlashes = function()
    local inv = inventory()
    local wanted, maximum = menu.Get("equipment", "fazcamFlashes"), inv:GetMaxFlashes()
    if type(inv.NumAvailableFlash) ~= "number" or type(maximum) ~= "number" or maximum < 1 then
        error("FazCam flashes are not available here.", 0)
    end
    inv.NumAvailableFlash = math.min(math.max(0, wanted), maximum)
    return ("FazCam flashes set to %d/%d."):format(inv.NumAvailableFlash, maximum)
end

register("refill", "Auto refill", "Equipment", {
    flag("refill", "watch", "Infinite Fazwatch power", inventory, "bUnlimitedFazwatchPower"),
    refill("refill", "blaster", "Infinite Fazblaster ammo", refillBlaster),
    refill("refill", "light", "Refill flashlight", function(inv) inv:ResetFlashlightPower() end),
    refill("refill", "flash", "Refill flashes", function(inv)
        if inv.NumAvailableFlash < inv:GetMaxFlashes() then inv:ResetFlashes() end
    end),
})

local function refillTick()
    if not next(refills) then return end
    local ok, pawn = pcall(player)
    for id, entry in pairs(refills) do
        if ok then
            entry.world = pawn:GetWorld():GetAddress()
            local filled, message = pcall(function() entry.apply(inventory(), pawn) end)
            if not filled and message ~= entry.lastError then
                entry.lastError = message
                report(message)
            elseif filled then
                entry.lastError = nil
            end
        end
    end
end
_G.FnafSBTrainerRefillTick = refillTick
LoopInGameThreadWithDelay(150, refillTick)

local function ai()
    return subsystem("AIManagementSystem", true)
end

register("ai", "Animatronic control", "AI", {
    systemToggle("ai", "spawn", "Block new AI spawns", ai,
        "IsSpawningEnabled", "SetSpawningEnabled", false),
    systemToggle("ai", "worldSpawn", "Block world spawns", ai,
        "IsWorldSpawnEnabled", "SetWorldSpawnEnabled", false),
    systemToggle("ai", "teleport", "Block AI teleports", ai,
        "IsAITeleportEnabled", "SetAITeleportEnabled", false),
    row(
        button("pause", "Pause AI", function() ai():PauseManager() end),
        button("start", "Start AI", function() ai():StartManager() end)
    ),
    button("vannyMeter", "Read Vanny meter", function()
        return ("Vanny meter: %.3f"):format(ai():GetCurrentVannyMeterPercentage())
    end),
})

local aiNames = {
    [0] = "Chica", [1] = "Roxy", [2] = "Monty", [3] = "Vanessa", [4] = "DJ Music Man",
    [5] = "Endo", [6] = "Map Bot", [7] = "Freddy", [8] = "Little Music Man",
    [9] = "Vanny STAFF Bots", [10] = "M.X.E.S.", [11] = "Sun / Moon", [12] = "Mask Bot",
    [13] = "Headless Freddy", [14] = "Mimic",
}

-- Sun/Moon heeft wel een AI-besturing, maar de AI-manager kent hem geen type toe (de doelmarkering
-- vond hem wel, kompas en afstands-HUD niet). Zonder type: herkennen op klassenaam.
-- Let op: het spel geeft Sunman_C type 2 (= Monty). De klassenaam gaat daarom altijd voor.
local scriptedKinds = { { "moon", 11 }, { "sun", 11 }, { "attendant", 11 }, { "daycare", 11 }, { "freddy_c", 7 } }
local namedAIPawns = {} -- type -> laatst op naam herkende pawn (voor de afstands-HUD)
local function kindFromName(actor)
    local ok, className = pcall(function() return actor:GetClass():GetFName():ToString():lower() end)
    if not ok then return nil end
    for _, rule in ipairs(scriptedKinds) do
        if className:find(rule[1], 1, true) then return rule[2] end
    end
end
-- logged: al gelogde klassen; wrecked: opgeblazen robots (adres -> true), die tellen niet meer
-- mee voor kompas, HUD en markeringen.
local pawnSeen = { logged = {}, wrecked = {} }
local function eachLoadedAI(pawn, visit)
    local aiController = StaticFindObject("/Script/AIModule.AIController")
    for _, actor in ipairs(FindAllOf("Pawn") or {}) do
        if valid(actor) and actor:GetAddress() ~= pawn:GetAddress() and sameWorld(actor, pawn) then
            local managed, kind = pcall(function() return actor:GetManagedAIType() end)
            if not managed or type(kind) ~= "number" or aiNames[kind] == nil then kind = nil end
            local controller = actor.Controller
            local isAI = kind ~= nil or (valid(controller) and valid(aiController) and controller:IsA(aiController))
            local className = actor:GetClass():GetFName():ToString()
            local named = kindFromName(actor)
            if named then
                kind = named
                namedAIPawns[kind] = actor
            end
            local key = className .. "#" .. tostring(kind or "-")
            if (isAI or kind ~= nil) and not pawnSeen.logged[key] then
                pawnSeen.logged[key] = true
                print(("[FnafSBTrainer] AI pawn class: %s, type %s"):format(className, tostring(kind or "none"))
                    .. string.char(10))
            end
            if (isAI or kind ~= nil) and not pawnSeen.wrecked[actor:GetAddress()] then visit(actor, kind) end
        end
    end
end

local function freezeAnimatronic(id, character, index)
    return toggle("animatronics", id, "Freeze " .. character, function()
        return requireObject(ai():GetPawnForType(index), character .. " is not loaded yet.")
    end, function(actor) return actor.CustomTimeDilation end,
    function(actor, value) actor.CustomTimeDilation = value end, 0.001)
end

register("animatronics", "Freeze animatronics", "AI", {
    freezeAnimatronic("chica", "Chica", 0),
    freezeAnimatronic("roxy", "Roxy", 1),
    freezeAnimatronic("monty", "Monty", 2),
})

local noAnimatronics = { { label = "Choose an animatronic", value = "" } }
local trackedAnimatronics = {}

-- Pixel-gezichtjes (7 x 7) voor de afstands-HUD en het kompas: { naam, AI-type, basiskleur, rijen }.
-- Letters: a = basiskleur, k = zwart, w = wit, g = groen, p = roze, o = oranje, r = rood, y = geel.
local animatronicFaces = {
    { "Freddy", 7, rgba(0.82,0.36,0.10,1), { "..kkk..", "a.kkk.a", "akkkkka", ".aaaaa.", ".awawa.", ".aakaa.", "..aaa.." } },
    { "Roxy", 1, rgba(0.58,0.48,0.72,1), { "a..g..a", "aa.g.aa", "aaaggaa", ".aaaaa.", "aawawaa", ".aakaa.", "..aaa.." } },
    { "Chica", 0, rgba(0.96,0.84,0.79,1), { "..app..", "...pa..", ".aaaaa.", "aaawawa", "aaaoooo", ".aaaoo.", "..aaa.." } },
    { "Monty", 2, rgba(0.27,0.72,0.18,1), { "..pp...", "..app..", ".aaaa..", "akkkkka", ".aaaaaa", "..awawa", "...aaa." } },
    { "Vanny", 3, rgba(0.94,0.92,0.95,1), { "a.....a", "a.....a", ".aaaaa.", "araaara", ".aaaaa.", ".aapaa.", "..aaa.." } },
    { "Moon", 11, rgba(0.16,0.18,0.48,1), { "y.y.y.y", ".aaaaa.", "aaaaaaa", "awaaawa", "aaaaaaa", ".akkka.", "..aaa.." } },
    { "DJ", 4, rgba(0.42,0.18,0.58,1), { ".ggggg.", "aaaaaaa", "awwawwa", "aaaaaaa", "akkkkka", "akwkwka", ".aaaaa." } },
    { "Mimic", 14, rgba(0.55,0.55,0.58,1), { "..aaa..", ".aaaaa.", "araaara", ".aaaaa.", ".kakak.", "..aaa..", ".a...a." } },
}
local faceColors = { k = rgba(.04,.03,.06,1), w = rgba(1,1,1,1), g = rgba(.38,.96,.08,1),
    p = rgba(.94,.13,.35,1), o = rgba(1,.48,.03,1), r = rgba(1,.10,.12,1), y = rgba(1,.86,.15,1) }
local faceByKind = {}
for _, face in ipairs(animatronicFaces) do faceByKind[face[2]] = face end

-- Tekent een gezichtje in een canvas: opeenvolgende pixels van dezelfde kleur worden één vlak.
local function drawFace(canvas, prefix, face, left, top, pixel)
    local ui = package.loaded["ModMenu.core.umg"]
    local count = 0
    for y, rowPixels in ipairs(face[4]) do
        local x = 1
        while x <= #rowPixels do
            local symbol = rowPixels:sub(x, x)
            local last = x
            while rowPixels:sub(last + 1, last + 1) == symbol do last = last + 1 end
            if symbol ~= "." then
                count = count + 1
                local block = ui.Construct("/Script/UMG.Border", canvas, prefix .. "_Px" .. count)
                canvas:AddChildToCanvas(block):SetOffsets({ Left = left + (x - 1) * pixel, Top = top + (y - 1) * pixel,
                    Right = (last - x + 1) * pixel, Bottom = pixel })
                block:SetBrushColor(faceColors[symbol] or face[3])
            end
            x = last + 1
        end
    end
end

do
    local faces = animatronicFaces
    local colors = faceColors
    local ui = package.loaded["ModMenu.core.umg"]
    local enabled, hud, serial = false, nil, 0

    local function clear()
        if hud and valid(hud.widget) then hud.widget:RemoveFromParent() end
        hud = nil
    end

    local function build(world)
        serial = serial + 1
        local prefix = "FnafDistance_" .. serial
        local widget = ui.Construct("/Script/UMG.UserWidget", world, prefix)
        local tree = ui.Construct("/Script/UMG.WidgetTree", widget, prefix .. "_Tree")
        widget.WidgetTree = tree
        local canvas = ui.Construct("/Script/UMG.CanvasPanel", tree, prefix .. "_Canvas")
        tree.RootWidget = canvas
        -- Rechtsonder, boven het batterijblok (280 breed): twee rijen van vier gezichtjes.
        local bar = ui.Construct("/Script/UMG.CanvasPanel", canvas, prefix .. "_Bar")
        local barSlot = canvas:AddChildToCanvas(bar)
        barSlot:SetAnchors({ Minimum = { X = 1, Y = 1 }, Maximum = { X = 1, Y = 1 } })
        barSlot:SetAlignment({ X = 1, Y = 1 })
        barSlot:SetSize({ X = 4 * 70, Y = 2 * 81 })
        barSlot:SetPosition({ X = -20, Y = -162 })
        canvas = bar
        local count, labels = 0, {}
        local function place(kind, x, y, width, height)
            count = count + 1
            local child = ui.Construct("/Script/UMG." .. kind, canvas, prefix .. "_" .. count)
            canvas:AddChildToCanvas(child):SetOffsets({ Left=x-14, Top=y-14, Right=width, Bottom=height })
            return child
        end
        -- Zelfde stijl als het batterijblok: rode neonrand met donker vlak.
        place("Border", 16, 16, 4 * 70 - 4, 2 * 81 - 4):SetBrushColor(rgba(0, 0, 0, .5))
        _G.FnafSBTrainerHudOutline(place, 14, 14, 4 * 70, 2 * 81, rgba(1, .10, .16, .9))
        -- Elk gezicht staat in een eigen vlak, zodat een animatronic die niet geladen is gedimd kan worden.
        local columns = {}
        for i, face in ipairs(faces) do
            local column = place("CanvasPanel", 14 + ((i-1) % 4) * 70, 14 + math.floor((i-1) / 4) * 81, 70, 81)
            columns[i] = column
            drawFace(column, prefix .. "_Face" .. i, face, 21, 6, 4)
            for line, caption in ipairs({ face[1], "—" }) do
                count = count + 1
                local label = ui.Construct("/Script/UMG.TextBlock", column, prefix .. "_" .. count)
                column:AddChildToCanvas(label):SetOffsets({ Left=0, Top=35+(line-1)*20, Right=70, Bottom=24 })
                ui.StyleText(label, 13, colors.w)
                label:SetJustification(1)
                ui.SetLabelText(label, caption)
                if line == 2 then labels[i] = label end
            end
        end
        widget:SetVisibility(3)
        widget:AddToViewport(85); registerHudRoot(widget)
        hud = { widget=widget, world=world:GetAddress(), labels=labels, columns=columns, dim={} }
    end

    local function update()
        if not enabled then return end
        local ready, pawn = pcall(player)
        if not ready or not gameReady() then clear(); return end
        local world = pawn:GetWorld()
        if not valid(world) then clear(); return end
        if not hud or hud.world ~= world:GetAddress() or not valid(hud.widget) then
            clear()
            build(world)
        end
        local found, manager = pcall(ai)
        for i, face in ipairs(faces) do
            local actor = found and manager:GetPawnForType(face[2]) or nil
            -- De manager kan een ander figuur onder dit type hebben (Sun staat als Monty geregistreerd).
            if valid(actor) then
                local named = kindFromName(actor)
                if named and named ~= face[2] then actor = nil end
            end
            if not valid(actor) and valid(namedAIPawns[face[2]]) then actor = namedAIPawns[face[2]] end
            local value = "—"
            local loaded = sameWorld(actor, pawn)
            if loaded then
                value = ("%.0f m"):format(pawn:GetDistanceTo(actor)/100)
            end
            ui.SetLabelText(hud.labels[i], value)
            if hud.dim[i] ~= loaded then
                hud.dim[i] = loaded
                hud.columns[i]:SetRenderOpacity(loaded and 1 or .35)
            end
        end
    end
    local function tick()
        local ok, reason = pcall(update)
        if not ok then
            enabled = false
            clear()
            menu.Set("distanceHud", "show", false)
            report("Distance HUD: " .. tostring(reason))
        end
    end
    local function setDistanceHud(show)
        enabled = show
        if enabled then tick() else clear() end
    end
    _G.FnafSBTrainerRestoreDistanceHud = setDistanceHud
    register("distanceHud", "Distance HUD", "AI", {
        { type="checkbox", id="show", label="Show distance HUD", default=false,
            onChange=setDistanceHud },
    })
    _G.FnafSBTrainerDistanceTick = tick
    LoopInGameThreadWithDelay(500, tick)
end

do
    local enabled, overlay, serial = false, nil, 0
    local ui = package.loaded["ModMenu.core.umg"]
    local palette = {
        amber = rgba(1,.65,.06,1), red = rgba(1,.12,.10,1), cyan = rgba(.05,.95,1,1),
    }

    local function clear()
        if overlay and valid(overlay.root) then overlay.root:RemoveFromParent() end
        overlay = nil
    end

    local function build(world)
        serial = serial + 1
        local name = "TrainerLock_" .. serial
        local root = ui.Construct("/Script/UMG.UserWidget", world, name)
        local tree = ui.Construct("/Script/UMG.WidgetTree", root, name .. "_Tree")
        root.WidgetTree = tree
        local canvas = ui.Construct("/Script/UMG.CanvasPanel", tree, name .. "_Canvas")
        tree.RootWidget = canvas
        root:SetVisibility(3)
        root:AddToViewport(84)
        overlay = { root=root, canvas=canvas, world=world:GetAddress(), markers={}, actors={}, names={},
            scan=0, count=0, layout=StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary") }
    end

    local function acquireActors(pawn)
        local actors = {}
        eachLoadedAI(pawn, function(actor, kind)
            local className = actor:GetClass():GetFName():ToString():lower()
            if kind == 7 or kind == 13 or className:find("freddy",1,true)
                or className:find("gregory",1,true) then return end
            -- Opgeblazen robots staan nog in de wereld, maar zijn geen doel meer.
            if pawnSeen.wrecked[actor:GetAddress()] then return end
            -- Zonder bekend type alleen de beveiligingsbots (die slaan alarm). Schoonmaak-, Caution-,
            -- Clap- en showbots zijn geen gevaar en blijven anders als label in beeld hangen.
            local label = className:find("sun",1,true) and "SUN" or className:find("moon",1,true) and "MOON"
                or (faceByKind[kind] and faceByKind[kind][1]:upper())
                or (className:find("security",1,true) and "SECURITY BOT")
            if not label then return end
            actors[actor:GetAddress()] = actor
            overlay.names[actor:GetAddress()] = label
        end)
        local count = 0
        for _ in pairs(actors) do count = count + 1 end
        if count ~= overlay.found then
            overlay.found = count
            print("[FnafSBTrainer] Target marker is tracking " .. count .. " animatronic(s).\n")
        end
        overlay.actors = actors
    end

    -- Holle driehoek met de punt naar boven, opgebouwd uit drie losse lijnen die elkaar bij de
    -- hoeken niet raken. Het vak is s x s pixels; het midden van het vak staat op het doel.
    local lockScale, forgetAfter, blinkStep = 1.7, 5, 0.12

    local function buildMarker()
        overlay.count = overlay.count + 1
        local name = "TrainerTarget_" .. overlay.count
        local box = ui.Construct("/Script/UMG.CanvasPanel", overlay.canvas, name)
        local slot = overlay.canvas:AddChildToCanvas(box)
        slot:SetAlignment({ X = .5, Y = .5 })
        local sides = {}
        for index = 1, 3 do
            local line = ui.Construct("/Script/UMG.Border", box, name .. "_Side" .. index)
            sides[index] = { widget = line, slot = box:AddChildToCanvas(line) }
        end
        box:SetVisibility(3)
        -- Naam en afstand onder de driehoek.
        local label = ui.Construct("/Script/UMG.TextBlock", overlay.canvas, name .. "_Label")
        local labelSlot = overlay.canvas:AddChildToCanvas(label)
        labelSlot:SetAlignment({ X = .5, Y = 0 })
        labelSlot:SetSize({ X = 200, Y = 22 })
        ui.StyleText(label, 13, palette.red)
        pcall(function() label:SetJustification(1) end)
        label:SetVisibility(3)
        return { box = box, slot = slot, sides = sides, shown = true, label = label, labelSlot = labelSlot }
    end

    local function shapeMarker(mark, size)
        if mark.size == size then return end
        mark.size = size
        local s = size * 2
        local h = s * math.sqrt(3) / 2
        local thickness = math.max(2, s / 14)
        local length = s * 0.62 -- korter dan de zijde: zo blijven de hoeken open
        mark.slot:SetSize({ X = s, Y = s })
        local geometry = {
            { s / 4, s / 2, -60 },          -- linkerzijde: van linksonder naar de punt
            { s * 3 / 4, s / 2, 60 },       -- rechterzijde: van de punt naar rechtsonder
            { s / 2, (s + h) / 2, 0 },      -- onderkant
        }
        for index, side in ipairs(mark.sides) do
            local x, y, angle = geometry[index][1], geometry[index][2], geometry[index][3]
            side.slot:SetOffsets({ Left = x - length / 2, Top = y - thickness / 2, Right = length, Bottom = thickness })
            side.widget:SetRenderTransformAngle(angle)
        end
    end

    local function colorMarker(mark, color)
        if mark.color == color then return end
        mark.color = color
        for _, side in ipairs(mark.sides) do side.widget:SetBrushColor(color) end
        pcall(ui.StyleText, mark.label, 13, color)
    end

    local function setShown(mark, shown)
        if mark.shown == shown then return end
        mark.shown = shown
        mark.box:SetVisibility(shown and 3 or 1)
        mark.label:SetVisibility(shown and mark.labelOn and 3 or 1)
    end

    -- Eerst rood knipperend en groot (lock-on), dan krimpen, daarna klein in de gekozen kleur.
    local function animate(mark, now, duration, steadyColor)
        local elapsed = now - mark.start
        local scale, color, opacity = 1, steadyColor, 1
        if elapsed < duration then
            scale, color = lockScale, palette.red
            opacity = math.floor(elapsed / blinkStep) % 2 == 0 and 1 or 0.15
        elseif elapsed < duration * 1.3 then
            local t = (elapsed - duration) / (duration * 0.3)
            scale, color = lockScale + (1 - lockScale) * t, palette.red
        end
        colorMarker(mark, color)
        mark.box:SetRenderScale({ X = scale, Y = scale })
        mark.box:SetRenderOpacity(opacity)
    end

    local function update()
        local ready, pawn, controller = pcall(player)
        if not ready then clear(); return end
        local world = pawn:GetWorld()
        if not valid(world) then clear(); return end
        -- In Freddy neemt de scanner van de Freddy-HUD het over; anders staat elk doel er dubbel.
        if menu.Get("freddyHud", "show") ~= false and menu.Get("freddyHud", "scanner") ~= false then
            local known, kind = pcall(function() return pawn:GetPlayerPawnType() end)
            if known and kind == 3 then clear(); _G.FnafSBTrainerTargetInfo = nil; return end
        end
        if not overlay or overlay.world ~= world:GetAddress() or not valid(overlay.root) then
            clear()
            build(world)
        end
        if overlay.scan == 0 then acquireActors(pawn) end
        overlay.scan = (overlay.scan+1)%40 -- elke 2 s opnieuw zoeken (FindAllOf is duur)
        local view = overlay.layout:GetViewportSize(pawn)
        local dpi = overlay.layout:GetViewportScale(pawn)
        local now = ue.GetGameplayStatics():GetRealTimeSeconds(pawn)
        local duration = math.max(.1,(tonumber(menu.Get("targetHud","duration")) or 700)/1000)
        local size = tonumber(menu.Get("targetHud","size")) or 16
        local steadyColor = palette[menu.Get("targetHud","color")] or palette.red
        -- Kijkers en scope: thermisch ziet door muren (binnen het bereik); door de scope alleen
        -- wat binnen het ronde gat valt.
        local vision = _G.FnafSBTrainerVision and _G.FnafSBTrainerVision.get() or "off"
        local scoped = _G.FnafSBTrainerScopeActive == true
        local thermalRange = (tonumber(menu.Get("vision", "range")) or 30) * 100
        local showDistance = menu.Get("targetHud", "distance") ~= false
        local centerX, centerY = view.X / dpi / 2, view.Y / dpi / 2
        local scopeRadius = .47 * view.Y / dpi
        local count, nearest = 0, nil
        for id, actor in pairs(overlay.actors) do
          -- Per doel apart afgeschermd: een robot die net is opgeblazen of verdwenen mag de rest
          -- van de update niet afbreken (dan bleven labels op het scherm plakken).
          local fine = pcall(function()
            local point = {}
            local visible = valid(actor) and not pawnSeen.wrecked[id] and id ~= pawn:GetAddress()
                and sameWorld(actor, pawn) and not actor.bHidden
                and overlay.layout:ProjectWorldLocationToWidgetPosition(controller, actor:K2_GetActorLocation(), point, false)
                and point.X >= 0 and point.Y >= 0 and point.X*dpi < view.X and point.Y*dpi < view.Y
            local distance = visible and pawn:GetDistanceTo(actor) or 0
            if visible and not (vision == "thermal" and distance <= thermalRange) then
                visible = controller:LineOfSightTo(actor,{X=0,Y=0,Z=0},false)
            end
            if visible and scoped then
                local dx, dy = point.X - centerX, point.Y - centerY
                visible = dx * dx + dy * dy < scopeRadius * scopeRadius
            end
            local mark = overlay.markers[id]
            if visible then
                count = count + 1
                local meters = math.floor(distance / 100 + .5)
                if not nearest or meters < nearest then nearest = meters end
                if not mark then mark = buildMarker(); overlay.markers[id] = mark end
                -- Nieuwe lock-on alleen als het doel minstens 5 s uit beeld is geweest.
                if not mark.lastSeen or now - mark.lastSeen > forgetAfter then mark.start = now end
                mark.lastSeen = now
                shapeMarker(mark, size)
                mark.slot:SetPosition({ X = point.X, Y = point.Y })
                animate(mark, now, duration, steadyColor)
                mark.labelOn = showDistance
                if showDistance then
                    local text = ("%s  %d m"):format(overlay.names[id] or "TARGET", meters)
                    if mark.text ~= text then mark.text = text; ui.SetLabelText(mark.label, text) end
                    mark.labelSlot:SetPosition({ X = point.X, Y = point.Y + size * 1.1 + 4 })
                end
                if mark.shown then mark.label:SetVisibility(showDistance and 3 or 1) end
                setShown(mark, true)
            elseif mark then
                setShown(mark, false)
            end
          end)
          if not fine and overlay.markers[id] then pcall(setShown, overlay.markers[id], false) end
        end
        _G.FnafSBTrainerTargetInfo = { count = count, nearest = nearest }
        for id, mark in pairs(overlay.markers) do
            -- Vangnet: een label dat deze ronde niet is bijgewerkt, gaat direct uit beeld.
            if mark.shown and (not mark.lastSeen or now - mark.lastSeen > .3) then pcall(setShown, mark, false) end
            if not mark.shown and (not mark.lastSeen or now - mark.lastSeen > forgetAfter) then
                mark.box:RemoveFromParent()
                mark.label:RemoveFromParent()
                overlay.markers[id] = nil
            end
        end
    end

    local function setTargetHud(show)
        enabled = show
        if not show then clear() end
    end
    _G.FnafSBTrainerRestoreTargetHud = setTargetHud
    register("targetHud", "Target marker", "AI", {
        { type="checkbox", id="show", label="Show target marker", default=false,
            onChange=setTargetHud },
        number("size", "Triangle size", 16, 8, 40),
        number("duration", "Red blink duration (ms)", 700, 300, 2000),
        { type="dropdown", id="color", label="Color after lock-on", default="red", options={
            {label="Red", value="red"}, {label="Amber", value="amber"}, {label="Cyan", value="cyan"},
        } },
        { type="checkbox", id="distance", label="Show name and distance below the triangle", default=true,
            saveInProfile=true },
        { type="checkbox", id="withVision", label="Always show targets through the scope, night vision and thermal",
            default=true, saveInProfile=true },
    })
    local pausedUntil = nil
    local function tick()
        -- Ook zonder het vinkje: automatisch door de scope en de kijkers.
        local auto = menu.Get("targetHud", "withVision") ~= false and (_G.FnafSBTrainerScopeActive == true
            or (_G.FnafSBTrainerVision and _G.FnafSBTrainerVision.get() ~= "off"))
        if not enabled and not auto then
            if overlay then clear() end
            _G.FnafSBTrainerTargetInfo = nil
            return
        end
        if not gameReady() then clear(); return end
        if pausedUntil and os.clock() < pausedUntil then return end
        local ok, reason = pcall(update)
        if not ok then
            clear()
            if enabled then
                enabled = false
                menu.Set("targetHud","show",false)
                report("Target marker: " .. tostring(reason))
            else
                -- Automatisch (scope/kijker): niet uitzetten, wel even wachten en het loggen.
                pausedUntil = os.clock() + 5
                print("[FnafSBTrainer] Target marker (auto): " .. tostring(reason) .. string.char(10))
            end
        end
    end
    _G.FnafSBTrainerTargetTick = tick
    LoopInGameThreadWithDelay(50, tick)
end
-- Kompas bovenaan het scherm, zoals in GTA: een balk met windrichtingen die meedraait met de
-- kijkrichting, met stippen voor de animatronics. Rood en groter: de gevaarlijke animatronics
-- (met afstand eronder). Wit: overige robots. Amber: Freddy. De balk toont 180 graden; wie
-- daarbuiten is, staat gedimd tegen de rand. Een pijltje geeft aan of iemand boven (▲) of
-- onder (▼) je is. Noord is in deze game niet vastgelegd: N is de kijkrichting yaw 0.
do
    local enabled, hud, serial = false, nil, 0
    local ui = package.loaded["ModMenu.core.umg"]
    local danger = { [0] = true, [1] = true, [2] = true, [3] = true, [4] = true, [10] = true, [11] = true, [14] = true }
    local colors = {
        bar = rgba(.015, .005, .01, .72), edge = rgba(1, .10, .16, .9), tick = rgba(.86, .87, .92, .55),
        text = rgba(.90, .91, .95, 1), red = rgba(1, .12, .16, 1), white = rgba(.92, .93, .97, 1),
        amber = rgba(1, .65, .06, 1), center = rgba(1, .12, .16, 1),
    }
    local width, height, span = 640, 34, 180 -- span: graden over de hele balk
    local cardinals = { [0] = "N", [45] = "NE", [90] = "E", [135] = "SE", [180] = "S", [225] = "SW", [270] = "W", [315] = "NW" }

    local function clear()
        if hud and valid(hud.root) then hud.root:RemoveFromParent() end
        hud = nil
    end

    local function build(world)
        serial = serial + 1
        local name = "TrainerCompass_" .. serial
        local root = ui.Construct("/Script/UMG.UserWidget", world, name)
        local tree = ui.Construct("/Script/UMG.WidgetTree", root, name .. "_Tree")
        root.WidgetTree = tree
        local canvas = ui.Construct("/Script/UMG.CanvasPanel", tree, name .. "_Canvas")
        tree.RootWidget = canvas
        local frame = ui.Construct("/Script/UMG.CanvasPanel", canvas, name .. "_Frame")
        local frameSlot = canvas:AddChildToCanvas(frame)
        frameSlot:SetAnchors({ Minimum = { X = .5, Y = 0 }, Maximum = { X = .5, Y = 0 } })
        frameSlot:SetAlignment({ X = .5, Y = 0 })
        frameSlot:SetPosition({ X = 0, Y = 14 })
        frameSlot:SetSize({ X = width, Y = height + 60 })
        local count = 0
        local function place(kind, left, top, w, h)
            count = count + 1
            local child = ui.Construct("/Script/UMG." .. kind, frame, name .. "_" .. kind .. count)
            local slot = frame:AddChildToCanvas(child)
            slot:SetOffsets({ Left = left, Top = top, Right = w, Bottom = h })
            return child, slot
        end
        place("Border", 0, 0, width, height):SetBrushColor(colors.bar)
        registerHudFrame((place("Border", 0, height - 2, width, 2))):SetBrushColor(colors.edge)
        -- Streepjes elke 15 graden en labels voor de windrichtingen; ze schuiven bij elke update.
        local ticks, labels = {}, {}
        for index = 1, 13 do
            local tick, slot = place("Border", 0, height - 10, 2, 8)
            tick:SetBrushColor(colors.tick)
            ticks[index] = { widget = tick, slot = slot }
        end
        for index = 1, 5 do
            local label, slot = place("TextBlock", 0, 3, 40, 22)
            ui.StyleText(label, 14, colors.text)
            label:SetJustification(1)
            labels[index] = { widget = label, slot = slot }
        end
        local mark = place("Border", width / 2 - 1, 0, 2, height)
        mark:SetBrushColor(colors.center)
        root:SetVisibility(3)
        root:AddToViewport(84); registerHudRoot(root)
        hud = { root = root, frame = frame, place = place, ticks = ticks, labels = labels, dots = {},
            world = world:GetAddress(), actors = {}, scan = 0 }
    end

    local function normalize(angle)
        angle = angle % 360
        if angle > 180 then angle = angle - 360 end
        return angle
    end

    local function show(widget, visible)
        widget:SetVisibility(visible and 3 or 1)
    end

    local function acquire(pawn)
        local actors = {}
        eachLoadedAI(pawn, function(actor, kind)
            local className = actor:GetClass():GetFName():ToString():lower()
            if className:find("gregory", 1, true) then return end
            -- Alleen wat iets kan doen: animatronics (rood), Freddy (amber) en de S.T.A.F.F.-bots die
            -- je verraden (wit). Endo's en M.X.E.S. blijven ook (rood). Map Bot, Mask Bot, Little
            -- Music Man en onbekende robots komen niet op het kompas.
            local staff = kind == 9 or className:find("staff", 1, true) ~= nil
            local style = "white"
            if kind == 7 or className:find("freddy", 1, true) and kind ~= 13 then style = "amber"
            elseif kind ~= nil and (danger[kind] or kind == 5 or kind == 13) then style = "red"
            elseif not staff then return end
            actors[actor:GetAddress()] = { actor = actor, style = style, face = kind and faceByKind[kind] or nil }
        end)
        hud.actors = actors
    end

    local function removeDot(dot)
        for _, part in ipairs({ dot.widget, dot.label, dot.arrow, dot.icon }) do
            if part then part:RemoveFromParent() end
        end
    end

    local function dotFor(id, style, face)
        local dot = hud.dots[id]
        if dot and dot.style == style and dot.face == face then return dot end
        if dot then removeDot(dot) end
        -- Groot: animatronics met gezichtje. Klein: endo's, M.X.E.S. en S.T.A.F.F.-bots.
        local size = (style == "red" and face) and 12 or 8
        local widget, slot = hud.place("Border", 0, 0, size, size)
        widget:SetBrushColor(colors[style])
        local label, labelSlot = hud.place("TextBlock", 0, height + 2, 48, 18)
        ui.StyleText(label, 11, colors[style])
        label:SetJustification(1)
        local arrow, arrowSlot = hud.place("TextBlock", 0, 0, 16, 16)
        ui.StyleText(arrow, 10, colors[style])
        -- Bekende animatronics krijgen hun pixel-gezichtje onder de stip (7 x 3 = 21 px).
        local icon, iconSlot
        if face then
            serial = serial + 1
            icon, iconSlot = hud.place("CanvasPanel", 0, height + 3, 21, 21)
            drawFace(icon, "TrainerCompassFace_" .. serial, face, 0, 0, 3)
        end
        dot = { widget = widget, slot = slot, label = label, labelSlot = labelSlot, arrow = arrow,
            arrowSlot = arrowSlot, size = size, style = style, face = face, icon = icon, iconSlot = iconSlot }
        hud.dots[id] = dot
        return dot
    end

    local function update()
        local ready, pawn, controller = pcall(player)
        if not ready then clear(); return end
        local world = pawn:GetWorld()
        if not valid(world) then clear(); return end
        if not hud or hud.world ~= world:GetAddress() or not valid(hud.root) then
            clear()
            build(world)
        end
        if hud.scan == 0 then acquire(pawn) end
        hud.scan = (hud.scan + 1) % 40 -- elke 2 s opnieuw zoeken (FindAllOf is duur)
        local yaw = controller:GetControlRotation().Yaw
        local scale = width / span

        -- Windrichtingen: het eerste veelvoud van 15 links van de balk en verder naar rechts.
        local first = math.ceil((yaw - span / 2) / 15) * 15
        local labelIndex = 0
        for index, tick in ipairs(hud.ticks) do
            local angle = first + (index - 1) * 15
            local x = width / 2 + normalize(angle - yaw) * scale
            local visible = x >= 0 and x <= width
            show(tick.widget, visible)
            if visible then
                local major = angle % 45 == 0
                tick.slot:SetOffsets({ Left = x - 1, Top = major and height - 14 or height - 9,
                    Right = 2, Bottom = major and 12 or 7 })
                -- Noord = bovenkant van de Fazwatch-kaart (wereldrichting +Y, yaw 90; gemeten).
                local caption = cardinals[(angle - 90) % 360]
                if caption and labelIndex < #hud.labels then
                    labelIndex = labelIndex + 1
                    local label = hud.labels[labelIndex]
                    ui.SetLabelText(label.widget, caption)
                    label.slot:SetOffsets({ Left = x - 20, Top = 2, Right = 40, Bottom = 22 })
                    show(label.widget, true)
                end
            end
        end
        for index = labelIndex + 1, #hud.labels do show(hud.labels[index].widget, false) end

        local here = pawn:K2_GetActorLocation()
        local seen = {}
        for id, entry in pairs(hud.actors) do
            local actor = entry.actor
            if valid(actor) and sameWorld(actor, pawn) and not actor.bHidden then
                seen[id] = true
                local there = actor:K2_GetActorLocation()
                local bearing = math.deg(math.atan(there.Y - here.Y, there.X - here.X))
                local relative = normalize(bearing - yaw)
                local outside = math.abs(relative) > span / 2
                local clamped = math.max(-span / 2, math.min(span / 2, relative))
                local x = width / 2 + clamped * scale
                local dot = dotFor(id, entry.style, entry.face)
                dot.slot:SetOffsets({ Left = x - dot.size / 2, Top = height / 2 - dot.size / 2 - 3,
                    Right = dot.size, Bottom = dot.size })
                dot.widget:SetRenderOpacity(outside and .35 or 1)
                show(dot.widget, true)
                local distance = pawn:GetDistanceTo(actor) / 100
                if dot.icon then
                    dot.iconSlot:SetOffsets({ Left = x - 10.5, Top = height + 3, Right = 21, Bottom = 21 })
                    dot.icon:SetRenderOpacity(outside and .45 or 1)
                end
                -- Alleen animatronics met gezichtje krijgen een afstand; anders stapelen de teksten.
                local withDistance = dot.icon ~= nil
                show(dot.label, withDistance)
                if withDistance then
                    ui.SetLabelText(dot.label, ("%.0f m"):format(distance))
                    dot.labelSlot:SetOffsets({ Left = x - 24, Top = dot.icon and height + 26 or height + 2,
                        Right = 48, Bottom = 18 })
                    dot.label:SetRenderOpacity(outside and .45 or 1)
                end
                local rise = (there.Z - here.Z) / 100
                -- Hoogtepijl alleen bij animatronics met gezichtje (anders stapelen ze bij groepjes endo's).
                local arrow = dot.icon and (rise > 3 and "▲" or rise < -3 and "▼") or nil
                show(dot.arrow, arrow ~= nil)
                if arrow then
                    ui.SetLabelText(dot.arrow, arrow)
                    dot.arrowSlot:SetOffsets({ Left = x + dot.size / 2, Top = 0, Right = 16, Bottom = 16 })
                end
            end
        end
        for id, dot in pairs(hud.dots) do
            if not seen[id] then
                removeDot(dot)
                hud.dots[id] = nil
            end
        end
    end

    local function tick()
        if not enabled then return end
        if not gameReady() then clear(); return end
        local ok, reason = pcall(update)
        if not ok then
            enabled = false
            clear()
            menu.Set("compass", "show", false)
            report("Compass: " .. tostring(reason))
        end
    end

    local function setCompass(show)
        enabled = show
        if not show then clear() end
    end

    register("compass", "Compass", "AI", {
        { type = "checkbox", id = "show", label = "Show compass with animatronics at the top", default = false,
            saveInProfile = true, onChange = setCompass },
        { type = "label", id = "legend",
            label = "Red: dangerous animatronics (with distance). White: other robots. Amber: Freddy. ▲/▼: above or below you." },
    })
    _G.FnafSBTrainerCompassTick = tick
    LoopInGameThreadWithDelay(50, tick)
end

-- Schrijft eigenschappen van een object naar het log, langs de hele klasseketen tot UserWidget
-- of Object. Gebruikt om eenmalig uit te zoeken hoe de game iets bijhoudt.
local function describeValue(value)
    local kind = type(value)
    if kind == "number" or kind == "boolean" or kind == "string" then return tostring(value) end
    if kind ~= "userdata" and kind ~= "table" then return kind end
    local ok, text = pcall(function()
        if value.X ~= nil and value.Y ~= nil then
            return ("(%s, %s, %s)"):format(tostring(value.X), tostring(value.Y), tostring(value.Z))
        end
        return value:GetFullName()
    end)
    if ok and text then return text end
    local arrayOk, count = pcall(function() return value:GetArrayNum() end)
    if arrayOk and count then
        local items = {}
        pcall(function()
            value:ForEach(function(index, element)
                if index <= 12 then
                    local itemOk, item = pcall(function() return element:get() end)
                    local itemText = tostring(item)
                    pcall(function() itemText = item:ToString() end)
                    pcall(function() itemText = item:GetFullName() end)
                    items[#items + 1] = itemOk and itemText or "?"
                end
            end)
        end)
        return "array[" .. tostring(count) .. "] " .. table.concat(items, " | ")
    end
    return kind
end

local function dumpObject(label, object, filter)
    local class = object:GetClass()
    local lines = 0
    while valid(class) and lines < 400 do
        local className = class:GetFName():ToString()
        if className == "UserWidget" or className == "Object" or className == "Actor" then break end
        pcall(function()
            class:ForEachProperty(function(property)
                local name = property:GetFName():ToString()
                if not filter or name:lower():find(filter, 1, true) then
                    local ok, value = pcall(function() return object[name] end)
                    lines = lines + 1
                    local text = ok and describeValue(value) or "?"
                    -- Structs veld voor veld uitschrijven (zoals de hoeken van de kaart).
                    local structOk, isStruct = pcall(function() return property:IsA(PropertyTypes.StructProperty) end)
                    if ok and structOk and isStruct then
                        local parts = {}
                        pcall(function()
                            property:GetStruct():ForEachProperty(function(field)
                                local fieldName = field:GetFName():ToString()
                                local fieldOk, fieldValue = pcall(function() return value[fieldName] end)
                                parts[#parts + 1] = fieldName .. "=" .. (fieldOk and describeValue(fieldValue) or "?")
                            end)
                        end)
                        if #parts > 0 then text = "{ " .. table.concat(parts, ", ") .. " }" end
                    end
                    print(("[FnafSBTrainer] %s: %s.%s = %s\n"):format(label, className, name, text))
                end
            end)
        end)
        if not filter then
            pcall(function()
                class:ForEachFunction(function(fn)
                    print(("[FnafSBTrainer] %s: function %s\n"):format(label, fn:GetFName():ToString()))
                end)
            end)
        end
        local ok, super = pcall(function() return class:GetSuperStruct() end)
        class = ok and super or nil
    end
end

-- Waarschuwing aan de rand van het scherm: de rand aan de kant van een gevaarlijke animatronic
-- kleurt rood, sterker naarmate hij dichterbij is (voor = boven, achter = onder). Komt hij met
-- snelheid op je af, dan knippert de rand en staat er "IS CHASING YOU".
do
    local enabled, hud, serial = false, nil, 0
    local ui = package.loaded["ModMenu.core.umg"]
    local danger = { [0] = true, [1] = true, [2] = true, [3] = true, [4] = true, [10] = true, [11] = true, [14] = true }
    local strips, stripSize = 7, 9

    local function clear()
        if hud and valid(hud.root) then hud.root:RemoveFromParent() end
        hud = nil
    end

    local function build(world)
        serial = serial + 1
        local name = "TrainerEdge_" .. serial
        local root = ui.Construct("/Script/UMG.UserWidget", world, name)
        local tree = ui.Construct("/Script/UMG.WidgetTree", root, name .. "_Tree")
        root.WidgetTree = tree
        local canvas = ui.Construct("/Script/UMG.CanvasPanel", tree, name .. "_Canvas")
        tree.RootWidget = canvas
        local count = 0
        local function strip(minimum, maximum, offsets)
            count = count + 1
            local border = ui.Construct("/Script/UMG.Border", canvas, name .. "_Strip" .. count)
            local slot = canvas:AddChildToCanvas(border)
            slot:SetAnchors({ Minimum = minimum, Maximum = maximum })
            slot:SetOffsets(offsets)
            border:SetBrushColor(rgba(1, .06, .10, 0))
            return border
        end
        local sides = { top = {}, bottom = {}, left = {}, right = {} }
        for index = 0, strips - 1 do
            local step = index * stripSize
            sides.top[#sides.top + 1] = strip({ X = 0, Y = 0 }, { X = 1, Y = 0 },
                { Left = 0, Top = step, Right = 0, Bottom = stripSize })
            sides.bottom[#sides.bottom + 1] = strip({ X = 0, Y = 1 }, { X = 1, Y = 1 },
                { Left = 0, Top = -step - stripSize, Right = 0, Bottom = stripSize })
            sides.left[#sides.left + 1] = strip({ X = 0, Y = 0 }, { X = 0, Y = 1 },
                { Left = step, Top = 0, Right = stripSize, Bottom = 0 })
            sides.right[#sides.right + 1] = strip({ X = 1, Y = 0 }, { X = 1, Y = 1 },
                { Left = -step - stripSize, Top = 0, Right = stripSize, Bottom = 0 })
        end
        local label = ui.Construct("/Script/UMG.TextBlock", canvas, name .. "_Label")
        local labelSlot = canvas:AddChildToCanvas(label)
        labelSlot:SetAnchors({ Minimum = { X = .5, Y = 0 }, Maximum = { X = .5, Y = 0 } })
        labelSlot:SetAlignment({ X = .5, Y = 0 })
        labelSlot:SetPosition({ X = 0, Y = 112 })
        labelSlot:SetSize({ X = 700, Y = 34 })
        ui.StyleText(label, 22, rgba(1, .15, .18, 1))
        label:SetJustification(1)
        root:SetVisibility(3)
        root:AddToViewport(82)
        hud = { root = root, sides = sides, label = label, actors = {}, scan = 0, world = world:GetAddress(),
            levels = { top = -1, bottom = -1, left = -1, right = -1 }, text = nil }
    end

    local function acquire(pawn)
        local actors = {}
        eachLoadedAI(pawn, function(actor, kind)
            if kind ~= nil and danger[kind] then
                actors[actor:GetAddress()] = { actor = actor, name = aiNames[kind] or "Animatronic" }
            end
        end)
        hud.actors = actors
    end

    local function paint(side, level)
        level = math.floor(level * 20 + .5) / 20 -- minder SetBrushColor-aanroepen
        if hud.levels[side] == level then return end
        hud.levels[side] = level
        for index, border in ipairs(hud.sides[side]) do
            local fade = (1 - (index - 1) / strips) ^ 1.6
            border:SetBrushColor(rgba(1, .06, .10, .8 * level * fade))
        end
    end

    local function update()
        local ready, pawn, controller = pcall(player)
        if not ready then clear(); return end
        local world = pawn:GetWorld()
        if not valid(world) then clear(); return end
        if not hud or hud.world ~= world:GetAddress() or not valid(hud.root) then
            clear()
            build(world)
        end
        if hud.scan == 0 then acquire(pawn) end
        hud.scan = (hud.scan + 1) % 40
        local range = tonumber(menu.Get("edgeWarning", "range")) or 15
        local now = ue.GetGameplayStatics():GetRealTimeSeconds(pawn)
        -- Hartslag bij achtervolging: vloeiend tussen 0,25 en 1, ongeveer 2 keer per seconde.
        local pulse = .25 + .75 * (.5 + .5 * math.sin(now * math.pi * 4))
        local chased = false
        local yaw = controller:GetControlRotation().Yaw
        local here = pawn:K2_GetActorLocation()
        local levels = { top = 0, bottom = 0, left = 0, right = 0 }
        local closest
        for _, entry in pairs(hud.actors) do
            local actor = entry.actor
            if valid(actor) and sameWorld(actor, pawn) and not actor.bHidden then
                local there = actor:K2_GetActorLocation()
                local dx, dy, dz = here.X - there.X, here.Y - there.Y, here.Z - there.Z
                local length = math.sqrt(dx * dx + dy * dy + dz * dz)
                local distance = length / 100
                -- Snelheid in m/s in de richting van de speler.
                local toward = 0
                local velocityOk, velocity = pcall(function() return actor:GetVelocity() end)
                if velocityOk and velocity and length > 1 then
                    toward = (velocity.X * dx + velocity.Y * dy + velocity.Z * dz) / length / 100
                end
                local chasing = (toward > 1.5 and distance < range * 2) or (toward > .8 and distance < 8)
                if chasing then chased = true end
                if distance < range or chasing then
                    local level = math.max(0, 1 - distance / range)
                    if chasing then level = math.max(level, .7) * pulse end
                    local bearing = math.deg(math.atan(there.Y - here.Y, there.X - here.X))
                    local relative = (bearing - yaw) % 360
                    if relative > 180 then relative = relative - 360 end
                    local side = math.abs(relative) <= 45 and "top" or math.abs(relative) >= 135 and "bottom"
                        or relative < 0 and "left" or "right"
                    levels[side] = math.max(levels[side], level)
                    if not closest or distance < closest.distance then
                        closest = { name = entry.name, distance = distance, chasing = chasing }
                    end
                end
            end
        end
        -- Achtervolgd: links en rechts pulseren allebei (de kant van de animatronic het sterkst).
        if chased then
            levels.left = math.max(levels.left, .75 * pulse)
            levels.right = math.max(levels.right, .75 * pulse)
        end
        for side, level in pairs(levels) do paint(side, level) end
        local text = ""
        if closest then
            text = closest.chasing and ("%s IS CHASING YOU  %.0f m"):format(closest.name:upper(), closest.distance)
                or ("%s  %.0f m"):format(closest.name:upper(), closest.distance)
        end
        if text ~= hud.text then
            hud.text = text
            ui.SetLabelText(hud.label, text)
        end
    end

    local function tick()
        if not enabled then return end
        if not gameReady() then clear(); return end
        local ok, reason = pcall(update)
        if not ok then
            enabled = false
            clear()
            menu.Set("edgeWarning", "show", false)
            report("Danger warning: " .. tostring(reason))
        end
    end

    local function setWarning(show)
        enabled = show
        if not show then clear() end
    end

    register("edgeWarning", "Danger warning", "AI", {
        { type = "checkbox", id = "show", label = "Red screen edge when an animatronic is near or chasing you",
            default = false, saveInProfile = true, onChange = setWarning },
        number("range", "Warning distance in meters (5-40)", 15, 5, 40),
    })
    _G.FnafSBTrainerEdgeTick = tick
    LoopInGameThreadWithDelay(50, tick)
end

-- Batterijbalkjes rechtsonder: Freddy, Fazwatch en zaklamp. De namen van de velden voor de
-- huidige lading verschillen; de trainer probeert de bekende namen en schrijft bij de eerste
-- keer alle "power"-velden van de inventaris naar het log.
do
    local enabled, hud, serial = false, nil, 0
    local ui = package.loaded["ModMenu.core.umg"]
    local width, rowHeight = 280, 30
    local meters = {
        { name = "FREDDY", color = rgba(1, .65, .06, 1),
            current = { "FreddyPowerLevel" }, maximum = function(inv) return inv:GetFreddyMaxPower() end },
        { name = "FAZWATCH", color = rgba(.05, .95, 1, 1),
            current = { "FazwatchPowerLevel", "PowerLevel_Fazwatch", "FazwatchPower" },
            maximum = function(inv) return inv.FazwatchMaxPowerLevel end },
        { name = "FLASHLIGHT", color = rgba(.92, .93, .97, 1),
            current = { "FlashlightPowerLevel", "FlashlightPower", "PowerLevel_Flashlight" },
            maximum = function(inv)
                for _, key in ipairs({ "FlashlightMaxPowerLevel", "MaxFlashlightPower", "FlashlightMaxPower" }) do
                    local ok, value = pcall(function() return inv[key] end)
                    if ok and type(value) == "number" and value > 0 then return value end
                end
            end },
        -- Kogels van de Fazblaster: blokjes per kogel (tot 12), anders een balk.
        { name = "BLASTER", color = rgba(1, .25, .85, 1), ammo = true },
    }
    local dumped = false

    local function clear()
        if hud and valid(hud.root) then hud.root:RemoveFromParent() end
        hud = nil
    end

    local function build(world)
        serial = serial + 1
        local name = "TrainerBattery_" .. serial
        local root = ui.Construct("/Script/UMG.UserWidget", world, name)
        local tree = ui.Construct("/Script/UMG.WidgetTree", root, name .. "_Tree")
        root.WidgetTree = tree
        local canvas = ui.Construct("/Script/UMG.CanvasPanel", tree, name .. "_Canvas")
        tree.RootWidget = canvas
        local frame = ui.Construct("/Script/UMG.CanvasPanel", canvas, name .. "_Frame")
        local frameSlot = canvas:AddChildToCanvas(frame)
        local total = #meters * rowHeight + 14
        frameSlot:SetAnchors({ Minimum = { X = 1, Y = 1 }, Maximum = { X = 1, Y = 1 } })
        frameSlot:SetAlignment({ X = 1, Y = 1 })
        frameSlot:SetPosition({ X = -20, Y = -20 })
        frameSlot:SetSize({ X = width, Y = total })
        local count = 0
        local function place(kind, left, top, w, h)
            count = count + 1
            local child = ui.Construct("/Script/UMG." .. kind, frame, name .. "_" .. kind .. count)
            local slot = frame:AddChildToCanvas(child)
            slot:SetOffsets({ Left = left, Top = top, Right = w, Bottom = h })
            return child, slot
        end
        place("Border", 2, 2, width - 4, total - 4):SetBrushColor(rgba(0, 0, 0, .5))
        _G.FnafSBTrainerHudOutline(place, 0, 0, width, total, rgba(1, .10, .16, .9))
        local rows = {}
        for index, meter in ipairs(meters) do
            local top = 8 + (index - 1) * rowHeight
            local label = place("TextBlock", 10, top + 3, 96, 20)
            ui.StyleText(label, 12, meter.color)
            ui.SetLabelText(label, meter.name)
            place("Border", 108, top + 6, 120, 12):SetBrushColor(rgba(1, 1, 1, .10))
            local fill, fillSlot = place("Border", 108, top + 6, 0, 12)
            fill:SetBrushColor(meter.color)
            local value = place("TextBlock", 234, top + 3, 44, 20)
            ui.StyleText(value, 12, meter.color)
            local pips = {}
            if meter.ammo then
                for pip = 1, 12 do
                    local block, blockSlot = place("Border", 108, top + 5, 8, 14)
                    block:SetVisibility(1)
                    pips[pip] = { widget = block, slot = blockSlot }
                end
            end
            rows[index] = { label = label, fill = fill, fillSlot = fillSlot, value = value, top = top, pips = pips }
        end
        root:SetVisibility(3)
        root:AddToViewport(83); registerHudRoot(root)
        hud = { root = root, rows = rows, world = world:GetAddress(), shown = {} }
    end

    local function reading(inv, meter)
        local current
        for _, key in ipairs(meter.current) do
            local ok, value = pcall(function() return inv[key] end)
            if ok and type(value) == "number" then current = value; break end
        end
        local ok, maximum = pcall(meter.maximum, inv)
        if not current or not ok or type(maximum) ~= "number" or maximum <= 0 then return nil end
        return math.max(0, math.min(1, current / maximum))
    end

    local function update()
        local ready, pawn = pcall(player)
        if not ready then clear(); return end
        local world = pawn:GetWorld()
        if not valid(world) then clear(); return end
        if not hud or hud.world ~= world:GetAddress() or not valid(hud.root) then
            clear()
            build(world)
        end
        local inv = inventory()
        if not dumped then
            dumped = true
            dumpObject("Battery fields", inv, "power")
        end
        local shots, capacity
        pcall(function()
            local gun = findBlaster(pawn)
            if gun and type(gun.ShotsLeft) == "number" and type(gun.TotalShots) == "number" and gun.TotalShots > 0 then
                shots, capacity = gun.ShotsLeft, gun.TotalShots
            end
        end)
        for index, meter in ipairs(meters) do
            local row, fraction = hud.rows[index], nil
            if meter.ammo then
                if shots then fraction = math.max(0, math.min(1, shots / capacity)) end
            else
                fraction = reading(inv, meter)
            end
            local visible = fraction ~= nil
            if hud.shown[index] ~= visible then
                hud.shown[index] = visible
                for _, part in ipairs({ row.fill, row.value }) do part:SetVisibility(visible and 3 or 1) end
                row.label:SetRenderOpacity(visible and 1 or .35)
            end
            if visible and meter.ammo then
                local key = shots .. "/" .. capacity
                if row.key ~= key then
                    row.key = key
                    local blocks = capacity <= 12
                    row.fill:SetVisibility(blocks and 1 or 3)
                    local step = blocks and 120 / capacity or 0
                    for pip, entry in ipairs(row.pips) do
                        local block = entry.widget
                        if blocks and pip <= capacity then
                            entry.slot:SetOffsets({ Left = 108 + (pip - 1) * step, Top = row.top + 5,
                                Right = math.max(3, step - 3), Bottom = 14 })
                            block:SetBrushColor(pip <= shots and meter.color or rgba(1, 1, 1, .12))
                            block:SetVisibility(3)
                        else
                            block:SetVisibility(1)
                        end
                    end
                    if not blocks then
                        row.fillSlot:SetOffsets({ Left = 108, Top = row.top + 6, Right = 120 * fraction, Bottom = 12 })
                    end
                    ui.SetLabelText(row.value, key)
                end
            elseif visible then
                row.fillSlot:SetOffsets({ Left = 108, Top = row.top + 6, Right = 120 * fraction, Bottom = 12 })
                ui.SetLabelText(row.value, ("%d%%"):format(math.floor(fraction * 100 + .5)))
            elseif meter.ammo then
                row.key = nil
                for _, entry in ipairs(row.pips) do entry.widget:SetVisibility(1) end
            end
        end
    end

    local function tick()
        if not enabled then return end
        if not gameReady() then clear(); return end
        local ok, reason = pcall(update)
        if not ok then
            enabled = false
            clear()
            menu.Set("batteryHud", "show", false)
            report("Battery HUD: " .. tostring(reason))
        end
    end

    local function setBattery(show)
        enabled = show
        if not show then clear() end
    end

    register("batteryHud", "Battery HUD", "Equipment", {
        { type = "checkbox", id = "show", label = "Show Freddy, Fazwatch and flashlight battery bars and Fazblaster ammo",
            default = false, saveInProfile = true, onChange = setBattery },
    })
    _G.FnafSBTrainerBatteryTick = tick
    LoopInGameThreadWithDelay(250, tick)
end

-- Freddy-HUD: alleen zichtbaar als Gregory in Freddy zit (pawn-type 3). Links een paneel met de
-- systemen van Freddy: stroom, geschatte looptijd (uit het gemeten verbruik), snelheid, een
-- hartslaglijn voor de kern (sneller bij rennen) en het aantal dreigingen in de buurt. Daarnaast
-- een scanner: robots in beeld krijgen een 3D-draadframe om hun botsingsvolume; een ring loopt
-- er van boven naar beneden overheen, daarna verschijnen naam, afstand en dreigingsniveau.
do
    local hud, serial = nil, 0
    local ui = package.loaded["ModMenu.core.umg"]
    local amber, cyan, red, white = rgba(1, .65, .06, 1), rgba(.05, .95, 1, 1), rgba(1, .14, .12, 1), rgba(.90, .97, 1, 1)
    local bars = 38
    local maxTargets, scanTime, scanRange = 5, 1.2, 40 * 100
    local highKinds = { [0] = true, [1] = true, [2] = true, [3] = true, [4] = true, [5] = true, [10] = true, [11] = true, [14] = true }
    -- 8 hoeken (bits: x, y, z) en de 12 ribben van een doos, plus een ring op halve hoogte.
    local edges = { { 0, 1 }, { 2, 3 }, { 4, 5 }, { 6, 7 }, { 0, 2 }, { 1, 3 }, { 4, 6 }, { 5, 7 },
        { 0, 4 }, { 1, 5 }, { 2, 6 }, { 3, 7 } }

    local function on(id) return menu.Get("freddyHud", id) ~= false end

    -- HUD-camera's (Cameras-tab) zijn in Freddy niet nodig: verbergen en daarna terugzetten.
    local hiddenCameras = {}
    local function hideCameras(hide)
        for _, entry in ipairs(cameraHud) do
            if valid(entry.widget) then
                local key = entry.widget:GetAddress()
                if hide and hiddenCameras[key] == nil then
                    local ok, visibility = pcall(function() return entry.widget:GetVisibility() end)
                    hiddenCameras[key] = ok and visibility or 0
                    entry.widget:SetVisibility(1)
                end
            end
        end
        if not hide then
            for _, entry in ipairs(cameraHud) do
                local key = valid(entry.widget) and entry.widget:GetAddress()
                if key and hiddenCameras[key] ~= nil then entry.widget:SetVisibility(hiddenCameras[key]) end
            end
            hiddenCameras = {}
        end
    end

    -- Tactisch beeld: donkere, harde look met groenblauwe schaduwen en oranje hooglichten, op
    -- een eigen post-processvolume. Nachtkijker/thermisch (prioriteit 100000) gaan erboven.
    local look, lookWarned = nil, {}
    local tactical = {
        AutoExposureBias = -.4, ColorSaturation = { X = .8, Y = .8, Z = .8, W = .55 },
        ColorContrast = { X = 1, Y = 1, Z = 1, W = 1.35 },
        ColorGainShadows = { X = .25, Y = 1.15, Z = .75, W = 1 },
        ColorGainHighlights = { X = 1.45, Y = .78, Z = .32, W = 1 },
        BloomIntensity = 2.2, BloomThreshold = .5, VignetteIntensity = 1.3, GrainIntensity = .3,
        SceneFringeIntensity = .9,
    }
    local function clearLook()
        if look and valid(look.actor) then pcall(function() look.actor:K2_DestroyActor() end) end
        look = nil
    end
    local function applyLook(pawn)
        local world = pawn:GetWorld()
        if look and valid(look.actor) and look.world == world:GetAddress() then return end
        clearLook()
        local statics = ue.GetGameplayStatics()
        local transform = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 0, Z = 0 },
            Scale3D = { X = 1, Y = 1, Z = 1 } }
        local actor = statics:BeginDeferredActorSpawnFromClass(world, StaticFindObject("/Script/Engine.PostProcessVolume"), transform, 1, nil)
        if not valid(actor) then return end
        statics:FinishSpawningActor(actor, transform)
        actor.bUnbound = true
        actor.Priority = 50000
        actor.BlendWeight = 1
        local settings = actor.Settings
        for key, value in pairs(tactical) do
            for _, field in ipairs({ "bOverride_" .. key, key }) do
                local ok, reason = pcall(function() settings[field] = field == key and value or true end)
                if not ok and not lookWarned[field] then
                    lookWarned[field] = true
                    print(("[FnafSBTrainer] Freddy HUD: cannot set %s: %s\n"):format(field, tostring(reason)))
                end
            end
        end
        look = { actor = actor, world = world:GetAddress() }
    end

    local function clear()
        if hud and valid(hud.root) then hud.root:RemoveFromParent() end
        hud = nil
        pcall(hideCameras, false)
        pcall(clearLook)
    end

    local function newLine(parent, prefix)
        serial = serial + 1
        local widget = ui.Construct("/Script/UMG.Border", parent, prefix .. serial)
        local slot = parent:AddChildToCanvas(widget)
        widget:SetVisibility(1)
        return { widget = widget, slot = slot, shown = false }
    end

    local function showLine(line, shown)
        if line.shown == shown then return end
        line.shown = shown
        line.widget:SetVisibility(shown and 3 or 1)
    end

    -- Een lijn is een dunne rechthoek, gedraaid om zijn midden.
    local function drawLine(line, a, b, thick, color)
        local dx, dy = b.X - a.X, b.Y - a.Y
        local length = math.sqrt(dx * dx + dy * dy)
        line.slot:SetOffsets({ Left = (a.X + b.X) / 2 - length / 2, Top = (a.Y + b.Y) / 2 - thick / 2,
            Right = length, Bottom = thick })
        line.widget:SetRenderTransformAngle(math.deg(math.atan(dy, dx)))
        if line.color ~= color then line.color = color; line.widget:SetBrushColor(color) end
        showLine(line, true)
    end

    -- Paneel in exo-stijl: donker glas, dunne staalblauwe rand met hoekhaken.
    local steel, glass = rgba(.55, .80, .95, .55), rgba(.01, .02, .03, .45)
    local function panel(canvas, name, anchor, align, position, w, h)
        local frame = ui.Construct("/Script/UMG.CanvasPanel", canvas, name)
        local slot = canvas:AddChildToCanvas(frame)
        slot:SetAnchors({ Minimum = anchor, Maximum = anchor })
        slot:SetAlignment(align)
        slot:SetPosition(position)
        slot:SetSize({ X = w, Y = h })
        local count = 0
        local function place(kind, left, top, pw, ph)
            count = count + 1
            local child = ui.Construct("/Script/UMG." .. kind, frame, name .. "_" .. kind .. count)
            frame:AddChildToCanvas(child):SetOffsets({ Left = left, Top = top, Right = pw, Bottom = ph })
            return child
        end
        local function placeSlot(kind, left, top, pw, ph)
            count = count + 1
            local child = ui.Construct("/Script/UMG." .. kind, frame, name .. "_" .. kind .. count)
            local childSlot = frame:AddChildToCanvas(child)
            childSlot:SetOffsets({ Left = left, Top = top, Right = pw, Bottom = ph })
            return child, childSlot
        end
        local function text(left, top, tw, size, color, value)
            local label = placeSlot("TextBlock", left, top, tw, size + 8)
            ui.StyleText(label, size, color)
            if value then ui.SetLabelText(label, value) end
            return label
        end
        if w > 0 then
            place("Border", 0, 0, w, h):SetBrushColor(glass)
            for _, side in ipairs({ { 0, 0, w, 1 }, { 0, h - 1, w, 1 }, { 0, 0, 1, h }, { w - 1, 0, 1, h } }) do
                place("Border", side[1], side[2], side[3], side[4]):SetBrushColor(rgba(.55, .80, .95, .22))
            end
            for _, hook in ipairs({ { 0, 0, 14, 2 }, { 0, 0, 2, 14 }, { w - 14, 0, 14, 2 }, { w - 2, 0, 2, 14 },
                { 0, h - 2, 14, 2 }, { 0, h - 14, 2, 14 }, { w - 14, h - 2, 14, 2 }, { w - 2, h - 14, 2, 14 } }) do
                place("Border", hook[1], hook[2], hook[3], hook[4]):SetBrushColor(steel)
            end
        end
        return placeSlot, text
    end

    local function build(world)
        serial = serial + 1
        local name = "TrainerFreddyHud_" .. serial
        local root = ui.Construct("/Script/UMG.UserWidget", world, name)
        local tree = ui.Construct("/Script/UMG.WidgetTree", root, name .. "_Tree")
        root.WidgetTree = tree
        local canvas = ui.Construct("/Script/UMG.CanvasPanel", tree, name .. "_Canvas")
        tree.RootWidget = canvas
        local grid = ui.Construct("/Script/UMG.CanvasPanel", canvas, name .. "_Grid")
        local gridSlot = canvas:AddChildToCanvas(grid)
        gridSlot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } })
        gridSlot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
        local scan = ui.Construct("/Script/UMG.CanvasPanel", canvas, name .. "_Scan")
        local scanSlot = canvas:AddChildToCanvas(scan)
        scanSlot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } })
        scanSlot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
        -- Vizier: hoekhaken aan de schermranden.
        for index, corner in ipairs({ { 0, 0, 1, 1 }, { 1, 0, -1, 1 }, { 0, 1, 1, -1 }, { 1, 1, -1, -1 } }) do
            for part = 1, 2 do
                local line = ui.Construct("/Script/UMG.Border", canvas, name .. "_Visor" .. index .. "_" .. part)
                local slot = canvas:AddChildToCanvas(line)
                slot:SetAnchors({ Minimum = { X = corner[1], Y = corner[2] }, Maximum = { X = corner[1], Y = corner[2] } })
                slot:SetAlignment({ X = corner[1], Y = corner[2] })
                local w, h = part == 1 and 90 or 2, part == 1 and 2 or 90
                slot:SetPosition({ X = corner[3] * 26, Y = corner[4] * 26 })
                slot:SetSize({ X = w, Y = h })
                line:SetBrushColor(rgba(.55, .80, .95, .35))
            end
        end
        local _, topText = panel(canvas, name .. "_Top", { X = .5, Y = 0 }, { X = .5, Y = 0 }, { X = 0, Y = 64 }, 0, 0)
        local title = topText(-200, 0, 400, 11, rgba(.70, .88, 1, .75), "FR-01  EXO-FRAME   ·   PILOT LINK SECURE")
        pcall(function() title:SetJustification(1) end)
        -- Links: stroomcellen.
        local leftPlace, leftText = panel(canvas, name .. "_Power", { X = 0, Y = .5 }, { X = 0, Y = .5 }, { X = 26, Y = 70 }, 300, 344)
        leftText(12, 8, 200, 10, rgba(.70, .88, 1, .8), "POWER CELLS")
        leftPlace("Border", 12, 26, 276, 1):SetBrushColor(rgba(.55, .80, .95, .25))
        local cells = {}
        for index = 1, 10 do
            local cell = leftPlace("Border", 12 + (index - 1) * 27.6, 36, 24, 22)
            cells[index] = cell
        end
        local power = leftText(12, 64, 100, 18, cyan)
        local runtime = leftText(150, 70, 140, 11, rgba(.70, .88, 1, .8))
        -- Frame-schema: vooraanzicht van het exo-frame als blauwdruk. Elk onderdeel is een
        -- rand (statuskleur) met een donker glazen binnenvlak; de groep bepaalt de kleur.
        leftText(12, 98, 200, 10, rgba(.70, .88, 1, .8), "FRAME INTEGRITY")
        leftPlace("Border", 12, 116, 276, 1):SetBrushColor(rgba(.55, .80, .95, .25))
        local fx, fy = 14, 126
        local frameParts = {}
        -- Freddy van voren: hoge hoed, ronde oren, kop met snuit en neus, ogen, tanden en strikje,
        -- romp met lichte buik, armen met schouder, elleboog en vuist, benen met knie en voeten.
        local layout = {
            head = { { 28, 11, 14, 10 }, { 30, 9, 10, 14 }, { 78, 11, 14, 10 }, { 80, 9, 10, 14 },   -- ronde oren, los van de hoed
                { 42, 20, 36, 32 }, { 39, 24, 42, 24 }, { 37, 30, 46, 12 },                 -- ronde kop met wangen
                { 46, 38, 28, 14 }, { 56, 37, 8, 5 }, { 45, 52, 30, 7 },                   -- snuit, neus, kaak
                { 52, 0, 16, 16 }, { 47, 16, 26, 4 } },               -- hoed: bol en rand, op de kop
            optics = { { 47, 28, 9, 7 }, { 64, 28, 9, 7 } },
            voice = { { 50, 46, 20, 4 }, { 48, 61, 10, 7 }, { 62, 61, 10, 7 }, { 57, 62, 6, 5 } },   -- tanden, strikje
            core = { { 54, 58, 12, 6 }, { 32, 64, 56, 32 }, { 36, 94, 48, 28 }, { 40, 120, 40, 16 } },   -- nek, borst, taille, heupen
            reactor = { { 44, 74, 32, 40 } },                         -- buik
            arms = { { 22, 64, 16, 16 }, { 82, 64, 16, 16 }, { 20, 80, 13, 26 }, { 87, 80, 13, 26 },
                { 21, 106, 11, 5 }, { 88, 106, 11, 5 }, { 18, 111, 15, 24 }, { 87, 111, 15, 24 },
                { 16, 135, 18, 14 }, { 86, 135, 18, 14 } },
            legs = { { 39, 136, 19, 28 }, { 62, 136, 19, 28 }, { 41, 164, 15, 5 }, { 64, 164, 15, 5 },
                { 38, 169, 21, 26 }, { 61, 169, 21, 26 }, { 33, 195, 27, 10 }, { 60, 195, 27, 10 } },
        }
        for _, group in ipairs({ "core", "head", "arms", "legs", "reactor", "optics", "voice" }) do
            frameParts[group] = {}
            for _, box in ipairs(layout[group]) do
                local edge = leftPlace("Border", fx + box[1], fy + box[2], box[3], box[4])
                local fill = leftPlace("Border", fx + box[1] + 1, fy + box[2] + 1, math.max(1, box[3] - 2), math.max(1, box[4] - 2))
                table.insert(frameParts[group], { edge = edge, fill = fill })
            end
        end
        -- Legenda rechts van het schema.
        local legend = {}
        for index, entry in ipairs({ { "head", "HEAD UNIT" }, { "optics", "OPTICS" }, { "voice", "VOICE MODULE" },
            { "reactor", "POWER CORE" }, { "arms", "ARM SERVOS" }, { "legs", "LEG ACTUATORS" } }) do
            local top = fy + (index - 1) * 35
            leftText(150, top, 140, 9, rgba(.70, .88, 1, .6), entry[2])
            legend[entry[1]] = leftText(150, top + 13, 140, 11, cyan)
        end
        -- Rechts: systemen.
        local rightPlace, rightText = panel(canvas, name .. "_Systems", { X = 1, Y = .5 }, { X = 1, Y = .5 }, { X = -26, Y = 20 }, 250, 176)
        rightText(12, 8, 220, 10, rgba(.70, .88, 1, .8), "SYSTEMS")
        rightPlace("Border", 12, 26, 226, 1):SetBrushColor(rgba(.55, .80, .95, .25))
        local rows = {}
        for index, label in ipairs({ "SERVO LOAD", "ACTUATOR TEMP", "GROUND SPEED" }) do
            local top = 34 + (index - 1) * 22
            rightText(12, top, 120, 10, rgba(.70, .88, 1, .7), label)
            rows[index] = rightText(140, top, 98, 11, cyan)
        end
        rightText(12, 104, 200, 10, rgba(.70, .88, 1, .7), "CORE OUTPUT")
        rightPlace("Border", 12, 146, 226, 1):SetBrushColor(rgba(.05, .95, 1, .18))
        local pulse = {}
        local step = 226 / bars
        for index = 1, bars do
            local bar, slot = rightPlace("Border", 12 + (index - 1) * step, 145, math.max(2, step - 1), 2)
            bar:SetBrushColor(cyan)
            pulse[index] = { widget = bar, slot = slot, left = 12 + (index - 1) * step, w = math.max(2, step - 1) }
        end
        -- Onder: statusbalk.
        local _, bottomText = panel(canvas, name .. "_Status", { X = .5, Y = 1 }, { X = .5, Y = 1 }, { X = 0, Y = -150 }, 0, 0)
        local status = bottomText(-260, -44, 520, 14, cyan)
        local threats = bottomText(-260, -22, 520, 11, rgba(.70, .88, 1, .8))
        for _, label in ipairs({ status, threats }) do pcall(function() label:SetJustification(1) end) end
        root:SetVisibility(3)
        root:AddToViewport(83); registerHudRoot(root)
        hud = { root = root, scan = scan, grid = grid, gridLines = {}, cells = cells, power = power, runtime = runtime, rows = rows,
            frameParts = frameParts, legend = legend, upgradesAt = 0, upgrades = {},
            pulse = pulse, status = status, threats = threats, temperature = 31,
            world = world:GetAddress(), targets = {}, marks = {}, samples = {}, phase = 0, wave = {},
            acquireAt = 0, layout = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary") }
        for index = 1, bars do hud.wave[index] = 0 end
    end
    local function acquire(pawn)
        local found = {}
        eachLoadedAI(pawn, function(actor, kind)
            local className = actor:GetClass():GetFName():ToString():lower()
            if kind == 7 or kind == 13 or className:find("freddy", 1, true) or className:find("gregory", 1, true) then return end
            local label, threat
            if className:find("sun", 1, true) then label = "SUN"
            elseif className:find("moon", 1, true) then label = "MOON"
            elseif faceByKind[kind] then label = faceByKind[kind][1]:upper()
            elseif kind ~= nil and aiNames[kind] then label = aiNames[kind]:upper() end
            if label then threat = highKinds[kind] and "HIGH" or "MEDIUM" end
            if not label and className:find("security", 1, true) then label, threat = "SECURITY BOT", "MEDIUM" end
            if not label and (kind == 9 or className:find("staff", 1, true)) then label, threat = "S.T.A.F.F. BOT", "LOW" end
            if not label then return end
            if className:find("sun", 1, true) or className:find("moon", 1, true) then threat = "HIGH" end
            found[#found + 1] = { actor = actor, id = actor:GetAddress(), label = label, threat = threat }
        end)
        hud.targets = found
    end

    -- Kernvermogen als oscilloscoopsignaal: draaggolf plus belastingsgolf en wat ruis.
    local function wave(t, load)
        return .35 * math.sin(t * math.pi * 2) + load * .5 * math.sin(t * math.pi * 6 + 1) + (math.random() - .5) * .12
    end
    local function markFor(id)
        local mark = hud.marks[id]
        if mark then return mark end
        mark = { lines = {}, ring = {}, progress = 0 }
        for index = 1, #edges do mark.lines[index] = newLine(hud.scan, "TrainerFreddyEdge_") end
        for index = 1, 4 do mark.ring[index] = newLine(hud.scan, "TrainerFreddyRing_") end
        serial = serial + 1
        mark.label = ui.Construct("/Script/UMG.TextBlock", hud.scan, "TrainerFreddyScanLabel_" .. serial)
        mark.labelSlot = hud.scan:AddChildToCanvas(mark.label)
        mark.labelSlot:SetAlignment({ X = .5, Y = 1 })
        mark.labelSlot:SetSize({ X = 220, Y = 40 })
        pcall(function() mark.label:SetJustification(1) end)
        mark.label:SetVisibility(1)
        -- Oranje "TARGET LOCKED"-plaat met een lichtstraal naar het doel.
        mark.beam = newLine(hud.scan, "TrainerFreddyBeam_")
        serial = serial + 1
        mark.badge = ui.Construct("/Script/UMG.Border", hud.scan, "TrainerFreddyBadge_" .. serial)
        mark.badgeSlot = hud.scan:AddChildToCanvas(mark.badge)
        mark.badgeSlot:SetAlignment({ X = .5, Y = 1 })
        mark.badgeSlot:SetSize({ X = 150, Y = 24 })
        mark.badge:SetBrushColor(rgba(1, .30, .06, .88))
        mark.badgeText = ui.Construct("/Script/UMG.TextBlock", hud.scan, "TrainerFreddyBadgeText_" .. serial)
        mark.badgeTextSlot = hud.scan:AddChildToCanvas(mark.badgeText)
        mark.badgeTextSlot:SetAlignment({ X = .5, Y = 1 })
        mark.badgeTextSlot:SetSize({ X = 150, Y = 22 })
        ui.StyleText(mark.badgeText, 12, rgba(1, .95, .85, 1))
        ui.SetLabelText(mark.badgeText, "TARGET LOCKED")
        pcall(function() mark.badgeText:SetJustification(1) end)
        mark.badge:SetVisibility(1)
        mark.badgeText:SetVisibility(1)
        hud.marks[id] = mark
        return mark
    end

    local function hideMark(mark)
        for _, line in ipairs(mark.lines) do showLine(line, false) end
        for _, line in ipairs(mark.ring) do showLine(line, false) end
        if mark.labelShown then mark.labelShown = false; mark.label:SetVisibility(1) end
        showLine(mark.beam, false)
        if mark.badgeShown then mark.badgeShown = false; mark.badge:SetVisibility(1); mark.badgeText:SetVisibility(1) end
    end

    local function removeMark(id, mark)
        for _, line in ipairs(mark.lines) do line.widget:RemoveFromParent() end
        for _, line in ipairs(mark.ring) do line.widget:RemoveFromParent() end
        mark.label:RemoveFromParent()
        mark.beam.widget:RemoveFromParent()
        mark.badge:RemoveFromParent()
        mark.badgeText:RemoveFromParent()
        hud.marks[id] = nil
    end

    -- Projecteert de 8 hoeken van het botsingsvolume; nil als een hoek achter de camera valt.
    local function corners(actor, controller)
        local origin, extent = {}, {}
        actor:GetActorBounds(true, origin, extent, false)
        if not extent.Z or extent.Z < 5 then
            origin, extent = {}, {}
            actor:GetActorBounds(false, origin, extent, false)
        end
        if not extent.Z or extent.Z < 5 then return nil end
        local points, low, high = {}, origin.Z - extent.Z, origin.Z + extent.Z
        for index = 0, 7 do
            local x = (index & 1 == 0) and -1 or 1
            local y = (index & 2 == 0) and -1 or 1
            local z = (index & 4 == 0) and -1 or 1
            local point = {}
            if not hud.layout:ProjectWorldLocationToWidgetPosition(controller,
                { X = origin.X + x * extent.X, Y = origin.Y + y * extent.Y, Z = origin.Z + z * extent.Z }, point, false) then
                return nil
            end
            points[index] = { X = point.X, Y = point.Y }
        end
        return points, origin, extent, low, high
    end

    local function ringAt(mark, controller, origin, extent, z, color)
        local points = {}
        for index, corner in ipairs({ { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }) do
            local point = {}
            if not hud.layout:ProjectWorldLocationToWidgetPosition(controller,
                { X = origin.X + corner[1] * extent.X, Y = origin.Y + corner[2] * extent.Y, Z = z }, point, false) then
                for _, line in ipairs(mark.ring) do showLine(line, false) end
                return
            end
            points[index] = point
        end
        for index = 1, 4 do drawLine(mark.ring[index], points[index], points[index % 4 + 1], 2, color) end
    end

    -- Vloerraster: een wereldvast oranje raster rond de voeten (stappen van 3 m, tot 15 m),
    -- in stukjes van één vak geprojecteerd en uitfadend met de afstand.
    local gridStep, gridReach = 300, 1500
    local function updateGrid(pawn, controller)
        local here = pawn:K2_GetActorLocation()
        local half = 90
        pcall(function() half = pawn.CapsuleComponent:GetScaledCapsuleHalfHeight() end)
        local z = here.Z - half + 2
        local baseX = math.floor(here.X / gridStep) * gridStep
        local baseY = math.floor(here.Y / gridStep) * gridStep
        local count = math.floor(gridReach / gridStep)
        local used = 0
        local cache = {}
        local function project(x, y)
            local key = x .. "|" .. y
            local hit = cache[key]
            if hit == nil then
                local point = {}
                hit = hud.layout:ProjectWorldLocationToWidgetPosition(controller, { X = x, Y = y, Z = z }, point, false) and point or false
                cache[key] = hit
            end
            return hit
        end
        local function segment(x1, y1, x2, y2)
            local mx, my = (x1 + x2) / 2 - here.X, (y1 + y2) / 2 - here.Y
            local fade = 1 - math.sqrt(mx * mx + my * my) / gridReach
            if fade <= 0 then return end
            local a, b = project(x1, y1), project(x2, y2)
            if not a or not b then return end
            used = used + 1
            local line = hud.gridLines[used]
            if not line then line = newLine(hud.grid, "TrainerFreddyGrid_"); hud.gridLines[used] = line end
            drawLine(line, a, b, 1.5, rgba(1, .45, .10, .55 * fade))
        end
        for i = -count, count do
            for j = -count, count - 1 do
                local x = baseX + i * gridStep
                segment(x, baseY + j * gridStep, x, baseY + (j + 1) * gridStep)
                local y = baseY + i * gridStep
                segment(baseX + j * gridStep, y, baseX + (j + 1) * gridStep, y)
            end
        end
        for index = used + 1, #hud.gridLines do showLine(hud.gridLines[index], false) end
    end
    local function updateScanner(pawn, controller, now, dt)
        local view = hud.layout:GetViewportSize(pawn)
        local dpi = hud.layout:GetViewportScale(pawn)
        local candidates = {}
        local nearby, nearest = 0, nil
        for _, target in ipairs(hud.targets) do
            local actor = target.actor
            if valid(actor) and not pawnSeen.wrecked[target.id] and sameWorld(actor, pawn) and not actor.bHidden then
                local distance = pawn:GetDistanceTo(actor)
                if distance < 3000 and target.threat ~= "LOW" then
                    nearby = nearby + 1
                    if not nearest or distance < nearest then nearest = distance end
                end
                if distance < scanRange then candidates[#candidates + 1] = { target = target, distance = distance } end
            end
        end
        table.sort(candidates, function(a, b) return a.distance < b.distance end)
        local seen = {}
        for index = 1, math.min(#candidates, maxTargets) do
            local entry, target = candidates[index], candidates[index].target
            pcall(function()
                local point = {}
                local onScreen = hud.layout:ProjectWorldLocationToWidgetPosition(controller, target.actor:K2_GetActorLocation(), point, false)
                    and point.X >= 0 and point.Y >= 0 and point.X * dpi < view.X and point.Y * dpi < view.Y
                if not onScreen or not controller:LineOfSightTo(target.actor, { X = 0, Y = 0, Z = 0 }, false) then return end
                local points, origin, extent, low, high = corners(target.actor, controller)
                if not points then return end
                seen[target.id] = true
                local mark = markFor(target.id)
                if mark.lost and now - mark.lost > 5 then mark.progress = 0 end
                mark.lost = nil
                mark.seen = now
                mark.progress = math.min(1, mark.progress + dt / scanTime)
                local color = target.threat == "HIGH" and red or target.threat == "MEDIUM" and amber or cyan
                local wire = rgba(color.R, color.G, color.B, .25 + .65 * mark.progress)
                for edge, pair in ipairs(edges) do
                    drawLine(mark.lines[edge], points[pair[1]], points[pair[2]], mark.progress < 1 and 1 or 2, wire)
                end
                -- Scanring: tijdens het scannen van boven naar beneden, daarna elke 2,5 s een puls.
                local sweep = mark.progress < 1 and mark.progress or ((now % 2.5) / 2.5)
                ringAt(mark, controller, origin, extent, high - (high - low) * sweep,
                    mark.progress < 1 and white or rgba(color.R, color.G, color.B, 1 - sweep * .8))
                local top = {}
                if hud.layout:ProjectWorldLocationToWidgetPosition(controller, { X = origin.X, Y = origin.Y, Z = high + 20 }, top, false) then
                    mark.labelSlot:SetPosition({ X = top.X, Y = top.Y })
                    local text = mark.progress < 1 and ("ANALYZING  %d%%"):format(math.floor(mark.progress * 100))
                        or ("%s  ·  %d M\nTHREAT %s"):format(target.label, math.floor(entry.distance / 100 + .5), target.threat)
                    if mark.text ~= text then mark.text = text; ui.SetLabelText(mark.label, text) end
                    local labelColor = mark.progress < 1 and white or color
                    if mark.labelColor ~= labelColor then mark.labelColor = labelColor; ui.StyleText(mark.label, 12, labelColor) end
                    if not mark.labelShown then mark.labelShown = true; mark.label:SetVisibility(3) end
                    -- Na de scan: plaat 90 px boven het doel en een straal ernaartoe.
                    local locked = mark.progress >= 1
                    if locked then
                        local badgeY = top.Y - 70
                        mark.badgeSlot:SetPosition({ X = top.X, Y = badgeY })
                        mark.badgeTextSlot:SetPosition({ X = top.X, Y = badgeY - 1 })
                        drawLine(mark.beam, { X = top.X, Y = badgeY }, { X = top.X, Y = top.Y - 34 }, 2, rgba(1, .55, .2, .8))
                    else
                        showLine(mark.beam, false)
                    end
                    if mark.badgeShown ~= locked then
                        mark.badgeShown = locked
                        mark.badge:SetVisibility(locked and 3 or 1)
                        mark.badgeText:SetVisibility(locked and 3 or 1)
                    end
                end
            end)
        end
        for id, mark in pairs(hud.marks) do
            if not seen[id] then
                hideMark(mark)
                mark.lost = mark.lost or now
                if now - mark.lost > 10 then removeMark(id, mark) end
            end
        end
        return nearby, nearest
    end

    -- Upgrades van Freddy uit de inventaris (0 = power, 1 = claws, 2 = voice box, 3 = eyes).
    -- De velden schrijft de trainer één keer naar het log, zodat een andere naam te vinden is.
    local upgradeDumped = false
    local function readUpgrades(inv)
        if not upgradeDumped then upgradeDumped = true; pcall(dumpObject, "Freddy upgrade fields", inv, "upgrade") end
        local owned = {}
        for index = 0, 3 do
            local ok, value = pcall(function() return inv:HasFreddyUpgrade(index) end)
            if ok and type(value) == "boolean" then owned[index] = value end
        end
        return owned
    end

    local function paint(group, color)
        local key = ("%.2f %.2f %.2f %.2f"):format(color.R, color.G, color.B, color.A)
        local parts = hud.frameParts[group]
        if parts.key == key then return end
        parts.key = key
        for _, part in ipairs(parts) do
            part.edge:SetBrushColor(color)
            part.fill:SetBrushColor(rgba(color.R * .35, color.G * .35, color.B * .35, .45))
        end
    end

    local function legendText(group, text, color)
        -- Cache in een Lua-tabel: label is een UE-widget, en label.text/label.color zou de
        -- UE-eigenschap Text (FText) overschrijven met een Lua-string; dat liet de game crashen.
        local label = hud.legend[group]
        hud.legendCache = hud.legendCache or {}
        local cache = hud.legendCache[group] or {}
        hud.legendCache[group] = cache
        if cache.text ~= text then cache.text = text; ui.SetLabelText(label, text) end
        if cache.color ~= color then cache.color = color; ui.StyleText(label, 11, color) end
    end

    local function updateFrame(now, fraction, load)
        if now >= hud.upgradesAt then
            hud.upgradesAt = now + 2
            pcall(function() hud.upgrades = readUpgrades(inventory()) end)
        end
        local owned = hud.upgrades
        local blink = math.floor(now * 3) % 2 == 0
        local dim = rgba(.55, .80, .95, .55)
        local enhanced = rgba(.30, 1, .55, .95)
        local critical = fraction and fraction < .1
        local function status(upgrade, nominal)
            if critical then return blink and red or rgba(1, .14, .12, .35), "POWER STARVED" end
            if owned[upgrade] == true then return enhanced, "UPGRADED" end
            if owned[upgrade] == false then return dim, "STOCK" end
            return nominal or cyan, "ONLINE"
        end
        local color, text = status(-1)
        paint("head", color); legendText("head", text, color)
        color, text = status(3); paint("optics", color); legendText("optics", text, color)
        color, text = status(2); paint("voice", color); legendText("voice", text, color)
        color, text = status(1); paint("arms", color); legendText("arms", text, color)
        -- Kern: kleur volgt de lading; bij de power-upgrade staat de capaciteit erbij.
        local coreColor = (not fraction or fraction >= .25) and cyan or (fraction >= .1 and amber or (blink and red or rgba(1, .14, .12, .35)))
        paint("reactor", coreColor)
        paint("core", critical and coreColor or rgba(.55, .80, .95, .55))
        legendText("reactor", (fraction and ("%d%%"):format(math.floor(fraction * 100 + .5)) or "--")
            .. (owned[0] == true and "  ·  CAPACITY+" or ""), coreColor)
        -- Benen: temperatuur van de actuatoren.
        local heat = hud.temperature
        local legColor = critical and coreColor or (heat > 70 and red or heat > 60 and amber or cyan)
        paint("legs", legColor)
        legendText("legs", critical and "POWER STARVED" or (heat > 70 and "OVERHEATING" or heat > 60 and "HOT"
            or (load > .5 and "UNDER LOAD" or "ONLINE")), legColor)
    end
    local function updatePanel(pawn, now, dt, nearby, nearest)
        local fraction
        pcall(function()
            local inv = inventory()
            local maximum = inv:GetFreddyMaxPower()
            if maximum > 0 then fraction = math.max(0, math.min(1, inv.FreddyPowerLevel / maximum)) end
        end)
        local blink = math.floor(now * 3) % 2 == 0
        local powerColor = (not fraction or fraction >= .25) and cyan or (fraction >= .1 and amber or red)
        if fraction then
            local lit = math.ceil(fraction * 10 - 1e-6)
            for index, cell in ipairs(hud.cells) do
                local color = index <= lit and powerColor or rgba(.55, .80, .95, .10)
                if index == lit and fraction < .1 and not blink then color = rgba(1, .14, .12, .25) end
                cell:SetBrushColor(color)
            end
            ui.SetLabelText(hud.power, ("%d%%"):format(math.floor(fraction * 100 + .5)))
            if hud.powerColor ~= powerColor then hud.powerColor = powerColor; ui.StyleText(hud.power, 18, powerColor) end
            local samples = hud.samples
            samples[#samples + 1] = { at = now, value = fraction }
            while #samples > 2 and now - samples[1].at > 15 do table.remove(samples, 1) end
            local first = samples[1]
            local rate = now - first.at > 2 and (first.value - fraction) / (now - first.at) or 0
            if rate > 1e-5 then
                local seconds = math.floor(fraction / rate)
                ui.SetLabelText(hud.runtime, ("RUNTIME  %d:%02d"):format(seconds // 60, seconds % 60))
            else
                ui.SetLabelText(hud.runtime, rate < -1e-5 and "RECHARGING" or "DRAW  STABLE")
            end
        else
            ui.SetLabelText(hud.power, "--")
            ui.SetLabelText(hud.runtime, "NO READING")
        end
        local velocity = pawn:GetVelocity()
        local mps = math.sqrt(velocity.X * velocity.X + velocity.Y * velocity.Y) / 100
        local load = math.min(1, .12 + mps / 8)
        -- Actuatoren warmen op onder belasting en koelen af in rust (tijdconstante ~8 s).
        local target = 31 + load * 48
        hud.temperature = hud.temperature + (target - hud.temperature) * math.min(1, dt / 8)
        local values = {
            { ("%d %%"):format(math.floor(load * 100 + .5)), load > .85 and amber or cyan },
            { ("%d °C"):format(math.floor(hud.temperature + .5)), hud.temperature > 70 and red or hud.temperature > 60 and amber or cyan },
            { ("%.1f m/s"):format(mps), cyan },
        }
        for index, row in ipairs(hud.rows) do
            ui.SetLabelText(row, values[index][1])
            if hud["rowColor" .. index] ~= values[index][2] then
                hud["rowColor" .. index] = values[index][2]
                ui.StyleText(row, 11, values[index][2])
            end
        end
        hud.phase = (hud.phase + dt * (.8 + load * 2.5)) % 1
        table.remove(hud.wave, 1)
        hud.wave[#hud.wave + 1] = wave(hud.phase, load)
        for index, bar in ipairs(hud.pulse) do
            local value = hud.wave[index] or 0
            local size = math.max(2, math.abs(value) * 30)
            bar.slot:SetOffsets({ Left = bar.left, Top = value >= 0 and 146 - size or 146, Right = bar.w, Bottom = size })
        end
        updateFrame(now, fraction, load)
        local state, color = "ALL SYSTEMS NOMINAL", cyan
        if fraction and fraction < .1 then
            state, color = blink and "CRITICAL  ·  POWER FAILURE IMMINENT  ·  RECHARGE" or " ", red
        elseif fraction and fraction < .25 then
            state, color = "WARNING  ·  LOW POWER", amber
        elseif hud.temperature > 70 then
            state, color = "WARNING  ·  ACTUATORS OVERHEATING", amber
        end
        if hud.state ~= state then hud.state = state; ui.SetLabelText(hud.status, state) end
        if hud.statusColor ~= color then hud.statusColor = color; ui.StyleText(hud.status, 14, color) end
        ui.SetLabelText(hud.threats, nearby == 0 and "PROXIMITY  ·  CLEAR"
            or ("PROXIMITY  ·  %d HOSTILE%s  ·  NEAREST %d M"):format(nearby, nearby == 1 and "" or "S", math.floor(nearest / 100 + .5)))
    end
    local function update()
        local ready, pawn, controller = pcall(player)
        if not ready then clear(); return end
        local inside = pcall(function() return pawn:GetPlayerPawnType() end) and pawn:GetPlayerPawnType() == 3
        local world = pawn:GetWorld()
        if not inside or not valid(world) then clear(); return end
        if not hud or hud.world ~= world:GetAddress() or not valid(hud.root) then
            clear()
            build(world)
        end
        local now = ue.GetGameplayStatics():GetRealTimeSeconds(pawn)
        local dt = math.min(.25, now - (hud.last or now))
        hud.last = now
        if now >= hud.acquireAt then hud.acquireAt = now + 1; acquire(pawn) end
        if on("hideCameras") then pcall(hideCameras, true) else pcall(hideCameras, false) end
        if on("tactical") then pcall(applyLook, pawn) else pcall(clearLook) end
        if on("grid") then
            hud.gridTick = ((hud.gridTick or 0) + 1) % 2
            if hud.gridTick == 0 then pcall(updateGrid, pawn, controller) end
        else
            for _, line in ipairs(hud.gridLines) do showLine(line, false) end
        end
        local nearby, nearest = 0, nil
        if on("scanner") then
            nearby, nearest = updateScanner(pawn, controller, now, dt)
        else
            for id, mark in pairs(hud.marks) do removeMark(id, mark) end
        end
        updatePanel(pawn, now, dt, nearby, nearest)
    end

    local function tick()
        if not on("show") then clear(); return end
        if not gameReady() then clear(); return end
        local ok, reason = pcall(update)
        if not ok then
            clear()
            menu.Set("freddyHud", "show", false)
            report("Freddy HUD: " .. tostring(reason))
        end
    end

    register("freddyHud", "Freddy HUD", "Freddy", {
        { type = "checkbox", id = "show", label = "Exo-frame HUD inside Freddy: visor, power cells, systems, status and proximity",
            default = true, saveInProfile = true },
        { type = "checkbox", id = "scanner", label = "Target scanner: wireframe, TARGET LOCKED and threat level around robots in view",
            default = true, saveInProfile = true },
        { type = "checkbox", id = "tactical", label = "Tactical image: hard contrast, green-teal shadows, orange highlights",
            default = true, saveInProfile = true },
        { type = "checkbox", id = "grid", label = "Orange floor grid around Freddy",
            default = true, saveInProfile = true },
        { type = "checkbox", id = "hideCameras", label = "Hide the HUD cameras while inside Freddy",
            default = true, saveInProfile = true },
    })
    _G.FnafSBTrainerFreddyHudTick = tick
    LoopInGameThreadWithDelay(50, tick)
end
-- Fellere zaklamp: de spotlights van het eigen personage (of van een actor die het personage
-- bezit, zoals de zaklamp) krijgen een hogere helderheid, groter bereik en eventueel een bredere
-- bundel. De game zet de helderheid zelf ook (aan/uit, flikkeren bij lage batterij): verandert die,
-- dan wordt dat de nieuwe basis. Uit = de originele waarden terug.
do
    local enabled, lights, nextScan, logged = false, {}, 0, false

    local function ownedBy(component, pawn)
        local ok, owner = pcall(function() return component:GetOwner() end)
        if not ok or not valid(owner) then return false end
        if owner:GetAddress() == pawn:GetAddress() then return true end
        local okParent, parent = pcall(function() return owner:GetOwner() end)
        return okParent and valid(parent) and parent:GetAddress() == pawn:GetAddress()
    end

    local function restore()
        for _, light in pairs(lights) do
            if valid(light.component) then
                pcall(function()
                    light.component:SetIntensity(light.intensity)
                    light.component:SetAttenuationRadius(light.radius)
                    if light.cone then light.component:SetOuterConeAngle(light.cone) end
                end)
            end
        end
        lights = {}
    end

    local function scan(pawn)
        local found = {}
        for _, component in ipairs(FindAllOf("SpotLightComponent") or {}) do
            if valid(component) and ownedBy(component, pawn) then
                local address = component:GetAddress()
                found[address] = lights[address] or {
                    component = component,
                    intensity = component.Intensity, radius = component.AttenuationRadius,
                    cone = component.OuterConeAngle,
                }
                if not logged then
                    print(("[FnafSBTrainer] Flashlight light: %s on %s, intensity %s, radius %s, cone %s\n"):format(
                        component:GetFName():ToString(), component:GetOwner():GetClass():GetFName():ToString(),
                        tostring(component.Intensity), tostring(component.AttenuationRadius),
                        tostring(component.OuterConeAngle)))
                end
            end
        end
        logged = true
        lights = found
    end

    local function update()
        local ok, pawn = pcall(player)
        if not ok then return end
        local now = os.clock()
        if now >= nextScan then
            nextScan = now + 5
            scan(pawn)
        end
        local brightness = (tonumber(menu.Get("flashlightBoost", "brightness")) or 250) / 100
        local reach = (tonumber(menu.Get("flashlightBoost", "range")) or 150) / 100
        local cone = tonumber(menu.Get("flashlightBoost", "cone")) or 0
        for address, light in pairs(lights) do
            local component = light.component
            if not valid(component) then
                lights[address] = nil
            else
                -- Heeft de game zelf iets veranderd? Dan is dat de nieuwe basis.
                local current = component.Intensity
                if light.set and type(current) == "number" and math.abs(current - light.set) > .01 then
                    light.intensity = current
                end
                light.set = light.intensity * brightness
                component:SetIntensity(light.set)
                component:SetAttenuationRadius(light.radius * reach)
                if light.cone then component:SetOuterConeAngle(cone > 0 and cone or light.cone) end
            end
        end
    end

    local function tick()
        if not enabled then return end
        local ok, reason = pcall(update)
        if not ok then
            enabled = false
            restore()
            menu.Set("flashlightBoost", "show", false)
            report("Flashlight boost: " .. tostring(reason))
        end
    end

    local function setBoost(show)
        enabled = show
        nextScan = 0
        if not show then pcall(restore) end
    end

    register("flashlightBoost", "Brighter flashlight", "Equipment", {
        { type = "checkbox", id = "show", label = "Make the flashlight brighter and reach further",
            default = false, saveInProfile = true, onChange = setBoost },
        row(number("brightness", "Brightness in % (100-500)", 250, 100, 500),
            number("range", "Reach in % (100-300)", 150, 100, 300)),
        number("cone", "Beam width in degrees (0 = game default, 10-80)", 0, 0, 80),
    })
    _G.FnafSBTrainerFlashlightTick = tick
    LoopInGameThreadWithDelay(250, tick)
end

-- Plaatjes uit de map Assets van de trainer (gemaakt met scripts/make-*.ps1) als textuur
-- inladen. Geeft nil als het bestand ontbreekt of de game het niet kan inladen.
local trainerTexture
do
    local assetDir = nil
    function trainerTexture(world, fileName)
    if assetDir == nil then
        assetDir = false
        local candidates = {}
        pcall(function()
            local source = debug.getinfo(1, "S").source or ""
            local dir = source:match("^@(.*)[/\\]Scripts[/\\][^/\\]*$")
            if dir then candidates[#candidates + 1] = dir .. "/Assets/" end
        end)
        candidates[#candidates + 1] = "ue4ss/Mods/FnafSBTrainer/Assets/"
        candidates[#candidates + 1] = "Mods/FnafSBTrainer/Assets/"
        for _, candidate in ipairs(candidates) do
            local file = io.open(candidate .. "scope.png", "rb")
            if file then file:close(); assetDir = candidate; break end
        end
        print(("[FnafSBTrainer] Trainer images: %s\n"):format(tostring(assetDir)))
    end
    if not assetDir then return nil end
    local ok, texture = pcall(function()
        local library = StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
        return library:ImportFileAsTexture2D(world, assetDir .. fileName)
    end)
    if ok and valid(texture) then return texture end
    print(("[FnafSBTrainer] Image %s could not be loaded: %s\n"):format(fileName, tostring(texture)))
    return nil
end
end

-- Nachtkijker en thermische kijker. Beide passen de post-processing van de camera van het eigen
-- personage aan (belichting, kleur, ruis, vignet); de oude waarden worden bewaard en teruggezet.
-- Thermisch tekent daarnaast warmtevlekken op de botten van AI-figuren binnen bereik, ook achter
-- muren. Sneltoets N: uit -> nacht -> thermisch -> uit.
do
    local ui = package.loaded["ModMenu.core.umg"]
    local mode, applied, overlay, serial, warned = "off", nil, nil, 0, {}
    local fields = {
        "bOverride_AutoExposureBias", "AutoExposureBias",
        "bOverride_AutoExposureMinBrightness", "AutoExposureMinBrightness",
        "bOverride_AutoExposureMaxBrightness", "AutoExposureMaxBrightness",
        "bOverride_ColorSaturation", "ColorSaturation", "bOverride_ColorGain", "ColorGain",
        "bOverride_ColorContrast", "ColorContrast", "bOverride_GrainIntensity", "GrainIntensity",
        "bOverride_VignetteIntensity", "VignetteIntensity", "bOverride_BloomIntensity", "BloomIntensity",
        "bOverride_BloomThreshold", "BloomThreshold", "bOverride_MotionBlurAmount", "MotionBlurAmount",
        "bOverride_DepthOfFieldFocalDistance", "DepthOfFieldFocalDistance",
        "bOverride_DepthOfFieldFstop", "DepthOfFieldFstop",
        "bOverride_DepthOfFieldSensorWidth", "DepthOfFieldSensorWidth",
        "bOverride_SceneFringeIntensity", "SceneFringeIntensity",
        "bOverride_IndirectLightingIntensity", "IndirectLightingIntensity",
    }
    -- Lagere renderresolutie = korrelig sensorbeeld (thermisch 40%, nacht 70%).
    local screenPercentage = nil
    local function setScreenPercentage(pawn, controller, value)
        local system = ue.GetKismetSystemLibrary()
        if value then
            if not screenPercentage then
                local ok, current = pcall(function() return system:GetConsoleVariableFloatValue("r.ScreenPercentage") end)
                screenPercentage = (ok and type(current) == "number" and current > 0) and current or 100
            end
            system:ExecuteConsoleCommand(pawn, ("r.ScreenPercentage %d"):format(value), controller)
        elseif screenPercentage then
            pcall(function()
                system:ExecuteConsoleCommand(pawn, ("r.ScreenPercentage %g"):format(screenPercentage), controller)
            end)
            screenPercentage = nil
        end
    end

    local function copy(value)
        if type(value) ~= "userdata" and type(value) ~= "table" then return value end
        local ok, result = pcall(function() return { X = value.X, Y = value.Y, Z = value.Z, W = value.W } end)
        return ok and result or nil
    end

    local function setField(settings, key, value)
        local ok, reason = pcall(function() settings[key] = value end)
        if not ok and not warned[key] then
            warned[key] = true
            print(("[FnafSBTrainer] Vision: cannot set %s: %s\n"):format(key, tostring(reason)))
        end
    end

    local function cameraOf(pawn)
        for _, camera in ipairs(FindAllOf("CameraComponent") or {}) do
            local ok, owner = pcall(function() return camera:GetOwner() end)
            if ok and valid(owner) and owner:GetAddress() == pawn:GetAddress() then return camera end
        end
    end

    local function restoreCamera()
        if applied and valid(applied.camera) then
            local settings = applied.camera.PostProcessSettings
            for key, value in pairs(applied.saved) do setField(settings, key, value) end
            pcall(function() applied.camera.PostProcessBlendWeight = applied.weight end)
        end
        applied = nil
    end

    local function looks(which)
        local strength = tonumber(menu.Get("vision", "strength")) or 4
        if which == "night" then
            -- Fosforgroene beeldversterker: veel korrel, gloed om lampen, tunnelrand, licht wazig.
            local look = {
                AutoExposureBias = strength, AutoExposureMinBrightness = .005, AutoExposureMaxBrightness = 1.5,
                ColorSaturation = { X = 1, Y = 1, Z = 1, W = 0 },
                ColorGain = { X = .28, Y = 1.5, Z = .32, W = 1 },
                ColorContrast = { X = 1, Y = 1, Z = 1, W = 1.25 },
                GrainIntensity = 1, VignetteIntensity = 2.2, BloomIntensity = 4, BloomThreshold = .2,
                MotionBlurAmount = 1.5, SceneFringeIntensity = 1.5,
                DepthOfFieldFocalDistance = 150, DepthOfFieldFstop = 4, DepthOfFieldSensorWidth = 60,
            }
            -- Echte nacht: gebakken licht (lightmaps) telt niet mee.
            if menu.Get("vision", "lightsOut") ~= false then look.IndirectLightingIntensity = 0 end
            return look
        end
        -- Warmtecamera: de wereld is koud, egaal en wazig (een sensor ziet geen fijne details).
        -- Ironbow: koude wereld diep paarsblauw. Regenboog: blauwgroen. White hot: grijs.
        local gains = { ironbow = { X = .36, Y = .07, Z = 1, W = 1 }, rainbow = { X = .05, Y = .55, Z = .75, W = 1 },
            whiteHot = { X = .7, Y = .72, Z = .74, W = 1 } }
        return {
            AutoExposureBias = -1.3, AutoExposureMinBrightness = .03,
            ColorSaturation = { X = 1, Y = 1, Z = 1, W = 0 },
            ColorGain = gains[menu.Get("vision", "palette")] or gains.whiteHot,
            ColorContrast = { X = 1, Y = 1, Z = 1, W = .75 },
            GrainIntensity = .45, VignetteIntensity = .7, BloomIntensity = 0, BloomThreshold = 8,
            MotionBlurAmount = 1, SceneFringeIntensity = 0,
            DepthOfFieldFocalDistance = 5, DepthOfFieldFstop = 1, DepthOfFieldSensorWidth = 250,
        }
    end

    local function applyCamera(pawn)
        local strength = tonumber(menu.Get("vision", "strength")) or 4
        local palette = menu.Get("vision", "palette")
        if applied and (not valid(applied.camera) or applied.pawn ~= pawn:GetAddress() or applied.mode ~= mode
            or applied.strength ~= strength or applied.palette ~= palette
            or applied.lightsOut ~= (menu.Get("vision", "lightsOut") ~= false)) then
            restoreCamera()
        end
        if applied then return end
        local camera = cameraOf(pawn)
        if not camera then error("No camera found on the player.", 0) end
        local settings = camera.PostProcessSettings
        local saved = {}
        for _, key in ipairs(fields) do
            local ok, value = pcall(function() return settings[key] end)
            if ok then saved[key] = copy(value) end
        end
        applied = { camera = camera, pawn = pawn:GetAddress(), mode = mode, saved = saved, strength = strength,
            palette = palette, lightsOut = menu.Get("vision", "lightsOut") ~= false,
            weight = camera.PostProcessBlendWeight }
        camera.PostProcessBlendWeight = 1
        for key, value in pairs(looks(mode)) do
            setField(settings, "bOverride_" .. key, true)
            setField(settings, key, value)
        end
    end


    -- Dezelfde look ook op een post-processvolume dat overal geldt (unbound): zo blijft de
    -- nachtkijker/thermisch ook actief als de game een andere camera gebruikt, zoals bij een
    -- jumpscare (anders kwam het gebakken licht en de normale kleur dan ineens terug).
    local volume = nil
    local function clearVolume()
        if volume and valid(volume.actor) then pcall(function() volume.actor:K2_DestroyActor() end) end
        volume = nil
    end
    local function applyVolume(pawn)
        local world = pawn:GetWorld()
        local key = table.concat({ mode, tostring(menu.Get("vision", "strength")), tostring(menu.Get("vision", "palette")),
            tostring(menu.Get("vision", "lightsOut") ~= false) }, "|")
        if volume and (not valid(volume.actor) or volume.world ~= world:GetAddress()) then clearVolume() end
        if volume and volume.key == key then return end
        if not volume then
            local statics = ue.GetGameplayStatics()
            local transform = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 0, Z = 0 },
                Scale3D = { X = 1, Y = 1, Z = 1 } }
            local actor = statics:BeginDeferredActorSpawnFromClass(world,
                StaticFindObject("/Script/Engine.PostProcessVolume"), transform, 1, nil)
            if not valid(actor) then error("Could not create the post-process volume.", 0) end
            statics:FinishSpawningActor(actor, transform)
            actor.bUnbound = true
            actor.Priority = 100000
            actor.BlendWeight = 1
            pcall(function() actor.bEnabled = true end)
            volume = { actor = actor, world = world:GetAddress() }
            print("[FnafSBTrainer] Vision: world-wide post-process volume created" .. string.char(10))
        end
        local settings = volume.actor.Settings
        -- Eerst alles uit wat een vorige modus aanzette, dan de huidige look.
        for index = 1, #fields, 2 do setField(settings, fields[index], false) end
        for name, value in pairs(looks(mode)) do
            setField(settings, "bOverride_" .. name, true)
            setField(settings, name, value)
        end
        pcall(function() volume.actor.Settings = settings end)
        volume.key = key
    end

    -- Warmtebeeld: per figuur een paar botten, elk een vlek van drie lagen (rood, oranje, geel).
    local function clearOverlay()
        if overlay and valid(overlay.root) then overlay.root:RemoveFromParent() end
        overlay = nil
    end

    local function buildOverlay(world)
        serial = serial + 1
        local name = "TrainerThermal_" .. serial
        local root = ui.Construct("/Script/UMG.UserWidget", world, name)
        local tree = ui.Construct("/Script/UMG.WidgetTree", root, name .. "_Tree")
        root.WidgetTree = tree
        local canvas = ui.Construct("/Script/UMG.CanvasPanel", tree, name .. "_Canvas")
        tree.RootWidget = canvas
        root:SetVisibility(3)
        root:AddToViewport(79)
        overlay = { root = root, canvas = canvas, name = name, world = world:GetAddress(), blobs = {}, count = 0,
            actors = {}, scan = 0, layout = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary") }
        overlay.heat = trainerTexture(world, "heat.png")
    end

    -- Vijf zachte lagen per vlek: van een grote, vage rand naar een kleine, felle kern. Zo lopen de
    -- vlekken van één figuur in elkaar over tot een gloeiend silhouet.
    local palettes = {
        whiteHot = {
            { scale = 1.6, color = rgba(.55, .55, .55, .10) },
            { scale = 1.15, color = rgba(.7, .7, .7, .16) },
            { scale = .8, color = rgba(.85, .85, .85, .26) },
            { scale = .5, color = rgba(.95, .95, .95, .45) },
            { scale = .28, color = rgba(1, 1, 1, .8) },
        },
        ironbow = {
            { scale = 1.6, color = rgba(.75, .05, .55, .2) },
            { scale = 1.15, color = rgba(.95, .15, .25, .3) },
            { scale = .8, color = rgba(1, .45, .05, .45) },
            { scale = .5, color = rgba(1, .78, .15, .6) },
            { scale = .28, color = rgba(1, .97, .7, .9) },
        },
        rainbow = {
            { scale = 1.6, color = rgba(.55, .95, .1, .22) },
            { scale = 1.15, color = rgba(1, .9, .05, .35) },
            { scale = .8, color = rgba(1, .55, 0, .5) },
            { scale = .5, color = rgba(1, .15, .05, .65) },
            { scale = .28, color = rgba(.85, 0, .1, .85) },
        },
    }

    -- Een warmtevlek: drie lagen (zachte gloed, midden, felle kern). Met heat.png zijn ze rond en
    -- zacht; zonder dat plaatje vierkantjes als reserve.
    local function blob(index)
        local entry = overlay.blobs[index]
        if entry then return entry end
        entry = { parts = {} }
        local layers = palettes[overlay.palette] or palettes.whiteHot
        local picked = overlay.heat and { 1, 3, 5 } or { 1, 2, 3, 4, 5 }
        for layer, which in ipairs(picked) do
            local look = layers[which]
            overlay.count = overlay.count + 1
            local widget
            if overlay.heat then
                widget = ui.Construct("/Script/UMG.Image", overlay.canvas, overlay.name .. "_Heat" .. overlay.count)
                widget:SetBrushFromTexture(overlay.heat, false)
                local c = look.color
                widget:SetColorAndOpacity(rgba(c.R, c.G, c.B, math.min(1, c.A * 1.6)))
            else
                widget = ui.Construct("/Script/UMG.Border", overlay.canvas, overlay.name .. "_Heat" .. overlay.count)
                widget:SetBrushColor(look.color)
            end
            local slot = overlay.canvas:AddChildToCanvas(widget)
            slot:SetAlignment({ X = .5, Y = .5 })
            widget:SetVisibility(1)
            entry.parts[layer] = { widget = widget, slot = slot, scale = look.scale * (overlay.heat and 1.5 or 1),
                core = layer == #picked }
        end
        overlay.blobs[index] = entry
        return entry
    end

    -- Het skelet van een figuur: botten die minstens 9 cm uit elkaar liggen (max. 34), elk met het
    -- dichtstbijzijnde gekozen bovenliggende bot. Tussen bot en ouder komt nog een punt, zodat
    -- armen, benen en romp doorlopende vormen worden.
    local function bonesOf(entry)
        if entry.bones ~= nil then return entry.bones end
        entry.bones = false
        pcall(function()
            local mesh = entry.actor.Mesh
            local total = mesh:GetNumBones()
            if type(total) ~= "number" or total < 2 then return end
            local all, index = {}, {}
            for bone = 0, math.min(total, 160) - 1 do
                local name = mesh:GetBoneName(bone)
                local ok, at = pcall(function() return mesh:GetSocketLocation(name) end)
                if name and ok and at then
                    local key = name:ToString()
                    local parent = nil
                    pcall(function() parent = mesh:GetParentBone(name):ToString() end)
                    all[#all + 1] = { name = name, key = key, parent = parent, at = { X = at.X, Y = at.Y, Z = at.Z } }
                    index[key] = all[#all]
                end
            end
            local chosen, byKey = {}, {}
            for _, bone in ipairs(all) do
                local far = true
                for _, other in ipairs(chosen) do
                    local dx, dy, dz = bone.at.X - other.at.X, bone.at.Y - other.at.Y, bone.at.Z - other.at.Z
                    if dx * dx + dy * dy + dz * dz < 81 then far = false; break end
                end
                if far and #chosen < 34 then chosen[#chosen + 1] = bone; byKey[bone.key] = #chosen end
            end
            for _, bone in ipairs(chosen) do
                local parent = bone.parent
                while parent and parent ~= "None" and not byKey[parent] do
                    parent = index[parent] and index[parent].parent or nil
                end
                bone.parentIndex = parent and byKey[parent] or nil
            end
            if #chosen > 0 then entry.bones = chosen end
        end)
        return entry.bones
    end

    local function heatPoints(entry)
        local points = {}
        local bones = bonesOf(entry)
        if bones then
            local mesh = entry.actor.Mesh
            local at = {}
            for index, bone in ipairs(bones) do
                local ok, point = pcall(function() return mesh:GetSocketLocation(bone.name) end)
                if ok and point then
                    at[index] = point
                    points[#points + 1] = { point = point, weight = 1 }
                end
            end
            for index, bone in ipairs(bones) do
                local a, b = at[index], bone.parentIndex and at[bone.parentIndex]
                if a and b then
                    local dx, dy, dz = a.X - b.X, a.Y - b.Y, a.Z - b.Z
                    if dx * dx + dy * dy + dz * dz > 100 then
                        points[#points + 1] = { point = { X = (a.X + b.X) / 2, Y = (a.Y + b.Y) / 2, Z = (a.Z + b.Z) / 2 },
                            weight = .9 }
                    end
                end
            end
        end
        if #points == 0 then
            local base, half = entry.actor:K2_GetActorLocation(), 90
            pcall(function() half = entry.actor.CapsuleComponent:GetScaledCapsuleHalfHeight() end)
            for step = -4, 4 do
                points[#points + 1] = { point = { X = base.X, Y = base.Y, Z = base.Z + step * half * .2 }, weight = 1.3 }
            end
        end
        return points
    end

    local function updateThermal(pawn, controller)
        local world = pawn:GetWorld()
        local palette = menu.Get("vision", "palette") or "whiteHot"
        if not overlay or overlay.world ~= world:GetAddress() or not valid(overlay.root) or overlay.palette ~= palette then
            clearOverlay()
            buildOverlay(world)
            overlay.palette = palette
        end
        if overlay.scan == 0 then
            local actors = {}
            eachLoadedAI(pawn, function(actor)
                local id = actor:GetAddress()
                actors[id] = overlay.actors[id] or { actor = actor }
            end)
            overlay.actors = actors
        end
        overlay.scan = (overlay.scan + 1) % 30
        local range = (tonumber(menu.Get("vision", "range")) or 30) * 100
        local here = pawn:K2_GetActorLocation()
        local used = 0
        for _, entry in pairs(overlay.actors) do
            local actor = entry.actor
            if valid(actor) and sameWorld(actor, pawn) and not actor.bHidden then
                local there = actor:K2_GetActorLocation()
                local dx, dy, dz = here.X - there.X, here.Y - there.Y, here.Z - there.Z
                local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
                if distance <= range then
                    -- Achter een muur: vaag en doorzichtig, zonder felle kern (de warmte "lekt" er
                    -- alleen doorheen). In het zicht: het volle silhouet.
                    local seen = false
                    pcall(function() seen = controller:LineOfSightTo(actor, { X = 0, Y = 0, Z = 0 }, false) end)
                    local size = math.max(8, math.min(60, 3000 / math.max(distance / 100, 1) / 10))
                    local blur, opacity = seen and 1 or 1.5, seen and 1 or .32
                    for _, heat in ipairs(heatPoints(entry)) do
                        local screen = {}
                        if overlay.layout:ProjectWorldLocationToWidgetPosition(controller, heat.point, screen, false) then
                            used = used + 1
                            for _, part in ipairs(blob(used).parts) do
                                local side = size * part.scale * heat.weight * blur
                                part.slot:SetPosition({ X = screen.X, Y = screen.Y })
                                part.slot:SetSize({ X = side, Y = side })
                                local alpha = (part.core and not seen) and 0 or opacity
                                if part.alpha ~= alpha then part.alpha = alpha; part.widget:SetRenderOpacity(alpha) end
                                part.widget:SetVisibility(3)
                            end
                        end
                    end
                end
            end
        end
        for index = used + 1, #overlay.blobs do
            for _, part in ipairs(overlay.blobs[index].parts) do part.widget:SetVisibility(1) end
        end
    end

    -- Kijkerbeeld: bij de nachtkijker een plaatje met twee kokers en vignet (Assets/
    -- nightvision-binocular.png) of alleen een vignet; lukt dat niet, dan het masker uit stroken.
    -- Daarover de info van het apparaat zelf: type, IR-lamp, versterking, klok, opname, kompas,
    -- hoek, batterij en doelen in beeld. Thermisch: alleen de info (een warmtecamera heeft een
    -- rechthoekig scherm).
    local mask = nil
    local function clearMask()
        if mask and valid(mask.root) then mask.root:RemoveFromParent() end
        mask = nil
    end
    local startedAt = os.time()
    local function setInfo(key, text)
        if mask.texts[key] ~= text then
            mask.texts[key] = text
            ui.SetLabelText(mask.labels[key], text)
        end
    end
    local compassPoints = { "N", "NE", "E", "SE", "S", "SW", "W", "NW" }
    local function updateInfo(controller)
        local camera = controller.PlayerCameraManager
        local rotation = camera:GetCameraRotation()
        local heading = math.floor((rotation.Yaw % 360) + .5) % 360
        local blink = math.floor(os.clock() * 2) % 2 == 0
        local battery = math.max(12, 100 - math.floor((os.time() - startedAt) / 90))
        local targets = _G.FnafSBTrainerTargetInfo or {}
        local thermal = mask.kind == "thermal"
        if thermal then
            setInfo("title", "THERMAL  " .. (({ ironbow = "IRONBOW", rainbow = "RAINBOW" })[menu.Get("vision", "palette")] or "WHITE HOT"))
            -- Temperaturen: omgeving schommelt rustig; een animatronic in beeld is warm (motoren).
            mask.ambient = math.max(17.5, math.min(22, (mask.ambient or 19.6) + (math.random() - .5) * .08))
            local hot = (targets.count or 0) > 0
            local center = hot and (33.5 + math.sin(os.clock() * .7) * 1.4) or mask.ambient
            setInfo("center", ("%.1f°C"):format(center))
            setInfo("low", ("%.1f"):format(mask.ambient - 6.5))
            setInfo("high", ("%.1f"):format(hot and 37.4 or mask.ambient + 9.3))
            setInfo("status", ("RANGE %d m    NUC OK"):format(tonumber(menu.Get("vision", "range")) or 30))
        else
            setInfo("title", "NV-3  GEN III  AUTO-GATED")
            setInfo("status", ("IR %s ON    GAIN %d"):format(blink and "●" or "  ", tonumber(menu.Get("vision", "strength")) or 4))
        end
        setInfo("clock", os.date("%H:%M:%S"))
        setInfo("rec", (blink and "● " or "   ") .. "REC")
        setInfo("bar", ("AZ %03d° %-2s    ELV %+03d°    BAT %d%%"):format(heading,
            compassPoints[math.floor(((heading + 22.5) % 360) / 45) + 1], math.floor(rotation.Pitch + .5), battery))
        if (targets.count or 0) > 0 then
            setInfo("targets", ("TARGETS %d    NEAREST %d m"):format(targets.count, targets.nearest or 0))
        else
            setInfo("targets", "NO TARGETS")
        end
    end
    -- Kleur op de temperatuurschaal (0 = koud, 1 = heet) per kleurenschema.
    local scaleStops = {
        whiteHot = { { 0, 0, 0, 0 }, { 1, 1, 1, 1 } },
        ironbow = { { 0, .03, 0, .12 }, { .3, .35, 0, .6 }, { .55, .85, .1, .4 }, { .75, 1, .5, .05 },
            { .9, 1, .85, .2 }, { 1, 1, 1, .85 } },
        rainbow = { { 0, 0, 0, .3 }, { .2, 0, .4, .9 }, { .4, 0, .8, .6 }, { .6, .5, .95, .1 },
            { .78, 1, .9, 0 }, { .9, 1, .35, 0 }, { 1, .9, 0, 0 } },
    }
    local function thermalScale(palette, t)
        local stops = scaleStops[palette] or scaleStops.whiteHot
        for index = 2, #stops do
            local a, b = stops[index - 1], stops[index]
            if t <= b[1] then
                local k = (t - a[1]) / math.max(.0001, b[1] - a[1])
                return rgba(a[2] + (b[2] - a[2]) * k, a[3] + (b[3] - a[3]) * k, a[4] + (b[4] - a[4]) * k, 1)
            end
        end
        local last = stops[#stops]
        return rgba(last[2], last[3], last[4], 1)
    end
    local function buildMask(world, kind, palette, bino)
        serial = serial + 1
        local name = "TrainerNightMask_" .. serial
        local root = ui.Construct("/Script/UMG.UserWidget", world, name)
        local tree = ui.Construct("/Script/UMG.WidgetTree", root, name .. "_Tree")
        root.WidgetTree = tree
        local canvas = ui.Construct("/Script/UMG.CanvasPanel", tree, name .. "_Canvas")
        tree.RootWidget = canvas
        local texture = nil
        if kind == "binocular" or kind == "vignette" then
            texture = trainerTexture(world, kind == "binocular" and "nightvision-binocular.png" or "nightvision-vignette.png")
        elseif kind == "thermal" and bino then
            -- Thermisch met hetzelfde kijkerbeeld (twee kokers) als de nachtkijker.
            texture = trainerTexture(world, "nightvision-binocular.png")
        end
        if texture then
            local image = ui.Construct("/Script/UMG.Image", canvas, name .. "_Image")
            local imageSlot = canvas:AddChildToCanvas(image)
            imageSlot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } })
            imageSlot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
            image:SetBrushFromTexture(texture, false)
        end
        local labels = {}
        local color = kind == "thermal" and rgba(.92, .94, .96, .9) or rgba(.55, 1, .5, .88)
        local function label(key, x, y, justify, size)

            local text = ui.Construct("/Script/UMG.TextBlock", canvas, name .. "_" .. key)
            local slot = canvas:AddChildToCanvas(text)
            slot:SetAnchors({ Minimum = { X = x, Y = y }, Maximum = { X = x, Y = y } })
            slot:SetAlignment({ X = justify / 2, Y = .5 })
            slot:SetSize({ X = 640, Y = size + 12 })
            ui.StyleText(text, size, color)
            pcall(function() text:SetJustification(justify) end)
            labels[key] = text
            return slot
        end
        local thermal = kind == "thermal"
        label("title", .17, .15, 0, 17)
        label("status", .17, .185, 0, 14)
        label("clock", .83, .15, 2, 17)
        label("rec", .83, .185, 2, 14)
        label("bar", .5, thermal and .82 or .88, 1, 16)
        label("targets", .5, thermal and .855 or .915, 1, 14)
        if thermal then
            -- Temperatuurschaal onderin (zoals een echte warmtecamera) met laagste en hoogste waarde,
            -- en bovenin de meting in het midden van het beeld.
            label("center", .5, .07, 1, 30)
            label("low", .5, .925, 2, 16):SetPosition({ X = -272, Y = 0 })
            label("high", .5, .925, 0, 16):SetPosition({ X = 272, Y = 0 })
            local back = ui.Construct("/Script/UMG.Border", canvas, name .. "_ScaleBack")
            local backSlot = canvas:AddChildToCanvas(back)
            backSlot:SetAnchors({ Minimum = { X = .5, Y = .925 }, Maximum = { X = .5, Y = .925 } })
            backSlot:SetOffsets({ Left = -262, Top = -11, Right = 524, Bottom = 22 })
            back:SetBrushColor(rgba(.9, .92, .95, .8))
            local segments = 40
            for index = 0, segments - 1 do
                local part = ui.Construct("/Script/UMG.Border", canvas, name .. "_Scale" .. index)
                local partSlot = canvas:AddChildToCanvas(part)
                partSlot:SetAnchors({ Minimum = { X = .5, Y = .925 }, Maximum = { X = .5, Y = .925 } })
                partSlot:SetOffsets({ Left = -260 + index * 13, Top = -9, Right = 13, Bottom = 18 })
                part:SetBrushColor(thermalScale(palette, index / (segments - 1)))
            end
        end
        if texture or kind ~= "binocular" then
            root:SetVisibility(3)
            root:AddToViewport(78)
            mask = { root = root, world = world:GetAddress(), kind = kind, labels = labels, texts = {}, palette = palette, bino = bino }
            return
        end
        local count, rows, aspect = 0, 90, 9 / 16
        local radius, centers = .46, { .5 - .2, .5 + .2 }
        local function strip(x0, x1, y0, y1)
            if x1 - x0 < .0005 then return end
            count = count + 1
            local border = ui.Construct("/Script/UMG.Border", canvas, name .. "_Strip" .. count)
            local slot = canvas:AddChildToCanvas(border)
            slot:SetAnchors({ Minimum = { X = x0, Y = y0 }, Maximum = { X = x1, Y = y1 } })
            slot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
            border:SetBrushColor(rgba(0, 0, 0, 1))
        end
        for row = 0, rows - 1 do
            local y0, y1 = row / rows, (row + 1) / rows
            local dy = math.abs((y0 + y1) / 2 - .5)
            if dy >= radius then
                strip(0, 1, y0, y1)
            else
                local half = math.sqrt(radius * radius - dy * dy) * aspect
                local a1, b1 = centers[1] - half, centers[1] + half
                local a2, b2 = centers[2] - half, centers[2] + half
                strip(0, math.max(0, a1), y0, y1)
                if b1 < a2 then strip(b1, a2, y0, y1) end
                strip(math.min(1, b2), 1, y0, y1)
            end
        end
        root:SetVisibility(3)
        root:AddToViewport(78)
        mask = { root = root, world = world:GetAddress(), kind = kind, labels = labels, texts = {}, palette = palette, bino = bino }
    end

    -- Infraroodlamp: een bundel (spotlamp) vanaf het hoofd in de kijkrichting, zoals de IR-lamp op
    -- een echte nachtkijker: zo zie je ook in volledig donkere ruimtes iets. Alleen zolang de
    -- nachtkijker aan staat; de sterkte (1-8) bepaalt hoe fel en hoe ver.
    local lamp = nil
    local function clearLamp()
        if lamp and valid(lamp.actor) then pcall(function() lamp.actor:K2_DestroyActor() end) end
        lamp = nil
    end
    local function updateLamp(pawn, controller)
        local world = pawn:GetWorld()
        if not lamp or lamp.world ~= world:GetAddress() or not valid(lamp.actor) then
            clearLamp()
            local class = StaticFindObject("/Script/Engine.SpotLight")
            local eye = controller.PlayerCameraManager:GetCameraLocation()
            local transform = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = eye,
                Scale3D = { X = 1, Y = 1, Z = 1 } }
            local statics = ue.GetGameplayStatics()
            local actor = statics:BeginDeferredActorSpawnFromClass(world, class, transform, 1, nil)
            if not valid(actor) then error("Could not create the infrared lamp.", 0) end
            local light = actor.SpotLightComponent
            pcall(function() light:SetMobility(2) end)
            statics:FinishSpawningActor(actor, transform)
            pcall(function() light:SetInnerConeAngle(14) end)
            pcall(function() light:SetOuterConeAngle(32) end)
            pcall(function() light:SetSourceRadius(4) end)
            pcall(function() light:SetCastShadows(false) end)
            pcall(function() light:SetLightColor({ R = .85, G = 1, B = .85, A = 1 }, true) end)
            lamp = { actor = actor, light = light, world = world:GetAddress() }
            print("[FnafSBTrainer] Night vision infrared lamp created." .. string.char(10))
        end
        local strength = tonumber(menu.Get("vision", "strength")) or 4
        if lamp.strength ~= strength then
            lamp.strength = strength
            pcall(function() lamp.light:SetIntensity(9000 * strength) end)
            pcall(function() lamp.light:SetAttenuationRadius(1500 + 600 * strength) end)
        end
        -- De bundel begint 60 cm voor de camera en schijnt in de kijkrichting: zo verlicht hij de
        -- wereld, maar niet de handen en het wapen vlak voor de camera.
        local camera = controller.PlayerCameraManager
        local eye, rotation = camera:GetCameraLocation(), camera:GetCameraRotation()
        local pitch, yaw = math.rad(rotation.Pitch), math.rad(rotation.Yaw)
        local ahead = 60
        lamp.actor:K2_SetActorLocationAndRotation({ X = eye.X + math.cos(pitch) * math.cos(yaw) * ahead,
            Y = eye.Y + math.cos(pitch) * math.sin(yaw) * ahead, Z = eye.Z + math.sin(pitch) * ahead },
            { Pitch = rotation.Pitch, Yaw = rotation.Yaw, Roll = 0 }, false, {}, false)
    end

    -- Echte nacht: zolang de nachtkijker aan staat gaan alle lampen in de wereld uit (ook in
    -- gebieden die later inladen), behalve die van de speler zelf (zaklamp, blaster, wapenlamp)
    -- en de infraroodlamp. Daarnaast telt gebakken licht (lightmaps) niet mee, via
    -- IndirectLightingIntensity 0 in de nachtkijker-look. Bij normaal of thermisch gaat alles terug.
    local blackout = { saved = {}, nextScan = 0 }
    local lightClasses = { "PointLightComponent", "SpotLightComponent", "RectLightComponent",
        "DirectionalLightComponent", "SkyLightComponent" }
    local function lightsOut() return menu.Get("vision", "lightsOut") ~= false end
    local function playersLight(light, pawnAddress)
        local actor = light:GetOwner()
        if not valid(actor) then return nil end -- sjabloon, geen lamp in de wereld
        for _ = 1, 6 do
            if not valid(actor) then return false end
            if actor:GetAddress() == pawnAddress then return true end
            actor = actor:GetAttachParentActor()
        end
        return false
    end
    local function restoreLights()
        for _, saved in pairs(blackout.saved) do
            if valid(saved.light) then
                pcall(function()
                    if saved.intensity then saved.light:SetIntensity(saved.intensity) end
                    saved.light:SetVisibility(true, false)
                end)
            end
        end
        if next(blackout.saved) then
            local count = 0
            for _ in pairs(blackout.saved) do count = count + 1 end
            print(("[FnafSBTrainer] Lights out: %d light(s) back on\n"):format(count))
        end
        blackout.saved, blackout.nextScan = {}, 0
        _G.FnafSBTrainerBlackout = false
    end
    local function updateBlackout(pawn)
        _G.FnafSBTrainerBlackout = true
        local now = os.clock()
        if now < blackout.nextScan then return end
        blackout.nextScan = now + 1.5
        -- Lampen die de game zelf weer aanzet weer uit; opgeruimde lampen vergeten.
        for key, saved in pairs(blackout.saved) do
            if not valid(saved.light) then
                blackout.saved[key] = nil
            elseif saved.light:IsVisible() then
                pcall(function() saved.light:SetVisibility(false, false) end)
            end
        end
        local pawnAddress = pawn:GetAddress()
        local own = lamp and valid(lamp.light) and lamp.light:GetAddress()
        local added = 0
        for _, class in ipairs(lightClasses) do
            for _, light in ipairs(FindAllOf(class) or {}) do
                pcall(function()
                    local key = light:GetAddress()
                    if blackout.saved[key] or key == own or not light:IsVisible() then return end
                    if playersLight(light, pawnAddress) ~= false then return end
                    local saved = { light = light }
                    if class == "SkyLightComponent" then
                        saved.intensity = light.Intensity
                        light:SetIntensity(0)
                    end
                    light:SetVisibility(false, false)
                    blackout.saved[key] = saved
                    added = added + 1
                end)
            end
        end
        if added > 0 then print(("[FnafSBTrainer] Lights out: %d light(s) off\n"):format(added)) end
    end

    -- In het donker zien animatronics je niet, tot ze heel dichtbij zijn: zolang de echte nacht
    -- aan staat zet de trainer de onzichtbaarheid van de game (debug cloaking) aan, en uit zodra
    -- er een animatronic binnen de ingestelde afstand is. Daarna terug naar de menu-instelling.
    local stealth = { active = false, nextCheck = 0, cloaked = nil, near = nil }
    local function setCloak(value)
        if stealth.cloaked == value then return end
        local ok = pcall(function() cheatManager():SetDebugCloaking(value) end)
        if ok then stealth.cloaked = value end
    end
    local function releaseStealth()
        if not stealth.active then return end
        stealth.active, stealth.cloaked, stealth.near = false, nil, nil
        pcall(function() cheatManager():SetDebugCloaking(menu.Get("player", "cloak") == true) end)
        print("[FnafSBTrainer] Dark stealth off" .. string.char(10))
    end
    local function updateStealth(pawn)
        local now = os.clock()
        if now < stealth.nextCheck then return end
        stealth.nextCheck = now + .2
        if not stealth.active then
            stealth.active = true
            print("[FnafSBTrainer] Dark stealth on" .. string.char(10))
        end
        local reach = (tonumber(menu.Get("vision", "stealthRange")) or 3) * 100
        local here = pawn:K2_GetActorLocation()
        local nearest = math.huge
        eachLoadedAI(pawn, function(actor, kind)
            -- Alleen animatronics, geen schoonmaakrobots; Freddy (7) is je maatje en telt niet mee.
            if kind == nil or kind == 7 then return end
            local at = actor:K2_GetActorLocation()
            local dx, dy, dz = at.X - here.X, at.Y - here.Y, at.Z - here.Z
            nearest = math.min(nearest, math.sqrt(dx * dx + dy * dy + dz * dz))
        end)
        local near = nearest <= reach
        if near ~= stealth.near then
            stealth.near = near
            print(("[FnafSBTrainer] Dark stealth: %s (nearest %.1f m)\n"):format(near and "seen" or "hidden",
                nearest == math.huge and -1 or nearest / 100))
        end
        setCloak(menu.Get("player", "cloak") == true or not near)
    end

    local function restoreAll()
        restoreLights()
        releaseStealth()
        clearVolume()
        clearMask()
        clearLamp()
        pcall(restoreCamera)
        clearOverlay()
        local ok, pawn, controller = pcall(player)
        if ok then pcall(setScreenPercentage, pawn, controller, nil) end
    end

    local function update()
        local ok, pawn, controller = pcall(player)
        if not ok or not gameReady() then clearOverlay(); clearMask(); clearLamp(); return end
        local wanted = mode == "night" and "night" or (hudThemeColors[menu.Get("vision", "palette")] and menu.Get("vision", "palette") or "whiteHot")
        if menu.Get("vision", "themeHud") == false then wanted = "default" end
        hudTheme.name = wanted
        applyCamera(pawn)
        do
            local made, why = pcall(applyVolume, pawn)
            if not made and not warned.volume then
                warned.volume = true
                print("[FnafSBTrainer] Vision volume: " .. tostring(why) .. string.char(10))
            end
        end
        -- Andere camera (bv. een jumpscare)? Dan meteen opnieuw naar lampen zoeken.
        pcall(function()
            local target = controller:GetViewTarget()
            local address = valid(target) and target:GetAddress() or 0
            if blackout.viewTarget ~= address then
                blackout.viewTarget = address
                blackout.nextScan = 0
            end
        end)
        if mode == "night" then
            local lit, reason = pcall(updateLamp, pawn, controller)
            if not lit and not warned.lamp then
                warned.lamp = true
                print("[FnafSBTrainer] Night vision lamp: " .. tostring(reason) .. string.char(10))
            end
        else
            clearLamp()
        end
        if mode == "night" and lightsOut() then
            local done, reason = pcall(updateBlackout, pawn)
            if not done and not warned.blackout then
                warned.blackout = true
                print("[FnafSBTrainer] Lights out: " .. tostring(reason) .. string.char(10))
            end
            if menu.Get("vision", "stealth") ~= false then
                local hidden, why = pcall(updateStealth, pawn)
                if not hidden and not warned.stealth then
                    warned.stealth = true
                    print("[FnafSBTrainer] Dark stealth: " .. tostring(why) .. string.char(10))
                end
            else
                releaseStealth()
            end
        else
            restoreLights()
            releaseStealth()
        end
        if applied.screenMode ~= mode then
            applied.screenMode = mode
            pcall(setScreenPercentage, pawn, controller, mode == "thermal" and 40 or 70)
        end
        if mode == "night" then
            -- Beeldbuis: helderheid en korrel flikkeren een beetje.
            local settings = applied.camera.PostProcessSettings
            setField(settings, "AutoExposureBias", applied.strength + (math.random() - .5) * .3)
            setField(settings, "GrainIntensity", .85 + math.random() * .3)
        end
        if mode == "thermal" then updateThermal(pawn, controller) else clearOverlay() end
        local world = pawn:GetWorld()
        local kind = mode == "thermal" and "thermal" or (menu.Get("vision", "binocular") ~= false and "binocular" or "vignette")
        local palette = menu.Get("vision", "palette") or "whiteHot"
        local bino = menu.Get("vision", "binocular") ~= false
        if not mask or mask.world ~= world:GetAddress() or mask.kind ~= kind or mask.palette ~= palette
            or mask.bino ~= bino or not valid(mask.root) then
            clearMask()
            buildMask(world, kind, palette, bino)
        end
        -- Door de scope kijken: die heeft zijn eigen beeld, dus kokers en info even weg.
        local hide = _G.FnafSBTrainerScopeActive == true
        if mask.hidden ~= hide then
            mask.hidden = hide
            mask.root:SetVisibility(hide and 1 or 3)
        end
        if not hide then pcall(updateInfo, controller) end
    end

    local function setMode(value)
        mode = value or "off"
        if mode == "off" then restoreAll(); hudTheme.name = "default" end
    end

    -- Voor de scope: modus opvragen en zetten (de scope zet zijn eigen nacht-/thermische modus).
    _G.FnafSBTrainerVision = {
        get = function() return mode end,
        set = function(value)
            menu.Set("vision", "mode", value)
            setMode(value)
        end,
    }

    local function tick()
        if mode == "off" then return end
        local ok, reason = pcall(update)
        if not ok then
            restoreAll()
            mode = "off"
            hudTheme.name = "default"
            menu.Set("vision", "mode", "off")
            report("Vision: " .. tostring(reason))
        end
    end

    register("vision", "Night vision and thermal", "Player", {
        { type = "dropdown", id = "mode", label = "Vision mode (N or K cycles)", default = "off", options = {
            { label = "Off", value = "off" }, { label = "Night vision", value = "night" },
            { label = "Thermal (heat through walls)", value = "thermal" },
        }, onChange = setMode },
        row(number("strength", "Night vision strength (1-8)", 4, 1, 8),
            number("range", "Thermal range in meters (5-60)", 30, 5, 60)),
        { type = "dropdown", id = "palette", label = "Thermal colors", default = "whiteHot", options = {
            { label = "White hot (military)", value = "whiteHot" }, { label = "Ironbow (purple to yellow)", value = "ironbow" },
            { label = "Rainbow (blue-green to red)", value = "rainbow" },
        } },
        { type = "checkbox", id = "lightsOut", label = "Real night: all lights out while night vision is on (H)", default = true,
            saveInProfile = true },
        { type = "checkbox", id = "stealth", label = "In the real night animatronics only see you up close", default = true,
            saveInProfile = true },
        number("stealthRange", "Distance at which they still see you (1-10 m)", 3, 1, 10),
        { type = "checkbox", id = "binocular", label = "Binocular mask for night vision and thermal (off: a single view with a soft vignette)", default = true,
            saveInProfile = true },
        { type = "checkbox", id = "themeHud", label = "Color the HUD frames to match (green, white or orange)", default = true,
            saveInProfile = true },
    })

    -- N of K: uit -> nacht -> thermisch -> uit.
    for _, key in ipairs({ Key.N, Key.K }) do
        RegisterKeyBind(key, function()
            ExecuteInGameThread(function()
                local nextMode = ({ off = "night", night = "thermal", thermal = "off" })[mode] or "off"
                menu.Set("vision", "mode", nextMode)
                setMode(nextMode)
            end)
        end)
    end
    -- H: echte nacht (alle lampen uit bij de nachtkijker) aan/uit.
    if Key.H then
        RegisterKeyBind(Key.H, function()
            ExecuteInGameThread(function()
                local on = menu.Get("vision", "lightsOut") == false
                menu.Set("vision", "lightsOut", on)
                report("Real night: " .. (on and "on" or "off"))
            end)
        end)
    end
    _G.FnafSBTrainerVisionTick = tick
    LoopInGameThreadWithDelay(50, tick)
end

-- Rapid fire voor de Fazblaster. Twee lagen:
-- 1. Velden van de blaster die naar een wachttijd klinken (cooldown, delay, recharge, reload)
--    steeds op 0; vlaggen als "kan niet vuren" uit. De kogels blijven vol.
-- 2. Zolang de linkermuisknop ingedrukt is: zelf vuren met een bekende vuurfunctie.
-- Bij de eerste keer gaan alle velden en vuur-functies van de blaster naar het log.
do
    local enabled, dumped, fireName, lastShot, triedNames = false, false, nil, 0, false
    local fireArgs = 0
    -- Alleen echte schotfuncties. PrimaryAction is het opheffen/richten van de blaster (met de
    -- eigen zoom van het spel) en laat het beeld flippen als je het snel herhaalt.
    local fireCandidates = { "FireGun", "Fire", "Shoot", "FireLaser", "FireWeapon" }
    local soundState = { tried = false }
    -- FireGun speelt zelf geen geluid: het schotgeluid van de blaster (Wwise) of anders een
    -- 8-bit schot (gewoon UE-geluid) bij elk schot afspelen.
    local function playShotSound(pawn)
        -- Het geluid kan door de game opgeruimd zijn (bv. na het wisselen van gebied): dan opnieuw
        -- zoeken. Afspelen van een opgeruimd geluid laat de hele game crashen.
        if soundState.play then
            if valid(soundState.object) then pcall(soundState.play, pawn); return end
            soundState.play, soundState.tried = nil, false
        end
        if soundState.tried then return end
        soundState.tried = true
        local event, wave
        for _, sound in ipairs(FindAllOf("AkAudioEvent") or {}) do
            if sound:GetFName():ToString() == "Play_LazerTagGun_Shoot_2D" then event = sound; break end
        end
        for _, sound in ipairs(FindAllOf("SoundWave") or {}) do
            if sound:GetFName():ToString() == "8bit_gunshot_46" then wave = sound; break end
        end
        local tries = {}
        if event then
            tries[#tries + 1] = { "Wwise PostOnActor", function(target) event:PostOnActor(target, {}, 0, false) end, event }
            -- (AkGameplayStatics:PostEvent removed: called from Lua it crashed the game in Wwise)
        end
        if wave then
            tries[#tries + 1] = { "8-bit sound", function(target)
                ue.GetGameplayStatics():PlaySound2D(target, wave, 1.0, 1.0, 0.0, nil, nil, true) end, wave }
        end
        for _, try in ipairs(tries) do
            local ok, reason = pcall(try[2], pawn)
            if ok then
                soundState.play, soundState.object = try[2], try[3]
                print("[FnafSBTrainer] Rapid fire sound: " .. try[1] .. string.char(10))
                return
            end
            print(("[FnafSBTrainer] Rapid fire sound %s failed: %s"):format(try[1], tostring(reason)) .. string.char(10))
        end
    end
    local zeroWords = { "cooldown", "delay", "recharge", "reload", "betweenshot", "firerate", "refire" }
    local numericFields, flagFields = nil, nil

    local function learnFields(gun)
        numericFields, flagFields = {}, {}
        local class = gun:GetClass()
        while valid(class) do
            local className = class:GetFName():ToString()
            if className == "Actor" or className == "Object" then break end
            pcall(function()
                class:ForEachProperty(function(property)
                    local name = property:GetFName():ToString()
                    local lower = name:lower()
                    for _, word in ipairs(zeroWords) do
                        if lower:find(word, 1, true) then
                            local ok, value = pcall(function() return gun[name] end)
                            if ok and type(value) == "number" then numericFields[#numericFields + 1] = name end
                            if ok and type(value) == "boolean" then flagFields[#flagFields + 1] = name end
                            break
                        end
                    end
                end)
                class:ForEachFunction(function(fn)
                    local name = fn:GetFName():ToString()
                    local lower = name:lower()
                    if lower:find("fire", 1, true) or lower:find("shoot", 1, true) or lower:find("shot", 1, true) then
                        print(("[FnafSBTrainer] Rapid fire: function %s.%s\n"):format(className, name))
                    end
                end)
            end)
            class = class:GetSuperStruct()
        end
        print(("[FnafSBTrainer] Rapid fire: zeroing %s; flags %s\n"):format(
            #numericFields > 0 and table.concat(numericFields, ", ") or "none",
            #flagFields > 0 and table.concat(flagFields, ", ") or "none"))
        -- Reserveplan voor het geluid: welke geluiden horen bij de blaster?
        for _, className in ipairs({ "AkAudioEvent", "SoundCue", "SoundWave" }) do
            pcall(function()
                local names = {}
                for _, sound in ipairs(FindAllOf(className) or {}) do
                    local name = sound:GetFName():ToString()
                    local lower = name:lower()
                    if lower:find("laser", 1, true) or lower:find("blast", 1, true) or lower:find("gun", 1, true)
                        or lower:find("shoot", 1, true) or lower:find("zap", 1, true) then
                        names[#names + 1] = name
                    end
                end
                print(("[FnafSBTrainer] Rapid fire sounds (%s): %s"):format(className,
                    #names > 0 and table.concat(names, ", ") or "none") .. string.char(10))
            end)
        end
    end

    local function leftMouseDown(controller)
        local ok, down = pcall(function()
            return controller:IsInputKeyDown({ KeyName = FName("LeftMouseButton") })
                or controller:IsInputKeyDown({ KeyName = FName("Gamepad_RightTrigger") })
        end)
        return ok and down == true
    end

    local function update()
        local ok, pawn, controller = pcall(player)
        if not ok or not gameReady() then return end
        local gun = findBlaster(pawn)
        if not gun then return end
        if not dumped then
            dumped = true
            pcall(dumpObject, "Fazblaster fields", gun)
            learnFields(gun)
        end
        pcall(function()
            if type(gun.TotalShots) == "number" and gun.ShotsLeft < gun.TotalShots then gun.ShotsLeft = gun.TotalShots end
        end)
        for _, name in ipairs(numericFields or {}) do pcall(function() gun[name] = 0 end) end
        -- FireTime = tijdstip van het laatste schot; ShouldFireGun vergelijkt daarmee.
        pcall(function() gun.FireTime = 0 end)
        for _, name in ipairs(flagFields or {}) do
            -- "Kan vuren"-vlaggen aan, "bezig met afkoelen/herladen"-vlaggen uit.
            local lower = name:lower()
            local value = lower:find("can", 1, true) ~= nil
            pcall(function() gun[name] = value end)
        end
        if not leftMouseDown(controller) then return end
        local parent = gun:GetAttachParentActor()
        if not (valid(parent) and parent:GetAddress() == pawn:GetAddress()) then return end
        -- Met de FazCam (of iets anders) in de hand hangt de blaster nog wel aan de speler, maar
        -- verborgen: dan niet schieten, anders klinkt het blastergeluid bij elke foto.
        local hidden = false
        pcall(function() hidden = gun.bHidden == true end)
        if hidden then
            if not soundState.loggedHidden then
                soundState.loggedHidden = true
                print("[FnafSBTrainer] Rapid fire: blaster put away, not firing\n")
            end
            return
        end
        local rate = math.max(1, math.min(20, tonumber(menu.Get("rapidFire", "rate")) or 8))
        local now = os.clock()
        if now - lastShot < 1 / rate then return end
        lastShot = now
        if fireName then
            local shot = pcall(function()
                local fn = gun[fireName]
                if fireArgs == 0 then fn(gun) elseif fireArgs == 1 then fn(gun, true) else fn(gun, true, true) end
            end)
            -- Skins met een eigen geluid (MP5, G17, sniper, kip, borstel): geen 8-bit schot erbovenop.
            local ownSound = menu.Get("blasterSkin", "show") and ({ smg = true, glock = true, sniper = true,
                chicken = true, brush = true })[menu.Get("blasterSkin", "skin") or "off"] == true
            if shot and not ownSound and menu.Get("rapidFire", "sound") ~= false then playShotSound(pawn) end
            return
        end
        if triedNames then return end
        triedNames = true
        -- Het aantal parameters is onbekend: 0, 1 of 2 proberen (de foutmelding noemt het aantal).
        local candidates = {}
        for _, name in ipairs(fireCandidates) do candidates[#candidates + 1] = name end
        for _, name in ipairs(candidates) do
            for args = 0, 2 do
                local found, reason = pcall(function()
                    local fn = gun[name]
                    if type(fn) ~= "function" and type(fn) ~= "userdata" then error("missing") end
                    if args == 0 then fn(gun) elseif args == 1 then fn(gun, true) else fn(gun, true, true) end
                end)
                if found then
                    fireName, fireArgs = name, args
                    print(("[FnafSBTrainer] Rapid fire: fires with %s (%d argument(s))\n"):format(name, args))
                    return
                end
                if not tostring(reason):find("parameters", 1, true) then break end
            end
        end
        print("[FnafSBTrainer] Rapid fire: no known fire function; only the cooldown is removed.\n")
    end

    local function tick()
        if not enabled then return end
        local ok, reason = pcall(update)
        if not ok then
            enabled = false
            menu.Set("rapidFire", "show", false)
            report("Rapid fire: " .. tostring(reason))
        end
    end

    register("rapidFire", "Fazblaster rapid fire", "Equipment", {
        { type = "checkbox", id = "show", label = "Rapid fire: hold the left mouse button or right trigger to keep firing",
            default = false, saveInProfile = true, onChange = function(show) enabled = show end },
        number("rate", "Shots per second (1-20)", 8, 1, 20),
        { type = "checkbox", id = "sound", label = "Shot sound on every shot (machine gun)", default = true,
            saveInProfile = true },
    })
    _G.FnafSBTrainerRapidFireTick = tick
    LoopInGameThreadWithDelay(30, tick)
end

-- Scope voor de Fazblaster: rechtermuisknop ingedrukt met de blaster in de hand = inzoomen
-- (vloeiend), rond kijkergat met kruisdraad, en een tragere muis. Loslaten zet alles terug.
do
    local ui = package.loaded["ModMenu.core.umg"]
    local enabled, overlay, serial, state = false, nil, 0, { amount = 0 }

    local function clearOverlay()
        if overlay and valid(overlay.root) then overlay.root:RemoveFromParent() end
        overlay = nil
    end
    -- Scherp vizier als plaatje (Assets/scope.png, gemaakt met scripts/make-scope.ps1): anti-aliased
    -- kijkergat, lensrand en rood HUD-vizier. Lukt het inladen niet, dan het vizier uit blokjes.
    local function scopeTexture(world) return trainerTexture(world, "scope.png") end

    -- Rond kijkergat (ankers 0-1, 16:9 aangenomen). De stroken volgen de cirkel per hoek, dus
    -- boven en onder (waar de rand het snelst kromt) zijn ze het dunst: geen trapjes. Daarbinnen
    -- een zachte donkere lensrand, dunne zwarte kruisdraden met afstandsstipjes en een rood
    -- verlicht midden met gloed, zoals een echte richtkijker.
    local function buildOverlay(world)
        serial = serial + 1
        local name = "TrainerScope_" .. serial
        local root = ui.Construct("/Script/UMG.UserWidget", world, name)
        local tree = ui.Construct("/Script/UMG.WidgetTree", root, name .. "_Tree")
        root.WidgetTree = tree
        local canvas = ui.Construct("/Script/UMG.CanvasPanel", tree, name .. "_Canvas")
        tree.RootWidget = canvas
        local count, aspect, radius = 0, 9 / 16, .47
        local function rawBox(minimum, maximum, offsets, color)
            count = count + 1
            local border = ui.Construct("/Script/UMG.Border", canvas, name .. "_Part" .. count)
            local slot = canvas:AddChildToCanvas(border)
            slot:SetAnchors({ Minimum = minimum, Maximum = maximum })
            slot:SetOffsets(offsets or { Left = 0, Top = 0, Right = 0, Bottom = 0 })
            border:SetBrushColor(color)
        end
        local function box(x0, x1, y0, y1, color)
            if x1 - x0 < .0002 or y1 - y0 < .0002 then return end
            rawBox({ X = x0, Y = y0 }, { X = x1, Y = y1 }, nil, color)
        end
        local texture = scopeTexture(world)
        if texture then
            local image = ui.Construct("/Script/UMG.Image", canvas, name .. "_Image")
            local imageSlot = canvas:AddChildToCanvas(image)
            imageSlot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } })
            imageSlot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
            image:SetBrushFromTexture(texture, false)
        end
        local wide = radius * aspect
        if not texture then
        local black = rgba(0, 0, 0, 1)
        box(0, 1, 0, .5 - radius, black)
        box(0, 1, .5 + radius, 1, black)
        -- Lensrand: ringen net binnen de rand met afnemende donkerte.
        local rings = { { .0, 1 }, { .012, .55 }, { .026, .3 }, { .045, .14 } }
        local steps = 220
        for step = 0, steps - 1 do
            local a0, a1 = math.pi * step / steps, math.pi * (step + 1) / steps
            local y0, y1 = .5 - radius * math.cos(a0), .5 - radius * math.cos(a1)
            local mid = (a0 + a1) / 2
            local half = radius * math.sin(mid) * aspect
            box(0, .5 - half, y0, y1, black)
            box(.5 + half, 1, y0, y1, black)
            for index = 2, #rings do
                local inner = math.max(0, radius * math.sin(mid) - rings[index][1]) * aspect
                local outer = math.max(0, radius * math.sin(mid) - rings[index - 1][1]) * aspect
                local shade = rgba(0, 0, 0, rings[index][2])
                box(.5 - outer, .5 - inner, y0, y1, shade)
                box(.5 + inner, .5 + outer, y0, y1, shade)
            end
        end
        -- Kruisdraden: dun en zwart, dikker naar de rand, open midden.
        local line, thick = rgba(0, 0, 0, .92), rgba(0, 0, 0, 1)
        local gap = .02
        local function horizontal(x0, x1, height, color)
            rawBox({ X = x0, Y = .5 }, { X = x1, Y = .5 }, { Left = 0, Top = -height / 2, Right = 0, Bottom = height / 2 }, color)
        end
        local function vertical(y0, y1, width, color)
            rawBox({ X = .5, Y = y0 }, { X = .5, Y = y1 }, { Left = -width / 2, Top = 0, Right = width / 2, Bottom = 0 }, color)
        end
        horizontal(.5 - wide, .5 - gap * aspect, 1.5, line)
        horizontal(.5 + gap * aspect, .5 + wide, 1.5, line)
        vertical(.5 - radius, .5 - gap, 1.5, line)
        vertical(.5 + gap, .5 + radius, 1.5, line)
        horizontal(.5 - wide, .5 - wide * .6, 7, thick)
        horizontal(.5 + wide * .6, .5 + wide, 7, thick)
        vertical(.5 - radius, .5 - radius * .6, 7, thick)
        vertical(.5 + radius * .6, .5 + radius, 7, thick)
        -- Afstandsstipjes (mil-dots) op de dunne lijnen.
        for dot = 1, 4 do
            local offset = gap + dot * .06
            for _, sign in ipairs({ -1, 1 }) do
                rawBox({ X = .5 + sign * offset * aspect, Y = .5 }, { X = .5 + sign * offset * aspect, Y = .5 },
                    { Left = -2.5, Top = -2.5, Right = 2.5, Bottom = 2.5 }, thick)
                rawBox({ X = .5, Y = .5 + sign * offset }, { X = .5, Y = .5 + sign * offset },
                    { Left = -2.5, Top = -2.5, Right = 2.5, Bottom = 2.5 }, thick)
            end
        end
        -- Rood verlicht midden: korte rode lijntjes met gloed en een felle stip.
        local red = rgba(1, .08, .06, 1)
        for _, glow in ipairs({ { 9, .12 }, { 5, .25 }, { 2, 1 } }) do
            local size, alpha = glow[1], glow[2]
            local color = rgba(1, .08, .06, alpha)
            rawBox({ X = .5, Y = .5 }, { X = .5, Y = .5 }, { Left = -26 - size, Top = -size / 2, Right = -9 + size, Bottom = size / 2 }, color)
            rawBox({ X = .5, Y = .5 }, { X = .5, Y = .5 }, { Left = 9 - size, Top = -size / 2, Right = 26 + size, Bottom = size / 2 }, color)
            rawBox({ X = .5, Y = .5 }, { X = .5, Y = .5 }, { Left = -size / 2, Top = -26 - size, Right = size / 2, Bottom = -9 + size }, color)
            rawBox({ X = .5, Y = .5 }, { X = .5, Y = .5 }, { Left = -size / 2, Top = 9 - size, Right = size / 2, Bottom = 26 + size }, color)
        end
        for _, glow in ipairs({ { 14, .1 }, { 8, .25 }, { 4, 1 } }) do
            local size = glow[1]
            rawBox({ X = .5, Y = .5 }, { X = .5, Y = .5 }, { Left = -size / 2, Top = -size / 2, Right = size / 2, Bottom = size / 2 },
                glow[2] == 1 and red or rgba(1, .08, .06, glow[2]))
        end
        end
        -- Huidige zoom en modus rechtsonder in het gat.
        local label = ui.Construct("/Script/UMG.TextBlock", canvas, name .. "_Label")
        local labelSlot = canvas:AddChildToCanvas(label)
        labelSlot:SetAnchors({ Minimum = { X = .5 + wide * .45, Y = .5 + radius * .62 }, Maximum = { X = .5 + wide * .45, Y = .5 + radius * .62 } })
        labelSlot:SetSize({ X = 160, Y = 24 })
        ui.StyleText(label, 14, rgba(1, .15, .12, .95))
        root:SetVisibility(3)
        root:AddToViewport(81)
        overlay = { root = root, world = world:GetAddress(), label = label }
    end

    local function rightMouseDown(controller)
        local ok, down = pcall(function()
            return controller:IsInputKeyDown({ KeyName = FName("RightMouseButton") })
                or controller:IsInputKeyDown({ KeyName = FName("Gamepad_LeftTrigger") })
        end)
        return ok and down == true
    end

    local function holding(pawn)
        local gun = findBlaster(pawn)
        if not gun then return false end
        local parent = gun:GetAttachParentActor()
        if not (valid(parent) and parent:GetAddress() == pawn:GetAddress()) then return false end
        local hidden = false
        pcall(function() hidden = gun.bHidden end)
        return not hidden
    end

    -- SetFOV is niet aanroepbaar; LockedFOV (cameramanager) en SetFieldOfView (camera van het
    -- personage) wel. Beide worden gezet en bij loslaten teruggezet.
    local function cameraComponentOf(pawn)
        for _, component in ipairs(FindAllOf("CameraComponent") or {}) do
            local ok, owner = pcall(function() return component:GetOwner() end)
            if ok and valid(owner) and owner:GetAddress() == pawn:GetAddress() then return component end
        end
    end
    -- Zoomen via de camera van het personage (LockedFOV negeert dit spel). Alleen als die er niet
    -- is: LockedFOV als reserve.
    local function setFov(controller, fov)
        -- Gregory heeft een eigen doel-beeldhoek (TargetFOV) waar de camera elke frame naartoe
        -- schuift; de game zet die op WalkingFOV of RunningFOV. Die drie op de zoom zetten = de game
        -- zoomt zelf, zonder schudden. Alleen zonder die velden: de oude manier.
        local pawn = state.pawn
        if pawn and valid(pawn) and state.pawnFov ~= false then
            if state.pawnFov == nil then
                local saved = {}
                for _, key in ipairs({ "TargetFOV", "WalkingFOV", "RunningFOV", "FOV_Interp_Speed" }) do
                    local ok, value = pcall(function() return pawn[key] end)
                    if ok and type(value) == "number" then saved[key] = value end
                end
                state.pawnFov = saved.TargetFOV and saved or false
            end
            if state.pawnFov then
                for _, key in ipairs({ "TargetFOV", "WalkingFOV", "RunningFOV" }) do
                    if state.pawnFov[key] then pcall(function() pawn[key] = fov end) end
                end
                if state.pawnFov.FOV_Interp_Speed then pcall(function() pawn.FOV_Interp_Speed = 20 end) end
                return
            end
        end
        -- De game zet de camera elke frame terug naar zijn eigen beeldhoek; door ook DefaultFOV
        -- (het doel waar de game naartoe rekent) te zetten, trekken spel en trainer dezelfde kant op.
        local camera = controller.PlayerCameraManager
        if state.defaultFov == nil then
            local ok, value = pcall(function() return camera.DefaultFOV end)
            state.defaultFov = (ok and type(value) == "number") and value or false
        end
        if state.defaultFov then pcall(function() camera.DefaultFOV = fov end) end
        if valid(state.component) then
            pcall(function() state.component:SetFieldOfView(fov) end)
        else
            pcall(function() camera.LockedFOV = fov end)
        end
    end
    local loggedFov = false
    -- Zoom aanpassen tijdens het richten: scrollwiel of D-pad omhoog/omlaag.
    local function justPressed(controller, key)
        local ok, pressed = pcall(function() return controller:WasInputKeyJustPressed({ KeyName = FName(key) }) end)
        return ok and pressed == true
    end
    local function adjustZoom(controller)
        local step = 0
        if justPressed(controller, "MouseScrollUp") or justPressed(controller, "Gamepad_DPad_Up") then step = 1 end
        if justPressed(controller, "MouseScrollDown") or justPressed(controller, "Gamepad_DPad_Down") then step = -1 end
        if step ~= 0 then
            local current = tonumber(menu.Get("blasterScope", "zoom")) or 4
            if current + step > 10 or (step < 0 and current > 10) then step = step * 2 end
            local zoom = math.max(2, math.min(20, current + step))
            menu.Set("blasterScope", "zoom", zoom)
        end
    end
    -- De blaster heeft een eigen zoom op de rechtermuisknop (UseFOV); die vecht met de scope.
    local function gameZoom(pawn, on)
        local gun = findBlaster(pawn)
        if not gun then return end
        pcall(function() gun:SetBlasterUseFOV(on) end)
        pcall(function() gun.UseFOV = on end)
    end

    local function release(controller)
        if state.previousVision ~= nil and _G.FnafSBTrainerVision then
            pcall(_G.FnafSBTrainerVision.set, state.previousVision)
        end
        if overlay and overlay.shown and valid(overlay.root) then overlay.root:SetVisibility(1); overlay.shown = false end
        _G.FnafSBTrainerScopeActive = false
        _G.FnafSBTrainerAimAmount = 0
        if state.pawnFov and state.pawn and valid(state.pawn) then
            for key, value in pairs(state.pawnFov) do pcall(function() state.pawn[key] = value end) end
        end
        if state.defaultFov and controller then
            pcall(function() controller.PlayerCameraManager.DefaultFOV = state.defaultFov end)
        end
        if state.gameZoomOff then
            local ok, pawn = pcall(player)
            if ok then gameZoom(pawn, true) end
        end
        if state.locked and controller then
            pcall(function() controller.PlayerCameraManager.LockedFOV = 0 end)
            if valid(state.component) and type(state.componentFov) == "number" then
                pcall(function() state.component:SetFieldOfView(state.componentFov) end)
            end
        end
        if state.yawScale and controller then
            pcall(function()
                controller.InputYawScale = state.yawScale
                controller.InputPitchScale = state.pitchScale
            end)
        end
        state = { amount = 0 }
    end

    local function update()
        local ok, pawn, controller = pcall(player)
        if not ok or not gameReady() then
            if ok then release(controller) else release(nil) end
            return
        end
        local camera = controller.PlayerCameraManager
        -- Skin met vizier (G17): over het wapen kijken met een vaste lichte zoom, zonder scope-beeld.
        local irons = _G.FnafSBTrainerIronSights
        local wanted = holding(pawn) and rightMouseDown(controller)
        -- Vloeiend in- en uitzoomen (ongeveer 0,15 s).
        state.amount = math.max(0, math.min(1, state.amount + (wanted and .25 or -.25)))
        _G.FnafSBTrainerScopeActive = state.amount > 0
        _G.FnafSBTrainerAimAmount = state.amount
        if state.amount == 0 then
            if state.locked then release(controller) end
            return
        end
        if not state.baseFov then
            gameZoom(pawn, false)
            state.gameZoomOff = true
            state.baseFov = camera:GetFOVAngle()
            pcall(function()
                local default = camera.DefaultFOV
                if type(default) == "number" and default > 10 then state.baseFov = default end
            end)
            state.pawn = pawn
            state.component = cameraComponentOf(pawn)
            if not loggedFov then
                loggedFov = true
                pcall(dumpObject, "Scope pawn", pawn, "fov")
                pcall(dumpObject, "Scope camera", camera, "fov")
            end
            if valid(state.component) then
                pcall(function() state.componentFov = state.component.FieldOfView end)
                if type(state.componentFov) == "number" and state.componentFov > 10 then state.baseFov = state.componentFov end
            end
            pcall(function()
                local walking = pawn.WalkingFOV
                if type(walking) == "number" and walking > 10 then state.baseFov = walking end
            end)
            state.yawScale, state.pitchScale = controller.InputYawScale, controller.InputPitchScale
        end
        if wanted and not irons then adjustZoom(controller) end
        local zoom = irons or math.max(2, math.min(20, tonumber(menu.Get("blasterScope", "zoom")) or 4))
        local current = 1 + (zoom - 1) * state.amount
        local half = math.rad(state.baseFov / 2)
        local fov = math.deg(2 * math.atan(math.tan(half) / current))
        setFov(controller, fov)
        state.locked = true
        if menu.Get("blasterScope", "slowMouse") ~= false and type(state.yawScale) == "number" then
            pcall(function()
                controller.InputYawScale = state.yawScale / current
                controller.InputPitchScale = state.pitchScale / current
            end)
        end
        local world = pawn:GetWorld()
        if state.amount >= .5 and not irons then
            if not overlay or overlay.world ~= world:GetAddress() or not valid(overlay.root) then
                clearOverlay()
                buildOverlay(world)
            end
            if not overlay.shown then overlay.root:SetVisibility(3); overlay.shown = true end
            -- Scope-modus wisselen: V, middelste muisknop of D-pad links/rechts.
            local cycle = justPressed(controller, "V") or justPressed(controller, "MiddleMouseButton")
                or justPressed(controller, "Gamepad_DPad_Right") or justPressed(controller, "Gamepad_DPad_Left")
            if cycle then
                local nextMode = ({ off = "night", night = "thermal", thermal = "off" })[menu.Get("blasterScope", "vision") or "off"] or "off"
                menu.Set("blasterScope", "vision", nextMode)
            end
            local vision = _G.FnafSBTrainerVision
            local scopeMode = menu.Get("blasterScope", "vision") or "off"
            if vision then
                if state.previousVision == nil then state.previousVision = vision.get() end
                local target = scopeMode == "off" and state.previousVision or scopeMode
                if vision.get() ~= target then vision.set(target) end
            end
            local text = ("%gx  %s"):format(math.floor(current * 10 + .5) / 10,
                ({ off = "", night = "NIGHT", thermal = "THERMAL" })[scopeMode] or "")
            if overlay.text ~= text then overlay.text = text; ui.SetLabelText(overlay.label, text) end
        elseif overlay and overlay.shown then
            overlay.root:SetVisibility(1)
            overlay.shown = false
        end
    end

    local function tick()
        -- Over het vizier kijken (G17-skin) werkt ook als de scope zelf uit staat.
        if not enabled and not _G.FnafSBTrainerIronSights then
            if state.locked then
                local _, _, controller = pcall(player)
                pcall(release, controller)
            end
            return
        end
        local ok, reason = pcall(update)
        if not ok then
            enabled = false
            local _, _, controller = pcall(player)
            pcall(release, controller)
            menu.Set("blasterScope", "show", false)
            report("Blaster scope: " .. tostring(reason))
        end
    end

    local function setScope(show)
        enabled = show
        if not show then
            local ok, _, controller = pcall(player)
            pcall(release, ok and controller or nil)
            clearOverlay()
        end
    end

    register("blasterScope", "Fazblaster scope", "Equipment", {
        { type = "checkbox", id = "show", label = "Scope: hold the right mouse button or left trigger with the Fazblaster to zoom in",
            default = false, saveInProfile = true, onChange = setScope },
        { type = "dropdown", id = "vision", label = "Scope view (V, middle mouse button or D-pad left/right while aiming)",
            default = "off", options = {
                { label = "Normal", value = "off" }, { label = "Night vision", value = "night" },
                { label = "Thermal", value = "thermal" },
            } },
        row(number("zoom", "Zoom (2-20x, scroll wheel or D-pad while aiming)", 4, 2, 20),
            { type = "checkbox", id = "slowMouse", label = "Slower mouse while zoomed", default = true,
                saveInProfile = true }),
    })
    _G.FnafSBTrainerScopeTick = tick
    LoopInGameThreadWithDelay(30, tick)
end

-- Fazblaster-skins: de blaster wordt verborgen en vervangen door een knutselmodel uit de
-- basisvormen van de engine (bol, blok, cilinder, kegel), vastgemaakt aan de blaster zodat het
-- meebeweegt. Schieten blijft gewoon werken; per skin een eigen animatie bij het schieten.
-- Maten: posities in cm (X vooruit, Y rechts, Z omhoog), schaal in meters (vorm = 1 m).
do
    local enabled = false
    local model = nil -- { skin, gun, world, parts = { { actor, comp, def } }, key }
    local hiddenMeshes, hiddenShadows = {}, {}
    local firing, squeeze, loggedSounds = false, 0, false

    local function color(r, g, b) return { r, g, b } end
    local yellow, orange, red, black = color(1, .82, .08), color(1, .45, .05), color(.9, .05, .04), color(.02, .02, .025)
    local function part(shape, x, y, z, sx, sy, sz, rgb, pitch, yaw, roll, tag)
        return { shape = shape, x = x, y = y, z = z, sx = sx, sy = sy, sz = sz, rgb = rgb,
            pitch = pitch or 0, yaw = yaw or 0, roll = roll or 0, tag = tag }
    end

    -- Modellen naar de voorbeeldfoto's van de gebruiker. Ronde dingen die rond een as staan
    -- (borstelharen, snorharen) gaan door het midden, zodat de draairichting niet uitmaakt.
    local white, pink, fang = color(.97, .97, .95), color(.85, .32, .42), color(1, 1, .96)
    local brushHead = {}
    for row, x in ipairs({ 25, 27, 29, 31, 33, 35, 37 }) do
        local length = ({ .075, .085, .09, .09, .085, .07, .045 })[row]
        for spoke = 0, 5 do
            brushHead[#brushHead + 1] = part("Cylinder", x, 0, 0, .007, .007, length, white, 0, 0,
                spoke * 30 + (row % 2) * 15, "head")
        end
    end
    local gunMetal, gunGrip = color(.035, .035, .04), color(.07, .07, .075)
    local skins = {
        chicken = {
            part("Sphere", 4, 0, 0, .26, .1, .11, yellow, 0, 0, 0, "body"),
            part("Sphere", 4, -5.2, 1.5, .12, .02, .06, yellow, -10), part("Sphere", 4, 5.2, 1.5, .12, .02, .06, yellow, -10),
            part("Sphere", -9, 0, 3, .05, .03, .05, yellow, 30),
            part("Cylinder", 21, 0, 1, .045, .045, .15, yellow, 86),
            part("Cylinder", 24, 0, 1.2, .053, .053, .012, red, 86),
            part("Sphere", 31, 0, 1.8, .085, .065, .075, yellow, 0, 0, 0, "head"),
            part("Cylinder", 35.2, 0, 1.6, .056, .056, .012, orange, 90, 0, 0, "mouth"),
            part("Cylinder", 35.6, 0, 1.6, .038, .038, .01, color(.55, .06, .04), 90, 0, 0, "mouth"),
            part("Sphere", 31.5, -2.6, 5.2, .026, .026, .026, white), part("Sphere", 31.5, 2.6, 5.2, .026, .026, .026, white),
            part("Sphere", 32.7, -2.7, 5.4, .012, .012, .012, black), part("Sphere", 32.7, 2.7, 5.4, .012, .012, .012, black),
            part("Sphere", 28.5, 0, 5.8, .03, .012, .035, red), part("Sphere", 31, 0, 6.6, .03, .012, .04, red),
            part("Sphere", 33.3, 0, 6, .026, .012, .032, red),
            part("Sphere", 34, 0, -2.4, .02, .012, .03, red),
            part("Cylinder", -12, -2.5, -3.5, .012, .012, .1, red, 60), part("Cylinder", -12, 2.5, -3.5, .012, .012, .1, red, 60),
            part("Cone", -17, -2.5, -6, .035, .03, .02, red, 0, 0, 180), part("Cone", -17, 2.5, -6, .035, .03, .02, red, 0, 0, 180),
        },
        brush = (function()
            local list = {
                part("Cylinder", 3, 0, 0, .024, .024, .34, color(.82, .86, .88), 90),
                part("Sphere", -14, 0, 0, .028, .028, .028, color(.82, .86, .88)),
                part("Cylinder", 6, 0, 0, .032, .032, .012, color(.7, .75, .78), 90),
                part("Cylinder", 21, 0, 0, .03, .03, .02, color(.7, .75, .78), 90),
                part("Cylinder", 30.5, 0, 0, .022, .022, .14, color(.75, .78, .8), 90),
            }
            for x = -12, -4, 2 do list[#list + 1] = part("Cylinder", x, 0, 0, .029, .029, .008, color(.7, .75, .78), 90) end
            for _, bristle in ipairs(brushHead) do list[#list + 1] = bristle end
            return list
        end)(),
        cat = {
            part("Sphere", 4, 0, 1, .26, .11, .11, black, -6, 0, 0, "body"),
            part("Sphere", 15, 0, 2, .1, .1, .1, black),
            part("Sphere", 24, 0, 4.5, .1, .11, .09, black),
            part("Sphere", 29, 0, 3, .05, .065, .045, black),
            part("Cone", 22.5, -3.5, 9.5, .045, .025, .06, black, 0, 0, -18), part("Cone", 22.5, 3.5, 9.5, .045, .025, .06, black, 0, 0, 18),
            part("Cone", 23, -3.4, 9.3, .025, .01, .04, pink, 0, 0, -18), part("Cone", 23, 3.4, 9.3, .025, .01, .04, pink, 0, 0, 18),
            part("Sphere", 28.3, -2.5, 6, .012, .026, .015, color(.85, .8, .15), 0, 0, -18),
            part("Sphere", 28.3, 2.5, 6, .012, .026, .015, color(.85, .8, .15), 0, 0, 18),
            part("Sphere", 28.9, -2.5, 6, .004, .005, .013, black), part("Sphere", 28.9, 2.5, 6, .004, .005, .013, black),
            part("Sphere", 31.6, 0, 4.3, .012, .015, .009, color(.15, .1, .1)),
            part("Sphere", 31, 0, 1.2, .03, .04, .026, color(.6, .1, .15), 0, 0, 0, "mouth"),
            part("Sphere", 31.4, 0, .8, .02, .026, .012, pink, 0, 0, 0, "mouth"),
            part("Cone", 32, -1.4, 1.6, .007, .007, .016, fang, 180), part("Cone", 32, 1.4, 1.6, .007, .007, .016, fang, 180),
            part("Cone", 31.8, -1.2, -.2, .005, .005, .01, fang), part("Cone", 31.8, 1.2, -.2, .005, .005, .01, fang),
            part("Cylinder", 30.5, 0, 3, .0015, .0015, .16, color(.85, .85, .85), 0, 8, 90),
            part("Cylinder", 30.5, 0, 2.4, .0015, .0015, .15, color(.85, .85, .85), 0, -8, 90),
            part("Cylinder", -14, 0, 6, .02, .02, .22, black, 35, 0, 0, "tail"),
            part("Cylinder", 14, -3, -5.5, .03, .03, .09, black), part("Cylinder", 14, 3, -5.5, .03, .03, .09, black),
            part("Cylinder", -5, -3, -5.5, .03, .03, .09, black), part("Cylinder", -5, 3, -5.5, .03, .03, .09, black),
        },
        smg = {
            part("Cube", 0, 0, 0, .3, .045, .06, gunMetal, 0, 0, 0, "recoil"),
            part("Cube", 1, 0, 3.4, .2, .022, .008, gunGrip, 0, 0, 0, "recoil"),
            part("Cylinder", 17, 0, 2.6, .02, .02, .2, gunMetal, 90, 0, 0, "recoil"),
            part("Cube", 19, 0, -.5, .14, .052, .055, gunGrip, 0, 0, 0, "recoil"),
            part("Cylinder", 30, 0, 1, .016, .016, .08, gunMetal, 90, 0, 0, "recoil"),
            part("Cube", 25.5, 0, 4.5, .015, .025, .035, gunMetal, 0, 0, 0, "recoil"),
            part("Cylinder", -11, 0, 4.6, .03, .03, .032, gunMetal, 0, 0, 90, "recoil"),
            part("Cube", 7, 0, -4.5, .045, .035, .04, gunMetal, 0, 0, 0, "recoil"),
            part("Cube", 8, 0, -10, .035, .024, .1, gunMetal, 12, 0, 0, "recoil"),
            part("Cube", 10.5, 0, -17, .032, .023, .07, gunMetal, 28, 0, 0, "recoil"),
            part("Cube", -5, 0, -8, .035, .032, .1, gunGrip, -15, 0, 0, "recoil"),
            part("Cube", 1, 0, -6.2, .07, .012, .008, gunMetal, 0, 0, 0, "recoil"),
            part("Cube", 1.5, 0, -4, .008, .008, .025, gunMetal, 10, 0, 0, "recoil"),
            part("Cylinder", 18, 0, -7, .024, .024, .075, gunGrip, 0, 0, 0, "recoil"),
            part("Cube", -22, 0, -1.5, .16, .036, .06, gunGrip, -4, 0, 0, "recoil"),
            part("Cube", -30, 0, -3, .022, .042, .11, gunGrip, 0, 0, 0, "recoil"),
            part("Cube", -4, -2.35, 1, .012, .002, .012, red, 0, 0, 0, "recoil"),
            part("Cube", -4, 2.35, 1, .012, .002, .012, red, 0, 0, 0, "recoil"),
        },
        -- Zware sniper (reservemodel als het modelpakket ontbreekt): lange loop met demper,
        -- kijker op de kast, kolf, greep en magazijn.
        sniper = {
            part("Cube", 2, 0, 0, .34, .05, .07, gunMetal, 0, 0, 0, "recoil"),
            part("Cylinder", 40, 0, 1.5, .022, .022, .46, gunMetal, 90, 0, 0, "recoil"),
            part("Cylinder", 68, 0, 1.5, .034, .034, .13, gunGrip, 90, 0, 0, "recoil"),
            part("Cylinder", 2, 0, 8, .028, .028, .34, gunGrip, 90, 0, 0, "recoil"),
            part("Cylinder", 17, 0, 8, .04, .04, .05, gunGrip, 90, 0, 0, "recoil"),
            part("Cube", -4, 0, 5, .02, .02, .05, gunMetal, 0, 0, 0, "recoil"),
            part("Cube", 8, 0, 5, .02, .02, .05, gunMetal, 0, 0, 0, "recoil"),
            part("Cube", -30, 0, -1.5, .28, .04, .09, gunGrip, -4, 0, 0, "recoil"),
            part("Cube", -10, 0, -8, .035, .032, .1, gunGrip, -15, 0, 0, "recoil"),
            part("Cube", 6, 0, -6, .06, .03, .07, gunMetal, 0, 0, 0, "recoil"),
            part("Cube", 0, 0, -5, .06, .012, .008, gunMetal, 0, 0, 0, "recoil"),
        },
        roll = {
            part("Cylinder", 8, 0, 0, .08, .075, .22, color(.8, .48, .17), 90, 0, 0, "body"),
            part("Sphere", -3, 0, 0, .07, .08, .075, color(.78, .46, .16)),
            part("Sphere", 8, 0, 1.6, .25, .066, .05, color(.66, .34, .09)),
            part("Sphere", 6, 0, 3, .14, .04, .022, color(.86, .56, .24)),
            part("Sphere", 8, 0, -2.2, .23, .072, .035, color(.9, .7, .42)),
            part("Cylinder", 19.1, 0, 0, .074, .07, .006, color(.95, .86, .66), 90),
            part("Cylinder", 19.3, 0, -.2, .042, .042, .006, color(.66, .5, .42), 90),
            part("Sphere", 19.35, .6, -.4, .012, .012, .004, color(.55, .38, .3), 90),
        },
    }
    skins.glock = {
        part("Cube", 4, 0, 2.2, .2, .025, .031, gunMetal, 0, 0, 0, "slide"),
        part("Cube", 5, 0, .2, .16, .023, .016, gunGrip, 0, 0, 0, "recoil"),
        part("Cube", -3, 0, -5, .04, .03, .11, gunGrip, -19, 0, 0, "recoil"),
        part("Cube", 2, 0, -2.6, .05, .008, .008, gunGrip, 0, 0, 0, "recoil"),
    }
    local order = { "off", "chicken", "brush", "cat", "sniper", "roll", "smg", "glock" }

    -- Echte 3D-modellen: de vormen worden hier uitgerekend (gladde buizen langs een kromme lijn,
    -- afgeronde blokken, ringen, honderden borstelharen) en als ProceduralMeshComponent getekend.
    -- Lukt dat niet in deze game, dan valt de skin terug op de basisvormen hierboven.
    -- Alles in een eigen functie, zodat de 200-locals-grens van het hoofdbestand niet in zicht komt.
    local procSkins = (function()
        local sin, cos, sqrt, abs, pi, max, min, floor = math.sin, math.cos, math.sqrt, math.abs, math.pi, math.max, math.min, math.floor
        local function spow(a, e) if a < 0 then return -((-a) ^ e) end return a ^ e end
        local function norm(x, y, z)
            local l = sqrt(x * x + y * y + z * z)
            if l < 1e-9 then return 0, 0, 0 end
            return x / l, y / l, z / l
        end
        local function cross(ax, ay, az, bx, by, bz) return ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx end
        local function rotator(rot)
            if not rot then return nil end
            local P, Y, R = math.rad(rot[1] or 0), math.rad(rot[2] or 0), math.rad(rot[3] or 0)
            local CP, SP, CY, SY, CR, SR = cos(P), sin(P), cos(Y), sin(Y), cos(R), sin(R)
            local X = { CP * CY, CP * SY, SP }
            local Yv = { SR * SP * CY - CR * SY, SR * SP * SY + CR * CY, -SR * CP }
            local Z = { -(CR * SP * CY + SR * SY), CY * SR - CR * SP * SY, CR * CP }
            return function(x, y, z)
                return x * X[1] + y * Yv[1] + z * Z[1], x * X[2] + y * Yv[2] + z * Z[2], x * X[3] + y * Yv[3] + z * Z[3]
            end
        end
        local seed = 12345
        local function rnd() seed = (seed * 1103515245 + 12345) % 2147483648; return seed / 2147483648 end

        local function new() return { sections = {}, order = {} } end
        local function section(m, rgb)
            local key = ("%.3f,%.3f,%.3f"):format(rgb[1], rgb[2], rgb[3])
            local s = m.sections[key]
            if not s then
                s = { rgb = rgb, v = {}, n = {}, t = {} }
                m.sections[key] = s
                m.order[#m.order + 1] = s
            end
            return s
        end
        -- Rooster-oppervlak F(u,v) met u,v in 0..1; normalen numeriek, naar buiten gericht
        -- (weg van het middelpunt H). Driehoeken in beide draairichtingen: altijd zichtbaar.
        local function grid(m, rgb, nu, nv, F, H)
            local P, N, e = {}, {}, 1e-3
            for i = 0, nu do
                local u = i / nu
                P[i], N[i] = {}, {}
                for j = 0, nv do
                    local v = j / nv
                    local x, y, z = F(u, v)
                    local ax, ay, az = F(min(1, u + e), v)
                    local bx, by, bz = F(max(0, u - e), v)
                    local cx, cy, cz = F(u, v + e)
                    local dx, dy, dz = F(u, v - e)
                    local nx, ny, nz = norm(cross(ax - bx, ay - by, az - bz, cx - dx, cy - dy, cz - dz))
                    local hx, hy, hz = H(u, v)
                    local ox, oy, oz = x - hx, y - hy, z - hz
                    if nx == 0 and ny == 0 and nz == 0 then
                        nx, ny, nz = norm(ox, oy, oz)
                    elseif nx * ox + ny * oy + nz * oz < 0 then
                        nx, ny, nz = -nx, -ny, -nz
                    end
                    P[i][j], N[i][j] = { x, y, z }, { nx, ny, nz }
                end
            end
            local cache = {}
            local function index(s, i, j)
                local c = cache[s]
                if not c then c = {}; cache[s] = c end
                local k = i * (nv + 1) + j
                if not c[k] then
                    local p, n = P[i][j], N[i][j]
                    local at = #s.v
                    s.v[at + 1] = { X = p[1], Y = p[2], Z = p[3] }
                    s.n[at + 1] = { X = n[1], Y = n[2], Z = n[3] }
                    c[k] = at
                end
                return c[k]
            end
            for i = 0, nu - 1 do
                for j = 0, nv - 1 do
                    local s = section(m, type(rgb) == "function" and rgb((i + .5) / nu, (j + .5) / nv) or rgb)
                    local a, b, c, d = index(s, i, j), index(s, i + 1, j), index(s, i + 1, j + 1), index(s, i, j + 1)
                    local t, k = s.t, #s.t
                    t[k + 1], t[k + 2], t[k + 3], t[k + 4], t[k + 5], t[k + 6] = a, b, c, a, c, d
                    t[k + 7], t[k + 8], t[k + 9], t[k + 10], t[k + 11], t[k + 12] = a, c, b, a, d, c
                end
            end
        end
        -- (Super)ellipsoide: e1/e2 kleiner dan 1 maakt het hoekiger (afgerond blok).
        local function blob(m, rgb, cx, cy, cz, rx, ry, rz, rot, e1, e2, nu, nv)
            e1, e2 = e1 or 1, e2 or 1
            local R = rotator(rot)
            grid(m, rgb, nu or 12, nv or 18, function(u, v)
                local a, b = -pi / 2 + u * pi, -pi + v * 2 * pi
                local ca, sa = spow(cos(a), e1), spow(sin(a), e1)
                local x, y, z = rx * ca * spow(cos(b), e2), ry * ca * spow(sin(b), e2), rz * sa
                if R then x, y, z = R(x, y, z) end
                return cx + x, cy + y, cz + z
            end, function() return cx, cy, cz end)
        end
        -- Ring rond de X-as (of gedraaid met rot).
        local function torus(m, rgb, cx, cy, cz, R0, r, rot, nu, nv)
            local R = rotator(rot)
            local function place(x, y, z)
                if R then x, y, z = R(x, y, z) end
                return cx + x, cy + y, cz + z
            end
            grid(m, rgb, nu or 24, nv or 10, function(u, v)
                local a, b = u * 2 * pi, v * 2 * pi
                local dy, dz = cos(a), sin(a)
                return place(r * sin(b), dy * (R0 + r * cos(b)), dz * (R0 + r * cos(b)))
            end, function(u) local a = u * 2 * pi; return place(0, cos(a) * R0, sin(a) * R0) end)
        end
        -- Buis langs punten { x, y, z, ry, rz }; ref bepaalt waar 'rz' naar wijst.
        local function tube(m, rgb, pts, opts)
            opts = opts or {}
            local n = #pts
            local ref = opts.ref or { 0, 0, 1 }
            local frames = {}
            for k = 1, n do
                local a, b = pts[max(1, k - 1)], pts[min(n, k + 1)]
                local tx, ty, tz = norm(b[1] - a[1], b[2] - a[2], b[3] - a[3])
                local d = ref[1] * tx + ref[2] * ty + ref[3] * tz
                local ux, uy, uz = norm(ref[1] - tx * d, ref[2] - ty * d, ref[3] - tz * d)
                if ux == 0 and uy == 0 and uz == 0 then ux, uy, uz = norm(cross(tx, ty, tz, 0, 1, 0)) end
                local sx, sy, sz = cross(ux, uy, uz, tx, ty, tz)
                frames[k] = { sx, sy, sz, ux, uy, uz }
            end
            local e = opts.e or 1
            local function at(u)
                local f = u * (n - 1)
                local k = min(n - 2, floor(f))
                local w = f - k
                local A, B, FA, FB = pts[k + 1], pts[k + 2], frames[k + 1], frames[k + 2]
                local r, fr = {}, {}
                for q = 1, 5 do r[q] = A[q] + (B[q] - A[q]) * w end
                for q = 1, 6 do fr[q] = FA[q] + (FB[q] - FA[q]) * w end
                fr[1], fr[2], fr[3] = norm(fr[1], fr[2], fr[3])
                fr[4], fr[5], fr[6] = norm(fr[4], fr[5], fr[6])
                return r, fr
            end
            grid(m, rgb, opts.nu or max(1, (n - 1)), opts.nv or 16, function(u, v)
                local r, f = at(u)
                local b = v * 2 * pi
                local c, s = spow(cos(b), e), spow(sin(b), e)
                local scale = opts.bump and opts.bump(u, v) or 1
                local ry, rz = max(0, r[4]) * scale, max(0, r[5]) * scale
                return r[1] + f[1] * ry * c + f[4] * rz * s, r[2] + f[2] * ry * c + f[5] * rz * s,
                    r[3] + f[3] * ry * c + f[6] * rz * s
            end, function(u) local r = at(u); return r[1], r[2], r[3] end)
        end
        -- Catmull-Rom: van een paar steunpunten een vloeiende lijn maken.
        local function smooth(pts, steps)
            local out, n = {}, #pts
            for k = 1, n - 1 do
                local p0, p1, p2, p3 = pts[max(1, k - 1)], pts[k], pts[k + 1], pts[min(n, k + 2)]
                for s = 0, steps - 1 do
                    local t = s / steps
                    local t2, t3, q = t * t, t * t * t, {}
                    for c = 1, #p1 do
                        q[c] = .5 * (2 * p1[c] + (-p0[c] + p2[c]) * t + (2 * p0[c] - 5 * p1[c] + 4 * p2[c] - p3[c]) * t2
                            + (-p0[c] + 3 * p1[c] - 3 * p2[c] + p3[c]) * t3)
                    end
                    out[#out + 1] = q
                end
            end
            out[#out + 1] = pts[n]
            return out
        end
        local function shift(m, dx, dy, dz)
            for _, s in ipairs(m.order) do
                for _, p in ipairs(s.v) do p.X, p.Y, p.Z = p.X + dx, p.Y + dy, p.Z + dz end
            end
            return m
        end
        local function part(m, tag, px, py, pz)
            px, py, pz = px or 0, py or 0, pz or 0
            shift(m, -px, -py, -pz)
            return { mesh = m, def = { x = px, y = py, z = pz, sx = 1, sy = 1, sz = 1, pitch = 0, yaw = 0, roll = 0, tag = tag } }
        end

        local builders = {}

        function builders.chicken()
            local Y, O, R, D, W, K = { 1, .78, .06 }, { 1, .45, .03 }, { .85, .05, .03 }, { .3, .02, .02 }, { .97, .97, .95 }, { .02, .02, .02 }
            local function bump(u, v) return 1 + .025 * sin(u * 90) * sin(v * 2 * pi * 9) end
            local body = new()
            tube(body, Y, smooth({ { -17, 0, 1.5, .2, .2 }, { -14, 0, 1.8, 2.6, 2.8 }, { -8, 0, .8, 5, 5.4 }, { 0, 0, 0, 5.6, 6 },
                { 7, 0, .6, 5, 5.4 }, { 11, 0, 1.4, 3.6, 3.8 }, { 14, 0, 1.8, 2.2, 2.2 } }, 5), { nu = 60, nv = 24, bump = bump })
            tube(body, Y, smooth({ { -14.5, 0, 2.5, 1.6, 1.6 }, { -17.5, 0, 5, 1, 1 }, { -18.5, 0, 7.5, .15, .15 } }, 4), { nu = 8 })
            blob(body, Y, 3, -5.4, 1.8, 6.5, 1, 3.2, { -12, 0, -8 })
            blob(body, Y, 3, 5.4, 1.8, 6.5, 1, 3.2, { -12, 0, 8 })
            for _, s in ipairs({ -1, 1 }) do
                tube(body, R, { { -7, 2.3 * s, -4.5, .7, .7 }, { -14, 2.4 * s, -5, .6, .6 }, { -20, 2.5 * s, -5.4, .5, .5 } }, { nv = 10 })
                for t = -1, 1 do
                    tube(body, R, { { -20, 2.5 * s, -5.4, .42, .42 }, { -23.5, 2.5 * s + 1.3 * t, -5.8, .32, .32 },
                        { -24.2, 2.5 * s + 1.5 * t, -5.9, .05, .05 } }, { nv = 8 })
                end
            end
            local head = new()
            tube(head, Y, smooth({ { 11, 0, 1.4, 3.3, 3.5 }, { 16, 0, 2.2, 2.4, 2.4 }, { 20, 0, 2.6, 2.1, 2.1 }, { 24, 0, 3, 2.4, 2.5 },
                { 28, 0, 3.6, 3.7, 4.1 }, { 31, 0, 3.9, 4, 4.5 }, { 34, 0, 3.8, 3.5, 3.8 }, { 35, 0, 3.7, 3.2, 3.4 } }, 5),
                { nu = 70, nv = 24, bump = bump })
            blob(head, Y, 35, 0, 3.7, .3, 3.2, 3.4)
            torus(head, R, 21, 0, 2.7, 2.15, .45)
            for _, s in ipairs({ -1, 1 }) do
                blob(head, W, 31.8, 2.5 * s, 7.1, 1.6, 1.5, 1.6)
                blob(head, K, 33.1, 2.75 * s, 7.3, .55, .7, .75)
            end
            blob(head, R, 28.6, 0, 8.6, 1.5, .55, 1.8, { -20, 0, 0 })
            blob(head, R, 30.8, 0, 9.5, 1.6, .55, 2.1)
            blob(head, R, 33, 0, 8.8, 1.4, .55, 1.7, { 20, 0, 0 })
            blob(head, R, 34.2, 0, -.2, 1.1, .8, 1.5)
            local mouth = new()
            torus(mouth, O, 0, 0, 0, 2.6, .85, nil, 28, 12)
            blob(mouth, D, -.3, 0, 0, .35, 2.5, 2.6)
            return { part(body, "squeeze", 2, 0, 0), part(head, nil), shift(mouth, 35.6, 0, 3.7) and part(mouth, "mouth", 35.6, 0, 3.7) }
        end

        function builders.brush()
            local G, GR, B1, B2 = { .84, .88, .9 }, { .7, .75, .78 }, { .97, .97, .95 }, { .84, .86, .86 }
            local m = new()
            local pts = {}
            for step = 0, 99 do
                local x = -15.6 + step * .4
                local r = 1.25 - (x + 15) * .0085
                if x > -14.5 and x < -4.5 then r = r + .16 * max(0, sin((x + 14.5) * pi / 1.2)) ^ 4 end
                r = r + .4 * math.exp(-((x - 6) / .45) ^ 2) + .35 * math.exp(-((x - 21.5) / .6) ^ 2)
                if x < -15 then r = r * sqrt(max(0, (x + 15.6) / .6)) end
                pts[#pts + 1] = { x, 0, 0, r, r }
            end
            tube(m, G, pts, { nu = #pts - 1, nv = 18 })
            tube(m, GR, { { 23.5, 0, 0, .75, .75 }, { 38, 0, 0, .6, .6 }, { 38.4, 0, 0, .05, .05 } }, { nv = 10 })
            seed = 777
            for row = 0, 29 do
                local x = 24.5 + row * .45
                local t = (x - 31) / 6.9
                local envelope = 4.4 * (1 - min(1, abs(t)) ^ 5) ^ .2
                for k = 0, 25 do
                    local a = (k + (row % 2) * .5) / 26 * 2 * pi + (rnd() - .5) * .15
                    local len = envelope * (.94 + rnd() * .1)
                    local ca, sa = cos(a), sin(a)
                    tube(m, k % 3 == 0 and B2 or B1, { { x, ca * .55, sa * .55, .13, .13 }, { x + t * 1.2, ca * len, sa * len, .08, .08 } },
                        { nu = 1, nv = 3 })
                end
            end
            for k = 0, 19 do
                local a, r = k / 20 * 2 * pi, rnd() * 1.6
                tube(m, B1, { { 38, cos(a) * r * .3, sin(a) * r * .3, .12, .12 }, { 39.8, cos(a) * r, sin(a) * r, .07, .07 } }, { nu = 1, nv = 3 })
            end
            return { part(m, "squeeze", 10, 0, 0) }
        end

        function builders.cat()
            local K, P, MO, W, EY, WH = { .025, .025, .03 }, { .85, .35, .45 }, { .5, .06, .1 }, { .97, .97, .93 }, { .78, .74, .08 }, { .82, .82, .82 }
            local function fur(u, v) return 1 + .015 * sin(v * 2 * pi * 23) * sin(u * 130) end
            local body = new()
            tube(body, K, smooth({ { -14.5, 0, 2.5, .3, .3 }, { -13, 0, 2.5, 3.4, 3.6 }, { -9, 0, 3.2, 4.8, 5 }, { -2, 0, 3.6, 5, 5.3 },
                { 5, 0, 3, 4.4, 5 }, { 10, 0, 3.6, 3.6, 4.3 }, { 15, 0, 5.2, 2.8, 3.1 } }, 5), { nu = 60, nv = 24, bump = fur })
            for _, s in ipairs({ -1, 1 }) do
                tube(body, K, smooth({ { 9, 2.4 * s, 1, 1.7, 1.7 }, { 10.5, 2.5 * s, -3, 1.3, 1.3 }, { 11, 2.6 * s, -6.3, 1.1, 1.1 } }, 3), { nv = 12 })
                blob(body, K, 11.8, 2.6 * s, -6.8, 1.6, 1.2, .8)
                blob(body, K, -8, 3 * s, 1.5, 4.2, 2, 4.3)
                tube(body, K, { { -9.5, 3 * s, -1.5, 1.4, 1.4 }, { -8.5, 3 * s, -6.3, 1.1, 1.1 } }, { nv = 12 })
                blob(body, K, -7.6, 3 * s, -6.8, 1.6, 1.2, .8)
            end
            local head = new()
            tube(head, K, smooth({ { 13, 0, 4.6, 2.9, 3.1 }, { 17, 0, 5.6, 4.1, 3.9 }, { 20, 0, 5.7, 4.2, 3.8 }, { 22.5, 0, 5.2, 3.4, 3.1 },
                { 24.5, 0, 4.5, 2.3, 2.2 }, { 25.8, 0, 4.1, 1.3, 1.2 }, { 26.4, 0, 4, .25, .25 } }, 5), { nu = 50, nv = 24, bump = fur })
            tube(head, K, smooth({ { 21, 0, 3, 1.8, 1.1 }, { 24, 0, 2.4, 1.4, .8 }, { 25.6, 0, 2.2, .6, .4 }, { 26, 0, 2.2, .1, .1 } }, 3), { nv = 14 })
            blob(head, { .1, .07, .08 }, 26.2, 0, 4.4, .45, .55, .35)
            for _, s in ipairs({ -1, 1 }) do
                tube(head, K, { { 18.6, 2.7 * s, 8.2, 1.9, .7 }, { 18.3, 3.2 * s, 10.5, 1.1, .45 }, { 18, 3.6 * s, 12.6, .08, .08 } },
                    { ref = { 1, 0, 0 }, nu = 6, nv = 14 })
                tube(head, P, { { 18.95, 2.7 * s, 8.6, 1.3, .25 }, { 18.75, 3.2 * s, 10.4, .7, .2 }, { 18.6, 3.5 * s, 11.8, .05, .05 } },
                    { ref = { 1, 0, 0 }, nu = 6, nv = 12 })
                blob(head, EY, 23.3, 2.2 * s, 6.3, .9, 1.05, .75, { 0, 0, 15 * s })
                blob(head, K, 24.05, 2.2 * s, 6.3, .25, .22, .65, { 0, 0, 15 * s })
                blob(head, W, 24.1, 1.95 * s, 6.6, .12, .12, .12)
                blob(head, K, 25, 1 * s, 3.6, 1.3, 1.2, 1)
                tube(head, W, { { 25.5, 1 * s, 3.4, .28, .28 }, { 25.7, 1 * s, 2.3, .02, .02 } }, { nu = 3, nv = 8 })
                tube(head, W, { { 25.4, .8 * s, 2.1, .2, .2 }, { 25.5, .8 * s, 2.8, .02, .02 } }, { nu = 2, nv = 8 })
                for _, w in ipairs({ { 24.8, 7.5, 4.8 }, { 25, 7.8, 3.6 }, { 25.1, 7, 2.5 } }) do
                    tube(head, WH, { { 25.3, 1.3 * s, 3.7, .06, .06 }, { w[1], w[2] * s, w[3], .02, .02 } }, { nu = 1, nv = 4 })
                end
            end
            local mouth = new()
            blob(mouth, MO, 0, 0, 0, 1.5, 1.4, .9)
            blob(mouth, P, .2, 0, -.45, 1.1, .9, .35)
            local tail = new()
            tube(tail, K, smooth({ { 0, 0, 0, 1.25, 1.25 }, { -4, 0, 1.5, 1.15, 1.15 }, { -7.5, 0, 5, 1.05, 1.05 }, { -8.5, 0, 9.5, .95, .95 },
                { -7, 0, 13, .8, .8 }, { -5.6, 0, 14.2, .15, .15 } }, 4), { nu = 30, nv = 14, bump = fur })
            return { part(body, "squeeze", 0, 0, 2), part(head, nil), part(shift(mouth, 25, 0, 2.9), "mouth", 25, 0, 2.9),
                part(shift(tail, -13, 0, 3.5), "tail", -13, 0, 3.5) }
        end

        function builders.roll()
            local palette = {}
            for k = 0, 5 do
                local t = k / 5
                local function mix(a, b, w) return a + (b - a) * w end
                if t < .5 then
                    local w = t * 2
                    palette[k] = { mix(.93, .84, w), mix(.74, .52, w), mix(.48, .19, w) }
                else
                    local w = (t - .5) * 2
                    palette[k] = { mix(.84, .6, w), mix(.52, .3, w), mix(.19, .07, w) }
                end
            end
            local m = new()
            local pts = {}
            for step = 0, 40 do
                local x = -10.2 + step * .505
                local scale = 1
                if x < -6 then scale = sqrt(max(0, 1 - ((x + 6) / 4.2) ^ 2)) end
                if x > 9.5 then scale = .97 end
                pts[#pts + 1] = { x, 0, .2 * scale, 4.1 * scale, 3.5 * scale }
            end
            tube(m, function(_, v)
                local h = sin(v * 2 * pi)
                return palette[max(0, min(5, floor((h + 1) / 2 * 6)))]
            end, pts, { nu = 40, nv = 30, e = .85, bump = function(u, v) return 1 + .012 * sin(u * 70) * sin(v * 2 * pi * 11) end })
            blob(m, { .96, .88, .7 }, 10, 0, .2, .15, 3.85, 3.3, nil, .8, .8)
            blob(m, { .72, .53, .46 }, 10.12, 0, -.1, .18, 1.9, 1.8)
            seed = 99
            for _ = 1, 12 do
                local a, r = rnd() * 2 * pi, rnd() * 1.5
                blob(m, rnd() < .5 and { .6, .42, .36 } or { .82, .65, .56 }, 10.25, cos(a) * r, -.1 + sin(a) * r, .06, .2, .2, nil, 1, 1, 4, 6)
            end
            for _ = 1, 14 do
                local a, r = rnd() * 2 * pi, 2.3 + rnd() * .9
                blob(m, { .86, .76, .56 }, 10.12, cos(a) * r, .2 + sin(a) * r * .85, .05, .22, .16, nil, 1, 1, 4, 6)
            end
            return { part(m, "squeeze", 0, 0, 0) }
        end

        function builders.smg()
            local M, P, K, R = { .045, .045, .05 }, { .08, .08, .085 }, { .03, .03, .03 }, { .85, .05, .04 }
            local m = new()
            blob(m, M, 0, 0, .5, 14.5, 2.2, 3.1, nil, .45, .25, 14, 24)
            blob(m, M, -15, 0, .5, .8, 2.3, 3.2, nil, .3, .3)
            blob(m, M, 0, 0, 3.9, 10, 1.1, .45, nil, .2, .2)
            for i = 0, 13 do blob(m, M, -8 + i * 1.25, 0, 4.45, .3, 1.1, .18, nil, .3, .2, 6, 10) end
            tube(m, M, { { 8, 0, 2.4, 1, 1 }, { 27, 0, 2.4, .95, .95 } }, { nv = 18 })
            blob(m, M, 27, 0, 2.4, .3, .95, .95)
            tube(m, M, { { 23, -1, 2.6, .3, .3 }, { 23.4, -3.2, 3.1, .25, .25 } }, { nv = 8 })
            blob(m, M, 23.4, -3.4, 3.2, .55, .45, .55)
            blob(m, P, 19, 0, -.2, 6.5, 2.6, 2.6, nil, .5, .35)
            tube(m, M, { { 25, 0, .9, .85, .85 }, { 33, 0, .9, .8, .8 } }, { nv = 18 })
            torus(m, M, 32.2, 0, .9, .95, .3)
            blob(m, K, 33.05, 0, .9, .1, .5, .5)
            torus(m, M, 27.2, 0, 4.5, 1.1, .28)
            blob(m, M, 27.2, 0, 3.4, .5, .9, .9, nil, .3, .3)
            blob(m, M, 27.2, 0, 4.3, .12, .12, .5)
            tube(m, M, { { -11, -1.7, 4.7, 1.4, 1.4 }, { -11, 1.7, 4.7, 1.4, 1.4 } }, { nv = 18 })
            blob(m, M, -11, -1.75, 4.7, 1.4, .2, 1.4)
            blob(m, M, -11, 1.75, 4.7, 1.4, .2, 1.4)
            blob(m, M, -11, 0, 3.6, 1.4, 1.4, .8, nil, .4, .4)
            blob(m, M, 7, 0, -3.4, 2.4, 1.9, 2, nil, .25, .25)
            tube(m, M, smooth({ { 7, 0, -4, 1.8, 1.05 }, { 7.6, 0, -10, 1.8, 1.05 }, { 9.6, 0, -16.5, 1.8, 1.05 }, { 12.6, 0, -22, 1.8, 1.05 } }, 4),
                { ref = { 0, 1, 0 }, e = .3, nv = 20 })
            blob(m, M, 12.7, 0, -22.2, 1.85, 1.1, .25, { 29, 0, 0 }, .3, .3)
            tube(m, P, smooth({ { -3.5, 0, -2.5, 1.9, 1.4 }, { -5, 0, -8, 2, 1.5 }, { -6.6, 0, -12.5, 1.9, 1.45 } }, 4),
                { ref = { 0, 1, 0 }, e = .55, nv = 20 })
            blob(m, P, -6.8, 0, -12.9, 2, 1.5, .5, { -17, 0, 0 }, .5, .5)
            tube(m, M, smooth({ { -1.2, 0, -2.6, .35, .35 }, { -.5, 0, -5.6, .35, .35 }, { 2, 0, -6.3, .35, .35 }, { 4.6, 0, -5.6, .35, .35 },
                { 5.2, 0, -3.5, .35, .35 } }, 4), { nv = 8 })
            tube(m, M, { { 1.6, 0, -2.8, .3, .25 }, { 1.3, 0, -4.3, .28, .22 }, { 1.9, 0, -5.2, .22, .2 } }, { nv = 8 })
            tube(m, P, smooth({ { -14.8, 0, .6, 1.9, 3 }, { -20, 0, -.4, 1.7, 3.2 }, { -26, 0, -1.6, 1.7, 3.9 }, { -31.5, 0, -2.4, 1.9, 4.6 } }, 4),
                { e = .5, nv = 20 })
            blob(m, K, -32.3, 0, -2.4, .8, 2.1, 4.9, nil, .4, .4)
            tube(m, P, { { 19, 0, -2.5, 1.35, 1.35 }, { 19, 0, -10, 1.25, 1.25 } }, { ref = { 1, 0, 0 }, nu = 24, nv = 16,
                bump = function(u) return 1 + .06 * max(0, sin(u * 2 * pi * 6)) end })
            blob(m, P, 19, 0, -10, 1.25, 1.25, .4)
            blob(m, M, -2, -2.35, .8, .7, .25, .7)
            blob(m, R, -.8, -2.3, 1.6, .25, .12, .25)
            return { part(m, "recoil") }
        end

        -- Pistool in Glock-stijl (ca. 20 cm): slede apart, zodat die bij elk schot naar achteren slaat.
        function builders.glock()
            local S, S2, F, K, G = { .07, .07, .075 }, { .045, .045, .05 }, { .03, .03, .032 }, { .01, .01, .01 }, { .2, .2, .21 }
            local slide = new()
            blob(slide, S, 4, 0, 2.2, 10.1, 1.25, 1.55, nil, .18, .1, 14, 28)
            for i = 0, 7 do
                for _, s in ipairs({ -1, 1 }) do blob(slide, S2, -3.6 + i * .45, 1.24 * s, 2.0, .1, .05, 1.1, nil, .3, .3, 4, 8) end
            end
            blob(slide, K, 5.5, .45, 3.68, 1.65, .62, .14, nil, .3, .3)
            blob(slide, G, 5.4, .4, 3.6, 1.5, .55, .18, nil, .3, .3)
            blob(slide, S, 13.2, 0, 3.95, .35, .2, .3, nil, .4, .4)
            for _, s in ipairs({ -1, 1 }) do blob(slide, S, -4.8, .55 * s, 4.05, .4, .4, .38, nil, .4, .4) end
            blob(slide, S, -4.8, 0, 3.85, .4, 1, .2, nil, .4, .4)
            blob(slide, K, 14.15, 0, 2.4, .1, .55, .55)
            torus(slide, G, 14.05, 0, 2.4, .55, .12, nil, 18, 6)
            local frame = new()
            blob(frame, F, 8.5, 0, .2, 5.3, 1.15, .75, nil, .2, .2)
            for i = 0, 2 do blob(frame, K, 9 + i * 1.2, 0, -.5, .25, 1.1, .15, nil, .3, .3, 4, 8) end
            blob(frame, F, 1.5, 0, .3, 6, 1.2, .9, nil, .2, .2)
            tube(frame, F, smooth({ { 4.6, 0, -.3, .32, .55 }, { 5, 0, -2.2, .32, .55 }, { 4.4, 0, -3.2, .32, .55 }, { 1.5, 0, -3.3, .32, .55 },
                { -.6, 0, -2.4, .32, .55 } }, 4), { ref = { 0, 1, 0 }, e = .5, nv = 12 })
            tube(frame, K, { { 1.8, 0, -.4, .22, .3 }, { 1.6, 0, -1.5, .22, .3 }, { 2, 0, -2.4, .18, .25 } }, { ref = { 0, 1, 0 }, nv = 8 })
            tube(frame, F, smooth({ { -1.2, 0, 0, 1.9, 1.4 }, { -2.3, 0, -3.5, 2, 1.5 }, { -3.6, 0, -7, 2.05, 1.5 }, { -4.6, 0, -10, 2, 1.5 } }, 4),
                { ref = { 0, 1, 0 }, e = .55, nv = 22, bump = function(u, v) return 1 + .02 * sin(u * 120) * sin(v * 2 * pi * 20) end })
            blob(frame, F, -3.6, 0, .6, 1.4, 1.1, .6, { -20, 0, 0 })
            blob(frame, F, -4.9, 0, -10.6, 2.3, 1.6, .45, { -19, 0, 0 }, .4, .4)
            blob(frame, G, 3.8, -1.25, .9, .8, .12, .2, nil, .4, .4)
            blob(frame, G, 5.5, -1.2, .5, .3, .1, .3)
            return { part(frame, "recoil"), part(slide, "slide") }
        end

        local cache = {}
        return {
            has = function(skin) return builders[skin] ~= nil end,
            get = function(skin)
                if not cache[skin] then cache[skin] = builders[skin]() end
                return cache[skin]
            end,
        }
    end)()
    local procState = { broken = false, class = nil }
    -- Echte modellen (met texturen) uit FnafSBTrainer_P.pak in Content/Paks/~mods. Staat het pak
    -- er niet, dan valt elke skin terug op het eigen 3D-model hierboven.
    procState.pak = {
        -- Eigen geluiden (ElevenLabs Sound Effects, voor deze trainer gemaakt): piep van de rubberen kip en
        -- doortrekken bij de wc-borstel; het model blijft het eigen 3D-model.
        chicken = { sounds = { "/Game/Mods/FnafSBTrainer/Sounds/S_Squeak_A.S_Squeak_A",
            "/Game/Mods/FnafSBTrainer/Sounds/S_Squeak_B.S_Squeak_B", "/Game/Mods/FnafSBTrainer/Sounds/S_Squeak_C.S_Squeak_C",
            "/Game/Mods/FnafSBTrainer/Sounds/S_Squeak_D.S_Squeak_D" }, volume = 1.6, rate = .28,
            icon = "/Game/Mods/FnafSBTrainer/Icons/T_Icon_Chicken.T_Icon_Chicken" },
        -- Lowpoly Cat Rig van dailyfree3d (CC BY, zie Model-pack-CREDITS.txt) als vast model, effen
        -- zwart. Kop naar +X, poten op Z 0, rug op Z ~23: zo ligt hij net als de eigen kat in de hand.
        cat = { paths = { "/Game/Mods/FnafSBTrainer/SM_Cat/SM_Cat.SM_Cat" }, scale = 1, x = 3, z = -14,
            sounds = { "/Game/Mods/FnafSBTrainer/Sounds/S_Cat_A.S_Cat_A",
            "/Game/Mods/FnafSBTrainer/Sounds/S_Cat_B.S_Cat_B", "/Game/Mods/FnafSBTrainer/Sounds/S_Cat_C.S_Cat_C",
            "/Game/Mods/FnafSBTrainer/Sounds/S_Cat_D.S_Cat_D" }, volume = 1.4, rate = .45 },
        brush = { sounds = { "/Game/Mods/FnafSBTrainer/Sounds/S_Flush.S_Flush" }, volume = 1.4,
            icon = "/Game/Mods/FnafSBTrainer/Icons/T_Icon_Brush.T_Icon_Brush" },
        -- G17 Gen 5 met Olight-lamp (zie Model-pack-CREDITS.txt). Het model is in mm en de loop
        -- wijst naar +Y: -90 graden draaien, schaal 0,16 (ca. 29 cm, groter dan echt zodat hij
        -- goed in beeld is), greep (Y -60, Z 50 in het model) bij de hand.
        glock = { paths = { "/Game/Mods/FnafSBTrainer/SM_G17/g17gen5_nsw_police_force_g17_gen5.g17gen5_nsw_police_force_g17_gen5",
            "/Game/Mods/FnafSBTrainer/SM_G17/g17gen5_nsw_police_force_mag_full.g17gen5_nsw_police_force_mag_full",
            "/Game/Mods/FnafSBTrainer/SM_G17/g17gen5_nsw_police_force_body_low.g17gen5_nsw_police_force_body_low" },
            tag = "recoil", yaw = -90, turn = 7, scale = .16, x = 6.6, z = -13, rate = .15,
            flash = { x = 20.5, z = 3.8, size = 8 },
            -- De Olight van het model (lens op Y 96,5, Z 76 in het model): licht en lensgloed,
            -- aan/uit met L zoals bij de MP5.
            -- Blowback: de slede (materiaalslot g17_gen5_slide van het eerste model) schiet bij elk
            -- schot 3,5 cm extra naar achteren t.o.v. het frame.
            slide = { mesh = 1, slot = "g17_gen5_slide", travel = 3.5 },
            light = { modeled = true, x = 21, z = -.8, d = 4, length = 2, intensity = 120000, inner = 7, outer = 22, range = 6000 },
            -- Over het vizier kijken: achterste vizier op de slede (Y -90, Z 123 in het model),
            -- 16 cm voor het oog en 0,6 cm onder het midden; zoom 1,5x zonder scope-beeld.
            -- x/y al omgerekend voor turn 7 (vizier 14,4 cm achter het draaipunt x 6,6).
            ads = { x = -7.7, y = -1.75, z = 6.7, eye = 16, drop = .6, zoom = 1.5 },
            sounds = { "/Game/Mods/FnafSBTrainer/Sounds/S_Shot9mm_A.S_Shot9mm_A",
                "/Game/Mods/FnafSBTrainer/Sounds/S_Shot9mm_B.S_Shot9mm_B" }, volume = 2.5, impact = true,
            icon = "/Game/Mods/FnafSBTrainer/Icons/T_Icon_G17.T_Icon_G17" },
        -- FN Ballista (zie Model-pack-CREDITS.txt), op toets 7. Model in cm (148 cm met demper),
        -- loop naar -X (in de game getest): 180 graden draaien, schaal 0,55 en de pistoolgreep
        -- (ca. X 35, Z 8 in het model) naar de hand. Schaal 0,7: ca. 104 cm.
        sniper = { path = "/Game/Mods/FnafSBTrainer/SM_Ballista/SM_Ballista.SM_Ballista", tag = "recoil",
            yaw = 180, turn = 7, scale = .7, x = 19.5, z = -13.6, rate = 1, flash = { x = 74, z = 6, size = 22 },
            sounds = { "/Game/Mods/FnafSBTrainer/Sounds/S_Shot9mm_A.S_Shot9mm_A",
                "/Game/Mods/FnafSBTrainer/Sounds/S_Shot9mm_B.S_Shot9mm_B" }, volume = 4, impact = true,
            icon = "/Game/Mods/FnafSBTrainer/Icons/T_Icon_Sniper.T_Icon_Sniper" },
        -- MP5 A2 door Gintoki1234 (CC BY 4.0). Loop wijst naar -Y en is 80 cm lang: 90 graden
        -- draaien, verkleinen en de pistoolgreep naar de hand schuiven.
        smg = { paths = { "/Game/Mods/FnafSBTrainer/SM_MP5/MP5_A2_MP5_A2.MP5_A2_MP5_A2",
            "/Game/Mods/FnafSBTrainer/SM_MP5/MP5_A2_MP5_Mag.MP5_A2_MP5_Mag" }, tag = "recoil", yaw = 90, turn = 7, scale = .75, x = 1.5, y = -1.2, z = -1.2,
            rate = .075, flash = { x = 31.5, y = -1.2, z = 3.4, size = 14 },
            sounds = { "/Game/Mods/FnafSBTrainer/Sounds/S_Shot9mm_B.S_Shot9mm_B",
                "/Game/Mods/FnafSBTrainer/Sounds/S_Shot9mm_A.S_Shot9mm_A" }, volume = 3,
            icon = "/Game/Mods/FnafSBTrainer/Icons/T_Icon_MP5.T_Icon_MP5",
            light = { x = 26.5, z = .6, d = 3.6, length = 9, mount = 2.4, intensity = 160000, inner = 6, outer = 20, range = 7000 }, impact = true,
            -- Over het vizier kijken: achterste vizier (trommel op de kast, Y 10, Z 12 in het model)
            -- na draaien (97 graden) en schalen op X -5,9, Y -2,1, Z 7,8.
            ads = { x = -5.9, y = -2.1, z = 7.8, eye = 14, drop = .8, zoom = 1.5 } },
    }

    local function load(path)
        local object = StaticFindObject(path)
        if valid(object) then return object end
        local ok, loaded = pcall(LoadAsset, path)
        if ok and valid(loaded) then return loaded end
        return nil
    end
    procState.flashPath = "/Game/Mods/FnafSBTrainer/SM_MuzzleFlash/SM_MuzzleFlash.SM_MuzzleFlash"
    procState.invisiblePath = "/Game/Mods/FnafSBTrainer/M_Invisible.M_Invisible"
    -- Schotgeluid van een skin (SoundWave uit het pak): afwisselend de opnames, toonhoogte iets
    -- wisselend, zodat een salvo niet als dezelfde klik klinkt.
    procState.soundAt = 0
    -- Inslag: lijn van de camera door het richtkruis; waar die iets raakt een korte vonkflits
    -- (het mondingsvuur-model, langs de normaal); er blijft niets achter.
    local function rotFrom(v, roll)
        return { Pitch = math.deg(math.atan(v.Z, math.sqrt(v.X * v.X + v.Y * v.Y))),
            Yaw = math.deg(math.atan(v.Y, v.X)), Roll = roll or 0 }
    end
    local function spawnMesh(world, mesh, at, rot, scale, life)
        local statics = ue.GetGameplayStatics()
        local t = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 0, Z = -100000 },
            Scale3D = { X = 1, Y = 1, Z = 1 } }
        local a = statics:BeginDeferredActorSpawnFromClass(world, StaticFindObject("/Script/Engine.StaticMeshActor"), t, 1, nil)
        if not valid(a) then return nil end
        local c = a.StaticMeshComponent
        pcall(function() c:SetMobility(2) end)
        statics:FinishSpawningActor(a, t)
        c:SetStaticMesh(mesh)
        pcall(function() c:SetCollisionEnabled(0) end)
        pcall(function() c:SetCastShadow(false) end)
        a:K2_SetActorLocationAndRotation(at, rot, false, {}, false)
        a:SetActorScale3D(scale)
        a:SetLifeSpan(life)
        return a
    end
    -- Endo's (de robots die alleen bewegen als je niet kijkt) opblazen met een vuurwapen-skin:
    -- de robot in de schotlijn (vóór de eerste muur) verliest zijn AI voorgoed, valt als ragdoll
    -- weg met een duw in de schietrichting, met een vuurbal en een knal. Geen eigen animaties nodig.
    -- Lukt de ragdoll niet (geen physics asset), dan verdwijnt hij in de vuurbal.
    procState.boomPaths = { "/Game/Mods/FnafSBTrainer/Sounds/S_Boom_A.S_Boom_A",
        "/Game/Mods/FnafSBTrainer/Sounds/S_Boom_B.S_Boom_B" }
    -- Endo's (type 5), S.T.A.F.F.-bots (type 9 en alle StaffBot-klassen) en de kleine robotjes die
    -- je alleen nadraaien (ClapBot, CautionBot). Geen animatronics met een eigen verhaal.
    procState.blastClasses = { "endo", "staffbot", "clapbot", "cautionbot" }
    local function isBlastable(actor, kind)
        if kind == 5 or kind == 9 then return true end
        local ok, name = pcall(function() return actor:GetClass():GetFName():ToString():lower() end)
        if not ok then return false end
        for _, part in ipairs(procState.blastClasses) do
            if name:find(part, 1, true) then return true end
        end
        return false
    end
    -- Chica (type 0) geraakt: ze zegt iets (afwisselend de opnames uit het pak), hooguit eens per
    -- 2,5 seconde zodat een salvo niet alles over elkaar heen speelt. Ze ontploft niet.
    procState.chicaPaths = { "/Game/Mods/FnafSBTrainer/Sounds/S_Chica_A.S_Chica_A",
        "/Game/Mods/FnafSBTrainer/Sounds/S_Chica_B.S_Chica_B" }
    procState.chicaAt, procState.chicaNext = 0, 0
    local function isChica(actor, kind)
        if kind == 0 then return true end
        local ok, name = pcall(function() return actor:GetClass():GetFName():ToString():lower() end)
        return ok and name:find("chica", 1, true) ~= nil
    end
    function procState.chicaHit(pawn)
        local now = os.clock()
        if now < procState.chicaNext then return end
        procState.chicaNext = now + 2.5
        procState.chicaAt = procState.chicaAt % #procState.chicaPaths + 1
        local sound = procState.loadPak(procState.chicaPaths[procState.chicaAt])
        if valid(sound) and valid(pawn) then
            ue.GetGameplayStatics():PlaySound2D(pawn, sound, 2.2, 1, 0.0, nil, nil, true)
        end
    end
    -- Gregory zegt soms iets als hij een robot opblaast: 14 eigen regels (GREGORY_KILL_01..14),
    -- ongeveer de helft van de keren, hooguit eens per 6 s, en niet een van de laatste vier opnieuw.
    procState.quipCount, procState.quipNext, procState.quipRecent = 14, 0, {}
    function procState.gregoryQuip(pawn)
        if menu.Get("customVoices", "on") == false or menu.Get("customVoices", "killQuips") == false then return end
        local now = os.clock()
        if now < procState.quipNext or math.random() > .55 then return end
        local pick
        for _ = 1, 20 do
            pick = math.random(procState.quipCount)
            local fresh = true
            for _, used in ipairs(procState.quipRecent) do if used == pick then fresh = false end end
            if fresh then break end
        end
        table.insert(procState.quipRecent, pick)
        if #procState.quipRecent > 4 then table.remove(procState.quipRecent, 1) end
        procState.quipNext = now + 6
        local id = ("GREGORY_KILL_%02d"):format(pick)
        -- Na de knal (0,6 s), zodat hij er niet doorheen praat.
        procState.later(.6, function()
            local sound = procState.loadPak(("/Game/Mods/FnafSBTrainer/VO/%s.%s"):format(id, id))
            if not valid(sound) or not valid(pawn) then return end
            local volume = (tonumber(menu.Get("customVoices", "volume")) or 100) / 100
            ue.GetGameplayStatics():PlaySound2D(pawn, sound, volume * 1.3, 1, 0.0, nil, nil, true)
        end)
    end
    function procState.shootRobot(world, pawn, eye, dir, reach)
        local best, bestT
        eachLoadedAI(pawn, function(actor, kind)
            local chica = isChica(actor, kind)
            if not chica and not isBlastable(actor, kind) then return end
            local at = actor:K2_GetActorLocation()
            local rx, ry, rz = at.X - eye.X, at.Y - eye.Y, at.Z - eye.Z
            local t = rx * dir.X + ry * dir.Y + rz * dir.Z
            if t <= 0 or t > reach + 80 then return end
            -- Afstand van de schotlijn tot de robot: zijwaarts binnen de romp, in hoogte van voeten tot kop.
            local px, py, pz = rx - dir.X * t, ry - dir.Y * t, rz - dir.Z * t
            if math.sqrt(px * px + py * py) > 55 or pz < -110 or pz > 100 then return end
            if not bestT or t < bestT then best, bestT, procState.bestIsChica = actor, t, chica end
        end)
        if best and procState.bestIsChica then
            procState.chicaHit(pawn)
        elseif best then
            procState.explode(world, pawn, best, dir)
        end
    end
    function procState.explode(world, pawn, robot, dir)
        local key = robot:GetAddress()
        if pawnSeen.wrecked[key] then return end
        pawnSeen.wrecked[key] = true
        local at = robot:K2_GetActorLocation()
        -- AI uit: besturing los, beweging en tick stil, capsule zonder botsing.
        pcall(function()
            local c = robot.Controller
            if valid(c) then
                pcall(function() c:StopMovement() end)
                c:UnPossess()
            end
        end)
        pcall(function() robot.CharacterMovement:DisableMovement() end)
        pcall(function() robot:SetActorTickEnabled(false) end)
        pcall(function() robot.CapsuleComponent:SetCollisionEnabled(0) end)
        local ragdoll = false
        local p = pawn:K2_GetActorLocation()
        local dist = math.sqrt((at.X - p.X) ^ 2 + (at.Y - p.Y) ^ 2 + (at.Z - p.Z) ^ 2)
        -- Ragdoll: hard weggeslingerd in de schietrichting en de lucht in, licht tollend.
        pcall(function()
            local mesh = robot.Mesh
            if not valid(mesh) then return end
            pcall(function() mesh:SetCollisionProfileName(FName("Ragdoll"), true) end)
            pcall(function() mesh:SetCollisionProfileName(FName("Ragdoll")) end)
            mesh:SetCollisionEnabled(3)
            mesh:SetAllBodiesSimulatePhysics(true)
            mesh:SetSimulatePhysics(true)
            mesh:WakeAllRigidBodies()
            local push = 1400 + math.random() * 600
            mesh:AddImpulse({ X = dir.X * push, Y = dir.Y * push, Z = 800 + math.random() * 400 }, FName("None"), true)
            pcall(function()
                mesh:AddAngularImpulseInDegrees({ X = (math.random() - .5) * 2000, Y = (math.random() - .5) * 2000,
                    Z = (math.random() - .5) * 2000 }, FName("None"), true)
            end)
            ragdoll = mesh:IsSimulatingPhysics(FName("None")) == true
        end)
        if not ragdoll then
            pcall(function() robot:SetActorHiddenInGame(true) end)
            pcall(function() robot:SetActorEnableCollision(false) end)
        end
        print(("[FnafSBTrainer] Robot blown up: %s (ragdoll %s)\n"):format(
            robot:GetClass():GetFName():ToString(), tostring(ragdoll)))
        pcall(procState.gregoryQuip, pawn)
        local center = { X = at.X, Y = at.Y, Z = at.Z + 20 }
        -- Vuurbal in drie golven: eerst een felle kern, dan een grotere bol, dan naflakkerende
        -- vlammetjes. Elk "vlammetje" is het mondingsvuur-model, groot en kort zichtbaar.
        local flash = procState.loadPak(procState.flashPath)
        local function burst(count, minSize, maxSize, spread, life, lift)
            -- Vertraagde golven: niet meer spawnen als de wereld of het model intussen weg is.
            if not flash or not valid(world) or not valid(flash) then return end
            for i = 1, count do
                local v = { X = math.random() * 2 - 1, Y = math.random() * 2 - 1, Z = math.random() * 1.6 - .4 }
                local s = minSize + math.random() * (maxSize - minSize)
                local off = spread * (.3 + math.random() * .7)
                spawnMesh(world, flash, { X = center.X + v.X * off, Y = center.Y + v.Y * off, Z = center.Z + lift + v.Z * off },
                    rotFrom(v, math.random() * 360), { X = s * 1.3, Y = s, Z = s }, life * (.6 + (i % 4) * .2))
            end
        end
        burst(18, 40, 90, 40, .12, 0)
        procState.later(.07, function() burst(22, 60, 130, 90, .2, 30) end)
        procState.later(.18, function() burst(14, 30, 70, 140, .3, 70) end)
        procState.later(.35, function() burst(8, 15, 40, 120, .25, 100) end)
        -- Lichtflits: fel oranje, daarna een zwakkere gloed die nog even nagloeit.
        local function glow(intensity, radius, life)
            local statics = ue.GetGameplayStatics()
            local t = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = center, Scale3D = { X = 1, Y = 1, Z = 1 } }
            local a = statics:BeginDeferredActorSpawnFromClass(world, StaticFindObject("/Script/Engine.PointLight"), t, 1, nil)
            if not valid(a) then return end
            local light = a.PointLightComponent
            pcall(function() light:SetMobility(2) end)
            statics:FinishSpawningActor(a, t)
            pcall(function() light:SetIntensity(intensity) end)
            pcall(function() light:SetAttenuationRadius(radius) end)
            pcall(function() light:SetLightColor({ R = 1, G = .55, B = .2, A = 1 }, true) end)
            pcall(function() light:SetCastShadows(false) end)
            a:SetLifeSpan(life)
        end
        pcall(glow, 900000, 2600, .15)
        pcall(glow, 250000, 1800, .6)
        -- Brokstukken: donkere metalen plaatjes en staafjes die alle kanten op vliegen, stuiteren
        -- en na een tijdje verdwijnen.
        if procState.spawnShape then
            for i = 1, 16 do
                pcall(function()
                    local shape = (i % 3 == 0) and "Cylinder" or "Cube"
                    local grey = .02 + math.random() * .05
                    local a, c = procState.spawnShape(world, shape, { grey, grey, grey * 1.1 })
                    local s = .04 + math.random() * .1
                    a:K2_SetActorLocationAndRotation({ X = center.X + (math.random() - .5) * 40, Y = center.Y + (math.random() - .5) * 40,
                        Z = center.Z + math.random() * 50 }, { Pitch = math.random() * 360, Yaw = math.random() * 360, Roll = 0 }, false, {}, false)
                    a:SetActorScale3D({ X = s * (1 + math.random() * 2), Y = s, Z = s * .4 })
                    pcall(function() c:SetCollisionProfileName(FName("PhysicsActor"), true) end)
                    pcall(function() c:SetCollisionProfileName(FName("PhysicsActor")) end)
                    c:SetCollisionEnabled(3)
                    c:SetSimulatePhysics(true)
                    local v = { X = math.random() * 2 - 1 + dir.X * .6, Y = math.random() * 2 - 1 + dir.Y * .6, Z = .4 + math.random() }
                    local speed = 500 + math.random() * 900
                    c:AddImpulse({ X = v.X * speed, Y = v.Y * speed, Z = v.Z * speed }, FName("None"), true)
                    pcall(function()
                        c:AddAngularImpulseInDegrees({ X = math.random() * 3000, Y = math.random() * 3000, Z = math.random() * 3000 }, FName("None"), true)
                    end)
                    a:SetLifeSpan(6 + math.random() * 4)
                end)
            end
        end
        -- Knal: beide opnames tegelijk (de tweede iets lager) voor meer bas, harder van dichtbij.
        -- Elke keer opnieuw opzoeken (niet onthouden): de game ruimt een geluid dat een minuut niet
        -- gebruikt is op, en PlaySound2D op zo'n opgeruimd geluid liet de game crashen.
        local volume = math.max(.8, math.min(4, 4 * 800 / math.max(dist, 1)))
        for i, path in ipairs(procState.boomPaths) do
            local sound = procState.loadPak(path)
            if valid(sound) and valid(pawn) then
                ue.GetGameplayStatics():PlaySound2D(pawn, sound, volume, i == 1 and 1 or .85, 0.0, nil, nil, true)
            end
        end
        -- Schokgolf: het beeld schudt kort, sterker van dichtbij (niet verder dan 20 m).
        local controller = pawn.Controller
        if valid(controller) and dist < 2000 then
            local strength = 1.6 * (1 - dist / 2000)
            for i = 1, 10 do
                local sign = (i % 2 == 0) and -1 or 1
                local amount = strength * (1 - (i - 1) / 10)
                procState.later(i * .025, function()
                    if not valid(controller) then return end
                    controller:AddPitchInput(sign * amount)
                    controller:AddYawInput(-sign * amount * .6)
                end)
            end
        end
    end
    -- Kleine wachtrij voor dingen die iets later moeten gebeuren (golven van de vuurbal, schudden);
    -- de tick roept runLater elk beeld aan. Geen ExecuteWithDelay: dat liet de game eerder crashen.
    procState.queue = {}
    function procState.later(delay, fn)
        procState.queue[#procState.queue + 1] = { at = os.clock() + delay, fn = fn }
    end
    function procState.runLater(now)
        if #procState.queue == 0 then return end
        local keep = {}
        for _, job in ipairs(procState.queue) do
            if now >= job.at then
                local ok, problem = pcall(job.fn)
                if not ok and not procState.laterWarned then
                    procState.laterWarned = true
                    print("[FnafSBTrainer] Explosion step failed: " .. tostring(problem) .. string.char(10))
                end
            else
                keep[#keep + 1] = job
            end
        end
        procState.queue = keep
    end
    function procState.impact(world, pawn, controller)
        local camera = controller.PlayerCameraManager
        local eye, rot = camera:GetCameraLocation(), camera:GetCameraRotation()
        local p, y = math.rad(rot.Pitch), math.rad(rot.Yaw)
        local dir = { X = math.cos(p) * math.cos(y), Y = math.cos(p) * math.sin(y), Z = math.sin(p) }
        local far = { X = eye.X + dir.X * 10000, Y = eye.Y + dir.Y * 10000, Z = eye.Z + dir.Z * 10000 }
        local hit, color = {}, { R = 0, G = 0, B = 0, A = 0 }
        local found = ue.GetKismetSystemLibrary():LineTraceSingle(pawn, eye, far, 0, false, { pawn }, 0, hit, true, color, color, 0)
        local reach = 10000
        if found and hit.ImpactPoint then
            local d = hit.ImpactPoint
            reach = math.sqrt((d.X - eye.X) ^ 2 + (d.Y - eye.Y) ^ 2 + (d.Z - eye.Z) ^ 2)
        end
        local ok, problem = pcall(procState.shootRobot, world, pawn, eye, dir, reach)
        if not ok and not procState.boomWarned then
            procState.boomWarned = true
            print("[FnafSBTrainer] Robot explosion failed: " .. tostring(problem) .. string.char(10))
        end
        if not found or not hit.ImpactPoint or not hit.ImpactNormal then return end
        local at, n = hit.ImpactPoint, hit.ImpactNormal
        -- Vonkflits: het mondingsvuur-model langs de normaal, heel even zichtbaar.
        local flash = procState.loadPak(procState.flashPath)
        if flash then
            local s = 6 + math.random() * 5
            spawnMesh(world, flash, { X = at.X + n.X, Y = at.Y + n.Y, Z = at.Z + n.Z }, rotFrom(n, math.random() * 360),
                { X = s * 1.4, Y = s, Z = s }, .05)
        end
    end
    -- HUD-icoon: de twee witte blaster-plaatjes (geladen / aan het laden) in FazblasterChargeUI
    -- vervangen door het silhouet van de skin; het spel kleurt ze zelf in. Terug bij restoreIcon.
    procState.icon = { saved = {}, nextCheck = 0 }
    procState.iconImages = { Charged_Fazblaster = true, Charging_Fazerblaster = true }
    function procState.setIcon(def)
        local state = procState.icon
        if not def or not def.icon then return procState.restoreIcon() end
        if os.clock() < state.nextCheck and state.path == def.icon then return end
        state.nextCheck = os.clock() + 1
        local texture = procState.loadPak(def.icon)
        if not texture then return end
        for _, image in ipairs(FindAllOf("Image") or {}) do
            pcall(function()
                if not procState.iconImages[image:GetFName():ToString()] then return end
                -- Alleen de levende HUD (onder /Engine/Transient), niet het sjabloon in de blueprint.
                if not image:GetFullName():find("/Engine/Transient", 1, true) then return end
                local current = image.Brush.ResourceObject
                if valid(current) and current:GetAddress() == texture:GetAddress() then return end
                local key = image:GetAddress()
                if not state.saved[key] then state.saved[key] = { image = image, texture = current } end
                image:SetBrushFromTexture(texture, false)
            end)
        end
        if state.path ~= def.icon then
            state.path = def.icon
            print("[FnafSBTrainer] Blaster skin: HUD icon " .. def.icon .. string.char(10))
        end
    end
    function procState.restoreIcon()
        local state = procState.icon
        if not state.path then return end
        for _, saved in pairs(state.saved) do
            pcall(function()
                if valid(saved.image) and valid(saved.texture) then saved.image:SetBrushFromTexture(saved.texture, false) end
            end)
        end
        state.saved, state.path, state.nextCheck = {}, nil, 0
    end
    -- Eenmalig: welke plaatjes in de HUD een blaster/laser-icoon tonen (om dat te vervangen).
    function procState.logIcons()
        if procState.iconsLogged then return end
        procState.iconsLogged = true
        local hits = {}
        for _, image in ipairs(FindAllOf("Image") or {}) do
            pcall(function()
                local resource = image.Brush.ResourceObject
                local name = valid(resource) and resource:GetFullName() or "none"
                local lower = name:lower()
                if lower:find("laser", 1, true) or lower:find("blaster", 1, true) or lower:find("gun", 1, true)
                    or lower:find("weapon", 1, true) then
                    hits[#hits + 1] = image:GetFullName() .. " = " .. name
                end
            end)
        end
        print(("[FnafSBTrainer] HUD icon candidates: %s\n"):format(#hits > 0 and table.concat(hits, " | ") or "none"))
    end
    function procState.playShot(def, pawn)
        if not def or not def.sounds then return end
        -- Opnieuw laden als de game een geluid heeft opgeruimd (gebeurt bij het wisselen van gebied);
        -- PlaySound2D op een opgeruimd geluid liet de game crashen.
        if def.loadedSounds then
            for _, sound in ipairs(def.loadedSounds) do
                if not valid(sound) then def.loadedSounds = nil; break end
            end
        end
        if not def.loadedSounds then
            def.loadedSounds = {}
            for _, path in ipairs(def.sounds) do
                local sound = procState.loadPak(path)
                if sound then def.loadedSounds[#def.loadedSounds + 1] = sound end
            end
            print(("[FnafSBTrainer] Blaster skin sounds: %d of %d loaded\n"):format(#def.loadedSounds, #def.sounds))
        end
        if #def.loadedSounds == 0 then return end
        procState.soundAt = procState.soundAt % #def.sounds + 1
        -- Via het pad opzoeken, niet het onthouden object gebruiken: een opgeruimd geluid kan nog
        -- "geldig" lijken en dan crasht PlaySound2D.
        local sound = procState.loadPak(def.sounds[procState.soundAt])
        if not valid(sound) or not valid(pawn) then return end
        ue.GetGameplayStatics():PlaySound2D(pawn, sound, def.volume or .8, .94 + math.random() * .12, 0.0, nil, nil, true)
    end
    -- Een model uit het pak laden. LoadAsset geeft bij een mislukte lading een onbruikbaar object
    -- terug (aanroepen erop liet de game crashen); daarom eerst zoals BPModLoaderMod via
    -- AssetRegistryHelpers.GetAsset, en altijd controleren met StaticFindObject/IsValid.
    function procState.loadPak(path)
        local mesh = load(path)
        if mesh then return mesh end
        pcall(function()
            local helpers = StaticFindObject("/Script/AssetRegistry.Default__AssetRegistryHelpers")
            if not valid(helpers) then return end
            local asset = helpers:GetAsset({ ObjectPath = FName(path, 1) })
            if asset and asset:IsValid() then mesh = asset end
        end)
        if not mesh then
            pcall(LoadAsset, path)
            mesh = load(path)
        end
        return mesh
    end
    _G.FnafSBTrainerLoadPak = procState.loadPak
    local material
    local function shapeMesh(shape) return load(("/Engine/BasicShapes/%s.%s"):format(shape, shape)) end

    local function spawnShape(world, shape, rgb)
        local mesh = shapeMesh(shape)
        if not mesh then error("Basic shape " .. shape .. " is not available in this game.", 0) end
        material = material or load("/Engine/BasicShapes/BasicShapeMaterial.BasicShapeMaterial")
        local class = StaticFindObject("/Script/Engine.StaticMeshActor")
        local transform = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 0, Z = -100000 },
            Scale3D = { X = 1, Y = 1, Z = 1 } }
        local statics = ue.GetGameplayStatics()
        local actor = statics:BeginDeferredActorSpawnFromClass(world, class, transform, 1, nil)
        if not valid(actor) then error("Could not create a skin part.", 0) end
        local comp = actor.StaticMeshComponent
        pcall(function() comp:SetMobility(2) end)
        statics:FinishSpawningActor(actor, transform)
        comp:SetStaticMesh(mesh)
        pcall(function() comp:SetCollisionEnabled(0) end)
        pcall(function() comp:SetCastShadow(false) end)
        if material then
            local ok, dynamic = pcall(function() return comp:CreateDynamicMaterialInstance(0, material, FName("None")) end)
            if not (ok and valid(dynamic)) then
                ok, dynamic = pcall(function() return comp:CreateDynamicMaterialInstance(0, material) end)
            end
            if ok and valid(dynamic) then
                pcall(function() dynamic:SetVectorParameterValue(FName("Color"), { R = rgb[1], G = rgb[2], B = rgb[3], A = 1 }) end)
            end
        end
        return actor, comp
    end
    procState.spawnShape = spawnShape -- voor de brokstukken van een opgeblazen robot

    -- Wapenlamp onder de loop: een zwart cilindertje met een lichte lens en een echte SpotLight
    -- die vooruit schijnt. Aan/uit met L (procState.lampOn). Draait mee met "turn" zoals de vlam.
    procState.lampOn = true
    function procState.turned(def, x, y)
        local turn = math.rad(def.turn or 0)
        local dx, dy = x - (def.x or 0), y - (def.y or 0)
        return (def.x or 0) + dx * math.cos(turn) - dy * math.sin(turn), (def.y or 0) + dx * math.sin(turn) + dy * math.cos(turn)
    end
    function procState.addLight(world, anchor, def)
        local L = def.light
        local turn = def.turn or 0
        local function add(actor, comp, d)
            actor:K2_AttachToComponent(anchor, FName("None"), 2, 2, 2, false)
            model.parts[#model.parts + 1] = { actor = actor, comp = comp, def = d }
        end
        -- Behuizing zoals een echte wapenlamp: brede kop met lens, dunnere body, achterkapje.
        -- Cilinders liggen langs Z: 90 graden kantelen naar de loop. f = voorkant van de lamp.
        local y0 = L.y or def.y or 0
        local f = L.x + L.length / 2
        local function cyl(centre, d, length, rgb)
            local cx, cy = procState.turned(def, centre, y0)
            local a, c = spawnShape(world, "Cylinder", rgb)
            add(a, c, { x = cx, y = cy, z = L.z, sx = d / 100, sy = d / 100, sz = length / 100,
                pitch = 90, yaw = turn, roll = 0, tag = "recoil" })
        end
        -- L.modeled: de lamp zit al in het model (G17 met Olight); alleen gloed en licht toevoegen.
        if not L.modeled then
            local black, edge = { .018, .018, .02 }, { .05, .05, .055 }
            cyl(f - 1.3, L.d, 2.6, black)                                   -- kop
            cyl(f - .15, L.d * 1.06, .3, edge)                              -- rand om de lens
            cyl(f - 2.6 - (L.length - 3.6) / 2, L.d * .74, L.length - 3.6, black) -- body
            cyl(f - 2.7, L.d * .86, .4, edge)                               -- overgang kop/body
            cyl(f - L.length + .5, L.d * .82, 1, edge)                      -- achterkapje
            cyl(f + .02, L.d * .84, .06, { 1, 1, 1 })                       -- lens
        end
        -- Gloed op de lens (optellend materiaal uit het pak), alleen als de lamp aan is.
        local glow = procState.loadPak("/Game/Mods/FnafSBTrainer/SM_MuzzleFlash/SM_LensGlow.SM_LensGlow")
        if glow then
            local statics = ue.GetGameplayStatics()
            local t = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 0, Z = -100000 },
                Scale3D = { X = 1, Y = 1, Z = 1 } }
            local a = statics:BeginDeferredActorSpawnFromClass(world, StaticFindObject("/Script/Engine.StaticMeshActor"), t, 1, nil)
            if valid(a) then
                local c = a.StaticMeshComponent
                pcall(function() c:SetMobility(2) end)
                statics:FinishSpawningActor(a, t)
                c:SetStaticMesh(glow)
                pcall(function() c:SetCollisionEnabled(0) end)
                pcall(function() c:SetCastShadow(false) end)
                local gx, gy = procState.turned(def, f + .12, y0)
                add(a, c, { x = gx, y = gy, z = L.z, sx = 1, sy = L.d * 1.7, sz = L.d * 1.7, pitch = 0, yaw = turn, roll = 0, tag = "lens" })
            end
        end
        local bx, by = procState.turned(def, L.x, y0)
        local actor, comp
        -- Montageblokje tussen lamp en loop (zoals een railmontage).
        if L.mount and not L.modeled then
            actor, comp = spawnShape(world, "Cube", { .03, .03, .035 })
            add(actor, comp, { x = bx, y = by, z = L.z + L.d / 2 + L.mount / 2 - .3, sx = L.length * .6 / 100, sy = L.d * .55 / 100,
                sz = L.mount / 100, pitch = 0, yaw = turn, roll = 0, tag = "recoil" })
        end
        -- Het licht zelf.
        local statics = ue.GetGameplayStatics()
        local transform = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 0, Z = -100000 },
            Scale3D = { X = 1, Y = 1, Z = 1 } }
        local lamp = statics:BeginDeferredActorSpawnFromClass(world, StaticFindObject("/Script/Engine.SpotLight"), transform, 1, nil)
        if not valid(lamp) then return end
        local light = lamp.SpotLightComponent
        pcall(function() light:SetMobility(2) end)
        statics:FinishSpawningActor(lamp, transform)
        pcall(function() light:SetIntensity(L.intensity or 12000) end)
        pcall(function() light:SetInnerConeAngle(L.inner or 10) end)
        pcall(function() light:SetOuterConeAngle(L.outer or 24) end)
        pcall(function() light:SetAttenuationRadius(L.range or 3000) end)
        -- Koel LED-wit, felle kern (inner) met zachtere rand (outer).
        pcall(function() light:SetLightColor({ R = .9, G = .95, B = 1, A = 1 }, true) end)
        pcall(function() light:SetSourceRadius(1.5) end)
        pcall(function() light:SetCastShadows(true) end)
        local px, py = procState.turned(def, L.x + L.length / 2 + .5, L.y or def.y or 0)
        add(lamp, light, { x = px, y = py, z = L.z, sx = 1, sy = 1, sz = 1, pitch = 0, yaw = turn, roll = 0, tag = "lamp" })
        print("[FnafSBTrainer] Blaster skin: weapon light added\n")
    end

    -- Een leeg StaticMeshActor als drager (voor de positie), met daaronder een
    -- ProceduralMeshComponent met per kleur een sectie en een eigen kleurmateriaal.
    local function spawnProc(world, mesh)
        procState.class = procState.class or StaticFindObject("/Script/ProceduralMeshComponent.ProceduralMeshComponent")
        if not valid(procState.class) then error("ProceduralMeshComponent is not loaded in this game", 0) end
        material = material or load("/Engine/BasicShapes/BasicShapeMaterial.BasicShapeMaterial")
        local class = StaticFindObject("/Script/Engine.StaticMeshActor")
        local transform = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 0, Z = -100000 },
            Scale3D = { X = 1, Y = 1, Z = 1 } }
        local statics = ue.GetGameplayStatics()
        local actor = statics:BeginDeferredActorSpawnFromClass(world, class, transform, 1, nil)
        if not valid(actor) then error("Could not create a skin part.", 0) end
        local root = actor.StaticMeshComponent
        pcall(function() root:SetMobility(2) end)
        statics:FinishSpawningActor(actor, transform)
        pcall(function() root:SetCollisionEnabled(0) end)
        local identity = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 0, Z = 0 },
            Scale3D = { X = 1, Y = 1, Z = 1 } }
        local proc = actor:AddComponentByClass(procState.class, false, identity, false)
        if not valid(proc) then
            pcall(function() actor:K2_DestroyActor() end)
            error("AddComponentByClass gave no ProceduralMeshComponent", 0)
        end
        pcall(function() proc:K2_AttachToComponent(root, FName("None"), 0, 0, 0, false) end)
        pcall(function() proc:K2_SetRelativeLocationAndRotation({ X = 0, Y = 0, Z = 0 }, { Pitch = 0, Yaw = 0, Roll = 0 }, false, {}, false) end)
        local count = 0
        for index, s in ipairs(mesh.order) do
            local i = index - 1
            if not s.uv then
                s.uv = {}
                for k = 1, #s.v do s.uv[k] = { X = 0, Y = 0 } end
            end
            local ok, problem = pcall(function()
                proc:CreateMeshSection_LinearColor(i, s.v, s.t, s.n, s.uv, {}, {}, {}, {}, {}, false)
            end)
            if not ok then
                ok = pcall(function() proc:CreateMeshSection_LinearColor(i, s.v, s.t, s.n, s.uv, {}, {}, false) end)
            end
            if not ok then
                pcall(function() actor:K2_DestroyActor() end)
                error("CreateMeshSection_LinearColor: " .. tostring(problem), 0)
            end
            count = count + #s.v
            if material then
                local made, dynamic = pcall(function() return proc:CreateDynamicMaterialInstance(i, material, FName("None")) end)
                if made and valid(dynamic) then
                    pcall(function() dynamic:SetVectorParameterValue(FName("Color"), { R = s.rgb[1], G = s.rgb[2], B = s.rgb[3], A = 1 }) end)
                end
            end
        end
        pcall(function() proc:SetCollisionEnabled(0) end)
        pcall(function() proc:SetCastShadow(false) end)
        local sections = -1
        pcall(function() sections = proc:GetNumSections() end)
        if sections == 0 then
            pcall(function() actor:K2_DestroyActor() end)
            error("the ProceduralMeshComponent stayed empty", 0)
        end
        return actor, root, count
    end

    -- Modellen van de blaster: alle mesh-onderdelen in het spel waarvan de blaster de eigenaar is.
    -- Niets gevonden? Dan onderdelen van Gregory met gun/laser/blaster in de naam. Eenmalig loggen.
    local meshCache, loggedMeshes = {}, false
    local function meshesOf(gun, pawn)
        local key = gun:GetAddress()
        local cached = meshCache[key]
        if cached and (cached.at > os.clock() - 2 or #cached.list > 0) then
            local ok = true
            for _, mesh in ipairs(cached.list) do if not valid(mesh) then ok = false end end
            if ok then return cached.list end
        end
        local list, candidates = {}, {}
        for _, class in ipairs({ "SkeletalMeshComponent", "StaticMeshComponent" }) do
            for _, mesh in ipairs(FindAllOf(class) or {}) do
                local ok, owner = pcall(function() return mesh:GetOwner() end)
                if ok and valid(owner) then
                    local address = owner:GetAddress()
                    if address == key then
                        list[#list + 1] = mesh
                    elseif pawn and address == pawn:GetAddress() then
                        local name = mesh:GetFName():ToString():lower()
                        local asset = ""
                        pcall(function()
                            local source = mesh.SkeletalMesh or mesh.StaticMesh
                            if valid(source) then asset = source:GetFName():ToString():lower() end
                        end)
                        candidates[#candidates + 1] = mesh:GetFullName() .. " [" .. asset .. "]"
                        for _, word in ipairs({ "gun", "laser", "blaster", "weapon" }) do
                            if name:find(word, 1, true) or asset:find(word, 1, true) then
                                list[#list + 1] = mesh
                                break
                            end
                        end
                    end
                end
            end
        end
        if not loggedMeshes then
            loggedMeshes = true
            local names = {}
            for _, mesh in ipairs(list) do names[#names + 1] = mesh:GetFullName() end
            print(("[FnafSBTrainer] Blaster skin meshes: %s\n"):format(#names > 0 and table.concat(names, " | ") or "none"))
            print(("[FnafSBTrainer] Blaster skin, Gregory meshes: %s\n"):format(table.concat(candidates, " | ")))
            pcall(function()
                local root = gun:K2_GetRootComponent()
                print(("[FnafSBTrainer] Blaster skin, gun root: %s\n"):format(valid(root) and root:GetFullName() or "none"))
            end)
        end
        meshCache[key] = { list = list, at = os.clock() }
        return list
    end
    local function gunAnchor(gun, pawn)
        local meshes = meshesOf(gun, pawn)
        for _, mesh in ipairs(meshes) do
            local ok, name = pcall(function() return mesh:GetClass():GetFName():ToString() end)
            if ok and name == "SkeletalMeshComponent" then return mesh end
        end
        return meshes[1]
    end

    local function showGun(show)
        for _, mesh in ipairs(hiddenMeshes) do
            if valid(mesh) then
                pcall(function() mesh:SetVisibility(show, false) end)
                -- De verborgen blaster wierp nog een schaduw op de grond (CastHiddenShadow).
                if show and hiddenShadows[mesh] ~= false then pcall(function() mesh:SetCastShadow(true) end) end
            end
        end
        if show then hiddenMeshes, hiddenShadows = {}, {} end
    end

    -- Laserstraal weg bij eigen wapens: de straal- en mondingseffecten van de blaster leeg
    -- maken (en terugzetten zodra de skin uit gaat), het laserlicht verbergen, en wat de game
    -- toch nog aanmaakt na een schot meteen uitzetten.
    local laser = { gun = nil, trail = nil, muzzle = nil, scanUntil = 0, hidden = {} }
    function laser.address(object)
        local ok, address = pcall(function() return valid(object) and object:GetAddress() or nil end)
        return ok and address or nil
    end
    function laser.strip(gun)
        if laser.gun and valid(laser.gun) and laser.gun:GetAddress() == gun:GetAddress() then
            -- Straaleffect nog niet geladen bij het pakken van de blaster? Elke seconde opnieuw zoeken.
            if #laser.modes == 0 and os.clock() > (laser.nextMute or 0) then
                laser.nextMute = os.clock() + 1
                pcall(laser.muteBeam, true)
            end
            laser.darken(gun)
            return
        end
        laser.gun = gun
        laser.darken(gun)
        pcall(laser.muteBeam, true)
        pcall(laser.hook, gun)
        -- Eenmalig: welke actors bestaan er al, om na het eerste schot te zien wat erbij kwam.
        if not laser.before then
            laser.before = {}
            for _, actor in ipairs(FindAllOf("Actor") or {}) do
                local address = laser.address(actor)
                if address then laser.before[address] = true end
            end
        end
        pcall(function() laser.trail = gun.TrailParticle end)
        pcall(function() laser.muzzle = gun.MuzzleParticle end)
        for _, name in ipairs({ "TrailParticle", "MuzzleParticle" }) do
            local ok, problem = pcall(function() gun[name] = nil end)
            if not ok then print(("[FnafSBTrainer] Blaster skin: could not clear %s: %s\n"):format(name, tostring(problem))) end
        end
    end
    -- Het straaleffect zelf (P_LaserGunBeem) onzichtbaar maken: elke emitter op rendermodus
    -- "geen" (4), zodat de straal ook in het eerste beeld na een schot niet te zien is.
    laser.modes = {}
    function laser.muteBeam(mute)
        if mute and #laser.modes > 0 then return end
        if not mute then
            for _, saved in ipairs(laser.modes) do
                if valid(saved.emitter) then pcall(function() saved.emitter.EmitterRenderMode = saved.mode end) end
            end
            laser.modes = {}
            return
        end
        for _, system in ipairs(FindAllOf("ParticleSystem") or {}) do
            pcall(function()
                local name = system:GetFName():ToString():lower()
                if not (name:find("lasergun", 1, true) or name:find("laserbeam", 1, true)) then return end
                system.Emitters:ForEach(function(_, element)
                    local emitter = element:get()
                    if valid(emitter) then
                        laser.modes[#laser.modes + 1] = { emitter = emitter, mode = emitter.EmitterRenderMode }
                        emitter.EmitterRenderMode = 4
                    end
                end)
                print(("[FnafSBTrainer] Blaster skin: beam effect %s muted\n"):format(system:GetFName():ToString()))
            end)
        end
    end
    -- Direct na FireGun (nog in hetzelfde beeld) de nieuwe straal verbergen.
    function laser.hook(gun)
        if laser.hooked then return end
        laser.hooked = true
        pcall(function()
            local classPath = gun:GetClass():GetFullName():match("^%S+%s+(.+)$")
            RegisterHook(classPath .. ":FireGun", function() end, function()
                if laser.gun then
                    pcall(laser.kill, laser.gun)
                    pcall(laser.darken, laser.gun)
                end
            end)
            print("[FnafSBTrainer] Blaster skin: FireGun hook on " .. classPath .. string.char(10))
        end)
    end

    -- De rechterhand van Gregory past om de greep van de blaster, niet om die van een eigen wapen:
    -- zolang een skin in de hand is, het handbot (met de vingers) verbergen.
    laser.hand = {}
    function laser.hideHand(gun)
        if laser.hand.mesh and valid(laser.hand.mesh) then return end
        local pawn = gun:GetAttachParentActor()
        -- Het vingertje links onderin is de horlogehand (RIG_FazWatchHand), niet het lichaam.
        local mesh = valid(pawn) and pawn.RIG_FazWatchHand
        if not valid(mesh) then return end
        if not laser.hand.bone then
            local names, pick = {}, nil
            for i = 0, (mesh:GetNumBones() or 0) - 1 do
                local name = mesh:GetBoneName(i):ToString()
                names[#names + 1] = name
                local lower = name:lower()
                -- Horlogehand: L_Wrist_jnt (pols, met de hele hand eronder).
                if not pick and (lower == "l_wrist_jnt" or lower == "r_wrist_jnt" or lower == "hand_r" or lower == "r_hand" or lower == "righthand"
                    or lower == "hand_right" or lower:match("^r_?hand$") or lower:match("hand_r$")) then
                    pick = name
                end
            end
            laser.hand.bone = pick or false
            print(("[FnafSBTrainer] Blaster skin: hand bone %s (bones: %s)\n"):format(tostring(pick),
                table.concat(names, ", "):sub(1, 1500)))
        end
        if not laser.hand.bone then return end
        mesh:HideBoneByName(FName(laser.hand.bone), 0)
        laser.hand.mesh = mesh
    end
    function laser.showHand()
        local mesh = laser.hand.mesh
        laser.hand.mesh = nil
        if mesh and valid(mesh) and laser.hand.bone then
            pcall(function() mesh:UnHideBoneByName(FName(laser.hand.bone)) end)
        end
    end

    function laser.restore()
        pcall(laser.showHand)
        pcall(procState.restoreIcon)
        if #laser.modes > 0 then laser.muteBeam(false) end
        for _, comp in ipairs(laser.hidden) do
            if valid(comp) then pcall(function() comp:SetVisibility(true, true) end) end
        end
        laser.hidden = {}
        local gun = laser.gun
        laser.gun = nil
        if not gun or not valid(gun) then return end
        pcall(function() if laser.trail then gun.TrailParticle = laser.trail end end)
        pcall(function() if laser.muzzle then gun.MuzzleParticle = laser.muzzle end end)
        laser.relight()
    end
    -- Alle lampjes van de blaster (laserlicht, schotflits) uit: zichtbaarheid en lichtsterkte 0.
    -- De lijst wordt per blaster één keer opgezocht; bij de gewone Fazblaster gaat alles terug.
    function laser.darken(gun)
        local address = laser.address(gun)
        if laser.lightsOf ~= address then
            laser.relight()
            laser.lightsOf, laser.lights = address, {}
            local seen, names = {}, {}
            for _, class in ipairs({ "PointLightComponent", "SpotLightComponent", "RectLightComponent" }) do
                for _, light in ipairs(FindAllOf(class) or {}) do
                    pcall(function()
                        local key = light:GetAddress()
                        if not seen[key] and laser.address(light:GetOwner()) == address then
                            seen[key] = true
                            laser.lights[#laser.lights + 1] = { light = light, intensity = light.Intensity }
                            names[#names + 1] = light:GetFName():ToString()
                        end
                    end)
                end
            end
            print(("[FnafSBTrainer] Blaster skin: gun lights off: %s\n"):format(#names > 0 and table.concat(names, ", ") or "none"))
            -- Ook het eigen geluid van de blaster (zijn Wwise-component) stil.
            laser.audio = {}
            local audioNames = {}
            for _, audio in ipairs(FindAllOf("AkComponent") or {}) do
                pcall(function()
                    if laser.address(audio:GetOwner()) == address then
                        audio:SetOutputBusVolume(0.0)
                        laser.audio[#laser.audio + 1] = audio
                        audioNames[#audioNames + 1] = audio:GetFName():ToString()
                    end
                end)
            end
            print(("[FnafSBTrainer] Blaster skin: gun audio muted: %s\n"):format(#audioNames > 0 and table.concat(audioNames, ", ") or "none"))
        end
        -- Lampjes die de game intussen heeft opgeruimd (schot, niveau uitgeladen) eerst weghalen:
        -- een aanroep op een verdwenen object laat de hele game crashen, daar helpt pcall niet tegen.
        for i = #laser.lights, 1, -1 do
            if not valid(laser.lights[i].light) then table.remove(laser.lights, i) end
        end
        for _, saved in ipairs(laser.lights) do
            pcall(function()
                if saved.light:IsVisible() then saved.light:SetVisibility(false, true) end
                if (tonumber(saved.light.Intensity) or 0) > 0 then saved.light:SetIntensity(0) end
            end)
        end
    end
    function laser.relight()
        for _, saved in ipairs(laser.lights or {}) do
            if valid(saved.light) then pcall(function()
                saved.light:SetIntensity(saved.intensity or 1)
                saved.light:SetVisibility(true, true)
            end) end
        end
        for _, audio in ipairs(laser.audio or {}) do if valid(audio) then pcall(function() audio:SetOutputBusVolume(1.0) end) end end
        laser.audio = {}
        laser.lights, laser.lightsOf = {}, nil
    end
    -- Effecten van een schot: alles met het straal- of mondingseffect van de blaster als sjabloon,
    -- alles wat van de blaster zelf is, en effecten met laser/trail/muzzle/beam in de naam.
    -- Bij het eerste schot gaan alle actieve effecten naar het log (om te zien wat de straal is).
    laser.words = { "laser", "trail", "muzzle", "beam", "blaster", "lazer", "tracer" }
    function laser.kill(gun)
        local wanted = {}
        for _, asset in ipairs({ laser.trail, laser.muzzle }) do
            local address = laser.address(asset)
            if address then wanted[address] = true end
        end
        local gunAddress = laser.address(gun)
        local seen = not laser.logged and {} or nil
        for _, class in ipairs({ { "ParticleSystemComponent", "Template" }, { "NiagaraComponent", "Asset" } }) do
            for _, comp in ipairs(FindAllOf(class[1]) or {}) do
                pcall(function()
                    if not comp:IsVisible() then return end
                    local template = comp[class[2]]
                    local name = valid(template) and template:GetFName():ToString() or "?"
                    local owner = comp:GetOwner()
                    local hit = wanted[laser.address(template) or 0] or (gunAddress and laser.address(owner) == gunAddress)
                    if not hit then
                        local lower = name:lower() .. " " .. comp:GetFName():ToString():lower()
                        for _, word in ipairs(laser.words) do
                            if lower:find(word, 1, true) then hit = true; break end
                        end
                    end
                    if seen then
                        seen[#seen + 1] = ("%s %s [%s] owner %s%s"):format(class[1], comp:GetFName():ToString(), name,
                            valid(owner) and owner:GetFName():ToString() or "?", hit and " HIDDEN" or "")
                    end
                    if hit then
                        laser.hidden[#laser.hidden + 1] = comp
                        comp:SetVisibility(false, true)
                        pcall(function() comp:Deactivate() end)
                    end
                end)
            end
        end
        if seen and os.clock() > (laser.logAt or 0) then
            laser.logged = true
            -- Nieuwe actors sinds de skin (de straal kan een eigen actor zijn) en zichtbare
            -- onderdelen van de blaster die geen mesh zijn die wij al verbergen.
            pcall(function()
                local fresh = {}
                for _, actor in ipairs(FindAllOf("Actor") or {}) do
                    local address = laser.address(actor)
                    if address and laser.before and not laser.before[address] then
                        fresh[#fresh + 1] = actor:GetClass():GetFName():ToString() .. " " .. actor:GetFName():ToString()
                        if #fresh >= 40 then break end
                    end
                end
                print(("[FnafSBTrainer] Blaster skin new actors after shot: %s\n"):format(#fresh > 0 and table.concat(fresh, " | ") or "none"))
                local parts = {}
                for _, comp in ipairs(FindAllOf("PrimitiveComponent") or {}) do
                    pcall(function()
                        if laser.address(comp:GetOwner()) == gunAddress and comp:IsVisible() then
                            parts[#parts + 1] = comp:GetClass():GetFName():ToString() .. " " .. comp:GetFName():ToString()
                        end
                    end)
                end
                print(("[FnafSBTrainer] Blaster skin visible gun parts after shot: %s\n"):format(#parts > 0 and table.concat(parts, " | ") or "none"))
            end)
            print(("[FnafSBTrainer] Blaster skin shot effects: %s\n"):format(#seen > 0 and table.concat(seen, " | ") or "none"))
            pcall(function()
                print(("[FnafSBTrainer] Blaster skin, trail %s, muzzle %s\n"):format(
                    valid(gun.TrailParticle) and gun.TrailParticle:GetFullName() or "empty",
                    valid(gun.MuzzleParticle) and gun.MuzzleParticle:GetFullName() or "empty"))
            end)
        end
    end

    local function clearModel()
        laser.restore()
        if model then
            for _, entry in ipairs(model.parts) do
                if valid(entry.actor) then pcall(function() entry.actor:K2_DestroyActor() end) end
            end
        end
        model = nil
        showGun(true)
    end

    local function settings()
        return (tonumber(menu.Get("blasterSkin", "size")) or 100) / 100,
            tonumber(menu.Get("blasterSkin", "x")) or 0, tonumber(menu.Get("blasterSkin", "y")) or 0,
            tonumber(menu.Get("blasterSkin", "z")) or 0
    end

    -- Rotatiewiskunde voor over het vizier kijken (UE-conventie: assen X vooruit, Y rechts, Z omhoog).
    local aimMath = {}
    function aimMath.axes(p, y, r)
        local rad = math.pi / 180
        local SP, CP = math.sin(p * rad), math.cos(p * rad)
        local SY, CY = math.sin(y * rad), math.cos(y * rad)
        local SR, CR = math.sin(r * rad), math.cos(r * rad)
        return { CP * CY, CP * SY, SP }, { SR * SP * CY - CR * SY, SR * SP * SY + CR * CY, -SR * CP },
            { -(CR * SP * CY + SR * SY), CY * SR - CR * SP * SY, CR * CP }
    end
    function aimMath.dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end
    function aimMath.rotator(X, Y, Z)
        local deg = 180 / math.pi
        local pitch = math.atan(X[3], math.sqrt(X[1] * X[1] + X[2] * X[2])) * deg
        local yaw = math.atan(X[2], X[1]) * deg
        local _, SY = aimMath.axes(pitch, yaw, 0)
        return pitch, yaw, math.atan(aimMath.dot(Z, SY), aimMath.dot(Y, SY)) * deg
    end
    -- v (in de assen van G) naar het assenstelsel waarin G's assen gegeven zijn.
    function aimMath.mul(G, v)
        return { G[1][1] * v[1] + G[2][1] * v[2] + G[3][1] * v[3], G[1][2] * v[1] + G[2][2] * v[2] + G[3][2] * v[3],
            G[1][3] * v[1] + G[2][3] * v[2] + G[3][3] * v[3] }
    end
    function aimMath.angle(a, b, t)
        local d = (b - a + 180) % 360 - 180
        return a + d * t
    end
    -- Mengt de heup-plaatsing (loc/rot relatief aan de blaster) met de vizier-plaatsing: het hele
    -- wapen recht in de kijkrichting (aim.G) met het vizier voor het oog (aim.pos). p = punt in cm.
    function aimMath.apply(aim, loc, rot, p, size, inv)
        local w = aimMath.mul(aim.G, { p[1] * size, p[2] * size, p[3] * size })
        local t = aim.amount
        local target = { X = (aim.pos[1] + w[1]) * inv.X, Y = (aim.pos[2] + w[2]) * inv.Y, Z = (aim.pos[3] + w[3]) * inv.Z }
        local X, Y, Z = aimMath.axes(rot.Pitch, rot.Yaw, rot.Roll)
        local ap, ay, ar = aimMath.rotator(aimMath.mul(aim.G, X), aimMath.mul(aim.G, Y), aimMath.mul(aim.G, Z))
        return { X = loc.X + (target.X - loc.X) * t, Y = loc.Y + (target.Y - loc.Y) * t, Z = loc.Z + (target.Z - loc.Z) * t },
            { Pitch = aimMath.angle(rot.Pitch, ap, t), Yaw = aimMath.angle(rot.Yaw, ay, t), Roll = aimMath.angle(rot.Roll, ar, t) }
    end

    local function place(entry, size, ox, oy, oz, squash, wag, aim)
        local def = entry.def
        local sx, sz = def.sx, def.sz
        if (def.tag == "body" or def.tag == "head") and squash > 0 then
            sx, sz = sx * (1 - .25 * squash), sz * (1 + .3 * squash)
        end
        local yaw = def.yaw
        if def.tag == "tail" then yaw = yaw + wag end
        local sy = def.sy
        if def.tag == "mouth" and squash > 0 then sx, sy = sx * (1 + .45 * squash), sy * (1 + .45 * squash) end
        if def.tag == "squeeze" and squash > 0 then
            sx, sy, sz = sx * (1 - .1 * squash), sy * (1 + .14 * squash), sz * (1 - .16 * squash)
        end
        if def.tag == "pulse" and squash > 0 then sy, sz = sy * (1 + .25 * squash), sz * (1 + .25 * squash) end
        if def.tag == "flash" then
            -- Buiten een schot bijna nul groot (verbergen zou vechten met het tonen bij vasthouden).
            local on = model and model.flashOn
            local inv = model and model.inv or { X = 1, Y = 1, Z = 1 }
            local k = on and size * (.8 + .4 * (model.flashGrow or 1)) or .001
            entry.comp:SetRelativeScale3D({ X = sx * k * inv.X, Y = sy * k * inv.Y, Z = sz * k * inv.Z })
            local loc = { X = (def.x + ox) * size * inv.X, Y = (def.y + oy) * size * inv.Y, Z = (def.z + oz) * size * inv.Z }
            local rot = { Pitch = 0, Yaw = def.yaw, Roll = model and model.flashRoll or 0 }
            if aim then loc, rot = aimMath.apply(aim, loc, rot, { def.x, def.y, def.z }, size, inv) end
            entry.comp:K2_SetRelativeLocationAndRotation(loc, rot, false, {}, false)
            return
        end
        if def.tag == "lamp" or def.tag == "lens" then pcall(function() entry.comp:SetVisibility(procState.lampOn, false) end) end
        local kick = ((def.tag == "recoil" or def.tag == "lamp" or def.tag == "lens") and -2.5 * squash) or (def.tag == "slide" and -(2.5 + (def.travel or 2.5)) * squash) or 0
        -- Het blaster-model is in de game vergroot; dat delen we eruit, anders wordt alles reusachtig.
        local inv = model and model.inv or { X = 1, Y = 1, Z = 1 }
        local scale = { X = sx * size * inv.X, Y = sy * size * inv.Y, Z = sz * size * inv.Z }
        if def.tag == "ring" and squash > 0 then scale.X = scale.X * (1 + squash) end
        entry.comp:SetRelativeScale3D(scale)
        local loc = { X = (def.x + ox + kick) * size * inv.X, Y = (def.y + oy) * size * inv.Y, Z = (def.z + oz) * size * inv.Z }
        local rot = { Pitch = def.pitch, Yaw = yaw, Roll = def.roll }
        if aim then loc, rot = aimMath.apply(aim, loc, rot, { def.x + kick, def.y, def.z }, size, inv) end
        entry.comp:K2_SetRelativeLocationAndRotation(loc, rot, false, {}, false)
    end

    local function build(world, gun, skin, pawn)
        clearModel()
        local anchor = gunAnchor(gun, pawn)
        if not valid(anchor) then error("The Fazblaster has no mesh to attach the skin to.", 0) end
        model = { skin = skin, gun = gun:GetAddress(), world = world:GetAddress(), parts = {}, anchor = anchor,
            inv = { X = 1, Y = 1, Z = 1 } }
        pcall(function()
            local s = anchor:K2_GetComponentScale()
            local function inverse(v) v = math.abs(tonumber(v) or 1); return v > .01 and 1 / v or 1 end
            model.inv = { X = inverse(s.X), Y = inverse(s.Y), Z = inverse(s.Z) }
            print(("[FnafSBTrainer] Blaster skin, gun scale: %.2f %.2f %.2f\n"):format(s.X, s.Y, s.Z))
        end)
        local usedProc = false
        local pakDef = procState.pak[skin]
        -- Een pak-regel met alleen geluiden (kip, borstel) houdt het eigen 3D-model.
        if pakDef and not (pakDef.path or pakDef.paths) then pakDef = nil end
        local pakMeshes = pakDef and {} or nil
        if pakDef then
            for _, path in ipairs(pakDef.paths or { pakDef.path }) do
                local mesh = procState.loadPak(path)
                if not mesh then
                    pakMeshes = nil
                    if not pakDef.warned then
                        pakDef.warned = true
                        print(("[FnafSBTrainer] Blaster skin %s: no pak model at %s, using the built-in model\n"):format(skin, path))
                    end
                    break
                end
                pakMeshes[#pakMeshes + 1] = mesh
            end
        end
        if pakMeshes then
            local ok, problem = pcall(function()
                local statics = ue.GetGameplayStatics()
                local transform = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 0, Z = -100000 },
                    Scale3D = { X = 1, Y = 1, Z = 1 } }
                local function spawnMesh(mesh, tag)
                    local actor = statics:BeginDeferredActorSpawnFromClass(world,
                        StaticFindObject("/Script/Engine.StaticMeshActor"), transform, 1, nil)
                    if not valid(actor) then error("Could not create the model actor.", 0) end
                    local comp = actor.StaticMeshComponent
                    pcall(function() comp:SetMobility(2) end)
                    statics:FinishSpawningActor(actor, transform)
                    comp:SetStaticMesh(mesh)
                    pcall(function() comp:SetCollisionEnabled(0) end)
                    pcall(function() comp:SetCastShadow(false) end)
                    actor:K2_AttachToComponent(anchor, FName("None"), 2, 2, 2, false)
                    model.parts[#model.parts + 1] = { actor = actor, comp = comp, def = { x = pakDef.x or 0,
                        y = pakDef.y or 0, z = pakDef.z or 0, sx = pakDef.scale or 1, sy = pakDef.scale or 1,
                        sz = pakDef.scale or 1, pitch = pakDef.pitch or 0, yaw = (pakDef.yaw or 0) + (pakDef.turn or 0), roll = pakDef.roll or 0,
                        tag = tag, travel = pakDef.slide and pakDef.slide.travel } }
                    print(("[FnafSBTrainer] Blaster skin %s: pak model %s\n"):format(skin, mesh:GetFullName()))
                    return comp
                end
                -- Blowback: zit de slede in hetzelfde model als het frame (G17), dan komt dat model
                -- twee keer: één keer met de slede onzichtbaar (M_Invisible) en één keer met alleen de
                -- slede zichtbaar; die kopie krijgt tag "slide" en schiet bij elk schot naar achteren.
                local slide = pakDef.slide
                local hidden = slide and procState.loadPak(procState.invisiblePath)
                for index, mesh in ipairs(pakMeshes) do
                    local comp = spawnMesh(mesh, pakDef.tag)
                    if hidden and index == slide.mesh then
                        local ok, problem = pcall(function()
                            local slot = comp:GetMaterialIndex(FName(slide.slot))
                            if slot < 0 then error("no material slot " .. slide.slot, 0) end
                            local copy = spawnMesh(mesh, "slide")
                            comp:SetMaterial(slot, hidden)
                            for i = 0, copy:GetNumMaterials() - 1 do
                                if i ~= slot then copy:SetMaterial(i, hidden) end
                            end
                        end)
                        if not ok then print("[FnafSBTrainer] Blowback failed: " .. tostring(problem) .. string.char(10)) end
                    end
                end
                -- Mondingsvuur: een los model bij de loop, alleen even zichtbaar bij een schot.
                local flash = pakDef.flash and procState.loadPak(procState.flashPath)
                if flash then
                    local actor = statics:BeginDeferredActorSpawnFromClass(world,
                        StaticFindObject("/Script/Engine.StaticMeshActor"), transform, 1, nil)
                    if valid(actor) then
                        local comp = actor.StaticMeshComponent
                        pcall(function() comp:SetMobility(2) end)
                        statics:FinishSpawningActor(actor, transform)
                        comp:SetStaticMesh(flash)
                        pcall(function() comp:SetCollisionEnabled(0) end)
                        pcall(function() comp:SetCastShadow(false) end)
                        actor:K2_AttachToComponent(anchor, FName("None"), 2, 2, 2, false)
                        -- De vlam draait mee met "turn" rond het draaipunt van het model.
                        local f, turn = pakDef.flash, math.rad(pakDef.turn or 0)
                        local dx, dy = f.x - (pakDef.x or 0), (f.y or 0) - (pakDef.y or 0)
                        model.parts[#model.parts + 1] = { actor = actor, comp = comp, def = {
                            x = (pakDef.x or 0) + dx * math.cos(turn) - dy * math.sin(turn),
                            y = (pakDef.y or 0) + dx * math.sin(turn) + dy * math.cos(turn),
                            z = f.z or 0, sx = f.size * 1.8, sy = f.size, sz = f.size, pitch = 0, yaw = pakDef.turn or 0, roll = 0,
                            tag = "flash" } }
                    end
                end
                if pakDef.light then pcall(procState.addLight, world, anchor, pakDef) end
            end)
            if ok then
                usedProc = true
            else
                print("[FnafSBTrainer] Blaster skin pak model failed: " .. tostring(problem) .. string.char(10))
                for _, entry in ipairs(model.parts) do
                    if valid(entry.actor) then pcall(function() entry.actor:K2_DestroyActor() end) end
                end
                model.parts = {}
            end
        end
        if not usedProc and not procState.broken and procSkins.has(skin) then
            local ok, problem = pcall(function()
                local started = os.clock()
                local vertices = 0
                for _, entry in ipairs(procSkins.get(skin)) do
                    local actor, comp, count = spawnProc(world, entry.mesh)
                    vertices = vertices + count
                    actor:K2_AttachToComponent(anchor, FName("None"), 2, 2, 2, false)
                    model.parts[#model.parts + 1] = { actor = actor, comp = comp, def = entry.def }
                end
                print(("[FnafSBTrainer] Blaster skin %s: 3D model, %d parts, %d vertices, %.0f ms\n"):format(skin,
                    #model.parts, vertices, (os.clock() - started) * 1000))
            end)
            if ok then
                usedProc = true
            else
                procState.broken = true
                print("[FnafSBTrainer] Blaster skin 3D model failed, using simple shapes: " .. tostring(problem) .. string.char(10))
                for _, entry in ipairs(model.parts) do
                    if valid(entry.actor) then pcall(function() entry.actor:K2_DestroyActor() end) end
                end
                model.parts = {}
            end
        end
        if not usedProc then
            for _, def in ipairs(skins[skin]) do
                local actor, comp = spawnShape(world, def.shape, def.rgb)
                actor:K2_AttachToComponent(anchor, FName("None"), 2, 2, 2, false)
                model.parts[#model.parts + 1] = { actor = actor, comp = comp, def = def }
            end
            print(("[FnafSBTrainer] Blaster skin %s: %d parts on %s\n"):format(skin, #model.parts, anchor:GetFullName()))
        end
    end

    -- Meting: welke geladen 3D-modellen van de game zouden als skin kunnen dienen? Per bouw van
    -- een skin opnieuw (andere plekken laden andere modellen); alleen nieuwe namen worden gelogd.
    local seenMeshes = {}
    local meshWords = { "chick", "plush", "toy", "toilet", "brush", "plunger", "cat", "kitty", "bubble", "hotdog",
        "sausage", "bread", "roll", "food", "pizza", "cupcake", "burger", "duck", "rubber", "balloon", "candy",
        "donut", "fries", "banana", "fish", "squeak", "soap", "bottle", "cake", "icecream", "snack", "pretzel" }
    local function logMeshes()
        local found = {}
        for _, class in ipairs({ "StaticMesh", "SkeletalMesh" }) do
            for _, mesh in ipairs(FindAllOf(class) or {}) do
                local ok, path = pcall(function() return mesh:GetPathName() end)
                if ok and path and not seenMeshes[path] then
                    local lower = path:lower()
                    for _, word in ipairs(meshWords) do
                        if lower:find(word, 1, true) then
                            seenMeshes[path] = true
                            found[#found + 1] = class .. " " .. path
                            break
                        end
                    end
                end
            end
        end
        for start = 1, #found, 12 do
            print(("[FnafSBTrainer] Skin mesh candidates: %s\n"):format(table.concat(found, " | ", start, math.min(#found, start + 11))))
        end
        if #found == 0 then print("[FnafSBTrainer] Skin mesh candidates: no new ones here" .. string.char(10)) end
    end

    local function logSounds()
        pcall(logMeshes)
        if loggedSounds then return end
        loggedSounds = true
        local hits = {}
        for _, event in ipairs(FindAllOf("AkAudioEvent") or {}) do
            local ok, name = pcall(function() return event:GetFName():ToString() end)
            if ok then
                local lower = name:lower()
                for _, word in ipairs({ "squeak", "squeek", "meow", "cat_", "chicken", "bubble", "flush", "toilet", "eat", "bite", "toy", "honk", "duck" }) do
                    if lower:find(word, 1, true) then hits[#hits + 1] = name; break end
                end
            end
        end
        print(("[FnafSBTrainer] Skin sound candidates: %s\n"):format(#hits > 0 and table.concat(hits, ", ") or "none"))
    end

    local function triggerDown(controller)
        local ok, down = pcall(function()
            return controller:IsInputKeyDown({ KeyName = FName("LeftMouseButton") })
                or controller:IsInputKeyDown({ KeyName = FName("Gamepad_RightTrigger") })
        end)
        return ok and down == true
    end

    local last = os.clock()
    local function tick()
        local now = os.clock()
        local dt = math.min(.1, now - last)
        last = now
        -- Alleen als een skin met vizier (ads) vastgehouden wordt; de scope leest dit.
        _G.FnafSBTrainerIronSights = nil
        local ready, pawn, controller = pcall(player)
        if not ready or not gameReady() then return end
        pcall(procState.cycleKey, pawn, controller, now)
        pcall(procState.runLater, now)
        if not enabled then return end
        local skin = menu.Get("blasterSkin", "skin") or "off"
        local gun = findBlaster(pawn)
        if skin == "off" or not skins[skin] or not gun then
            if model then clearModel() end
            return
        end
        local world = pawn:GetWorld()
        -- Opnieuw bouwen als er een onderdeel verdwenen is (bv. subniveau uitgeladen): anders
        -- roepen we elk beeld functies aan op opgeruimde objecten en crasht de game.
        local broken = model and #model.parts == 0
        if model then
            for _, entry in ipairs(model.parts) do
                if not valid(entry.actor) or not valid(entry.comp) then broken = true; break end
            end
        end
        if not model or broken or model.skin ~= skin or model.gun ~= gun:GetAddress() or model.world ~= world:GetAddress() then
            if broken then clearModel() end
            local ok, problem = xpcall(build, debug.traceback, world, gun, skin, pawn)
            if not ok then
                clearModel()
                menu.Set("blasterSkin", "skin", "off")
                print("[FnafSBTrainer] Blaster skin trace: " .. tostring(problem) .. string.char(10))
                report("Blaster skin failed: " .. (tostring(problem):match("^[^\r\n]*") or "?"))
                return
            end
            logSounds()
        end
        -- Vastgehouden? Dan de echte blaster verbergen en het model tonen; anders andersom.
        local parent = gun:GetAttachParentActor()
        local held = valid(parent) and parent:GetAddress() == pawn:GetAddress()
        pcall(function() if gun.bHidden then held = false end end)
        if procState.showBlaster == nil then
            -- Testmodus (bestand mvleest-skindebug.txt naast de saves): echte blaster blijft zichtbaar,
            -- om het model op de greep en de hand uit te lijnen.
            local file = io.open((os.getenv("LOCALAPPDATA") or "") .. "\\fnaf9\\Saved\\mvleest-skindebug.txt", "r")
            procState.showBlaster = false
            if file then
                local mode = file:read("*a") or ""
                file:close()
                -- "hand": blaster en model allebei weg, alleen de hand zichtbaar.
                procState.handOnly = mode:find("hand", 1, true) ~= nil
                procState.showBlaster = not procState.handOnly
            end
        end
        if held and not procState.showBlaster then
            for _, mesh in ipairs(meshesOf(gun, pawn)) do
                local visible = false
                pcall(function() visible = mesh:IsVisible() end)
                if visible then
                    pcall(function() mesh:SetVisibility(false, false) end)
                    pcall(function() hiddenShadows[mesh] = mesh.CastShadow and true or false end)
                    pcall(function() mesh:SetCastShadow(false) end)
                    hiddenMeshes[#hiddenMeshes + 1] = mesh
                end
            end
        end
        if model.held ~= held then
            model.held = held
            for _, entry in ipairs(model.parts) do pcall(function() entry.actor:SetActorHiddenInGame(not held or procState.handOnly == true) end) end
        end
        if not held then
            laser.restore()
            return
        end
        pcall(laser.strip, gun)
        if not procState.showBlaster then pcall(laser.hideHand, gun) end
        pcall(procState.logIcons)
        pcall(procState.setIcon, procState.pak[skin])
        if procState.lampComp and not procState.lampLogged and valid(procState.lampComp) then
            procState.lampLogged = true
            pcall(function()
                local l = procState.lampComp
                local at, dir = l:K2_GetComponentLocation(), l:GetForwardVector()
                print(("[FnafSBTrainer] Weapon light: visible %s, intensity %s, at %.0f %.0f %.0f, dir %.2f %.2f %.2f, mobility %s\n")
                    :format(tostring(l:IsVisible()), tostring(l.Intensity), at.X, at.Y, at.Z, dir.X, dir.Y, dir.Z, tostring(l.Mobility)))
            end)
        end
        -- Schieten: knijpen (kip, borstel, broodje), staart zwiepen (kat) of bellen blazen.
        local down = triggerDown(controller)
        if down and not firing then laser.logAt = now + .12 end
        if down then laser.scanUntil = now + .6 end
        if now < laser.scanUntil then pcall(laser.kill, gun) end
        -- Vuurwapens: zolang de trekker vast zit elke "rate" seconden een nieuw schot (terugslag en
        -- mondingsvuur); de andere skins knijpen alleen bij het indrukken.
        local rate = procState.pak[skin] and procState.pak[skin].rate
        if down and (not firing or (rate and now >= (model.nextShot or 0))) then
            squeeze = 1
            model.nextShot = now + (rate or 0)
            model.flashUntil = now + .045
            model.flashRoll = math.random() * 360
            model.flashGrow = math.random()
            pcall(procState.playShot, procState.pak[skin], pawn)
            if procState.pak[skin] and procState.pak[skin].impact then
                local ok, problem = pcall(procState.impact, world, pawn, controller)
                if not ok and not procState.impactWarned then
                    procState.impactWarned = true
                    print("[FnafSBTrainer] Impact failed: " .. tostring(problem) .. string.char(10))
                end
            end
        end
        model.flashOn = now < (model.flashUntil or 0)
        firing = down
        squeeze = math.max(0, squeeze - dt * (rate and 14 or 6))
        local wag = math.sin(now * (down and 14 or 3)) * (down and 35 or 12)
        local size, ox, oy, oz = settings()
        -- Over het vizier kijken (rechtermuisknop): het hele wapen draait recht in de kijkrichting
        -- (zonder de "turn" van de heuphouding) en schuift zo dat het achterste vizier (ads.x/y/z)
        -- recht voor het oog staat; de loop wijst dan precies naar het richtkruis.
        local pakDef = procState.pak[skin]
        local ads = pakDef and pakDef.ads
        local aim
        if ads then
            _G.FnafSBTrainerIronSights = ads.zoom
            local amount = _G.FnafSBTrainerAimAmount or 0
            if amount > 0 and valid(model.anchor) then
                local ok, problem = pcall(function()
                    local anchor = model.anchor
                    local camera = controller.PlayerCameraManager
                    local eye, crot = camera:GetCameraLocation(), camera:GetCameraRotation()
                    local at = anchor:K2_GetComponentLocation()
                    local AF, AR, AU = anchor:GetForwardVector(), anchor:GetRightVector(), anchor:GetUpVector()
                    -- Wereldvector naar de assen van de blaster.
                    local function inAnchor(v)
                        return { v[1] * AF.X + v[2] * AF.Y + v[3] * AF.Z, v[1] * AR.X + v[2] * AR.Y + v[3] * AR.Z,
                            v[1] * AU.X + v[2] * AU.Y + v[3] * AU.Z }
                    end
                    local CF, CR, CU = aimMath.axes(crot.Pitch, crot.Yaw, crot.Roll)
                    local cf, cr, cu = inAnchor(CF), inAnchor(CR), inAnchor(CU)
                    local t = math.rad(pakDef.turn or 0)
                    local c, s = math.cos(t), math.sin(t)
                    local G = { { cf[1] * c - cr[1] * s, cf[2] * c - cr[2] * s, cf[3] * c - cr[3] * s },
                        { cf[1] * s + cr[1] * c, cf[2] * s + cr[2] * c, cf[3] * s + cr[3] * c }, cu }
                    local e = inAnchor({ eye.X - at.X, eye.Y - at.Y, eye.Z - at.Z })
                    local sight = aimMath.mul(G, { ads.x * size, (ads.y or 0) * size, ads.z * size })
                    aim = { G = G, amount = amount, pos = {
                        e[1] + cf[1] * ads.eye - cu[1] * ads.drop - sight[1],
                        e[2] + cf[2] * ads.eye - cu[2] * ads.drop - sight[2],
                        e[3] + cf[3] * ads.eye - cu[3] * ads.drop - sight[3] } }
                end)
                if not ok and not procState.aimWarned then
                    procState.aimWarned = true
                    print("[FnafSBTrainer] Iron sights failed: " .. tostring(problem) .. string.char(10))
                end
            end
        end
        for _, entry in ipairs(model.parts) do pcall(place, entry, size, ox, oy, oz, squeeze, wag, aim) end
    end

    local function setSkins(show)
        enabled = show
        if not show then
            clearModel()
        end
    end

    local function cycle()
        local current = menu.Get("blasterSkin", "skin") or "off"
        local nextSkin = order[1]
        for index, name in ipairs(order) do
            if name == current then nextSkin = order[index % #order + 1] end
        end
        menu.Set("blasterSkin", "skin", nextSkin)
        if nextSkin ~= "off" and not enabled then
            menu.Set("blasterSkin", "show", true)
            setSkins(true)
        end
    end

    register("blasterSkin", "Fazblaster skin", "Equipment", {
        { type = "checkbox", id = "show", label = "Replace the Fazblaster with a fun object (J, or 2 / D-pad left while holding it, cycles the skins)",
            default = false, saveInProfile = true, onChange = setSkins },
        { type = "dropdown", id = "skin", label = "Skin", default = "chicken", options = {
            { label = "Off (normal Fazblaster)", value = "off" },
            { label = "Rubber chicken (squeezes when you fire)", value = "chicken" },
            { label = "Toilet brush", value = "brush" },
            { label = "Black cat (swishes its tail)", value = "cat" },
            { label = "Heavy sniper rifle (kicks back when you fire)", value = "sniper" },
            { label = "Brabant sausage roll", value = "roll" },
            { label = "Submachine gun (kicks back when you fire)", value = "smg" },
            { label = "Pistol, Glock style (the slide kicks back when you fire)", value = "glock" },
        } },
        row(number("size", "Size (50-200%)", 100, 50, 200), number("x", "Forward/back (cm)", 0, -40, 40)),
        row(number("y", "Left/right (cm)", 0, -40, 40), number("z", "Up/down (cm)", 0, -40, 40)),
    })
    RegisterKeyBind(Key.J, function() ExecuteInGameThread(function() pcall(cycle) end) end)
    -- 2 of D-pad links (in de game: blaster pakken) terwijl je de blaster al even vasthoudt:
    -- volgende skin. Bij het pakken zelf (nog geen 0,4 s vast) en bij inzoomen (D-pad links
    -- wisselt dan het scope-zicht) doet de trainer niets.
    procState.heldSince = nil
    function procState.cycleKey(pawn, controller, now)
        local gun = findBlaster(pawn)
        local held = false
        if gun then
            local parent = gun:GetAttachParentActor()
            held = valid(parent) and parent:GetAddress() == pawn:GetAddress()
            pcall(function() if gun.bHidden then held = false end end)
        end
        -- Zelf de flank bepalen (nu ingedrukt, vorige tick niet): WasInputKeyJustPressed geldt maar
        -- één beeld en de tick loopt om de 30 ms, dan werd een druk soms gemist.
        local function down(key)
            local ok, value = pcall(function() return controller:IsInputKeyDown({ KeyName = FName(key) }) end)
            return ok and value == true
        end
        local isDown = down("Two") or down("Gamepad_DPad_Left")
        local wasDown = procState.cycleDown
        procState.cycleDown = isDown
        if not held then procState.heldSince = nil; return end
        procState.heldSince = procState.heldSince or now
        if not isDown or wasDown then return end
        if now - procState.heldSince < .4 or (_G.FnafSBTrainerAimAmount or 0) >= .5 then return end
        cycle()
    end
    -- L: wapenlamp onder de MP5 en de G17 aan/uit.
    RegisterKeyBind(Key.L, function() procState.lampOn = not procState.lampOn end)
    -- Cijfertoetsen: 4 kip, 5 wc-borstel, 6 kat, 7 sniper, 8 worstenbroodje, 9 machinepistool,
    -- 0 Glock. Dezelfde toets nog eens: terug naar de gewone Fazblaster.
    laser.choose = function(skin)
        if (menu.Get("blasterSkin", "skin") or "off") == skin and enabled then
            menu.Set("blasterSkin", "skin", "off")
            return
        end
        menu.Set("blasterSkin", "skin", skin)
        if not enabled then
            menu.Set("blasterSkin", "show", true)
            setSkins(true)
        end
    end
    ;(function()
        for keyName, skin in pairs({ FOUR = "chicken", FIVE = "brush", SIX = "cat", SEVEN = "sniper", EIGHT = "roll",
            NINE = "smg", ZERO = "glock" }) do
            if Key[keyName] then
                RegisterKeyBind(Key[keyName], function() ExecuteInGameThread(function() pcall(laser.choose, skin) end) end)
            end
        end
    end)()
    LoopInGameThreadWithDelay(30, tick)
end

-- Eigen stemmen. Elke stemregel van de game loopt via BFL_Post:PostEventWithSubtitles_EnsureConstants
-- met een Wwise-event dat naar de regel heet (FREDDY_00037, CHICA_00018_SearchingNormal). Staat er
-- in het pak een opname met die naam (/Game/Mods/FnafSBTrainer/VO/<regel>), dan krijgt de game
-- een leeg event (geen originele stem) en speelt de trainer de eigen opname. Chica op haar plek in
-- de wereld (met afstandsdemping uit het pak), Freddy en Gregory gewoon in beeld (2D).
do
    local path = "/Game/Audio/BFL_Post.BFL_Post_C:PostEventWithSubtitles_EnsureConstants"
    -- In de hook zelf niets laden of afspelen: laden midden in de stem-aanroep van de game liet de
    -- game vastlopen. De hook dempt alleen (lijst hieronder = opnames in het pak) en zet de regel
    -- in de wachtrij; de tick laadt en speelt hem een beeld later.
    local voice = { registered = false, warned = {}, queue = {}, logged = 0, lines = {}, active = {} }
    for who, ids in pairs({
        CHICA = [[00001 00002 00003 00005 00005b 00006 00007 00008 00009 00010 00011 00012 00013 00014 00015
00016 00016a 00017 00018 00019 00020 00021 00022 00023 00024 00025 00026]],
        FREDDY = [[00001 00002 00003 00004 00005 00006 00007 00008 00009 00010 00011 00012 00013 00014 00014b
00015 00016 00017 00018 00019 00020 00021 00022 00023 00024 00024a 00025 00025a 00026 00027
00028 00029 00030 00031 00032 00033 00033b 00034 00035 00036 00037 00037a 00038 00039 00040
00040a 00041 00042 00043 00044 00045 00046 00047 00048 00049 00050 00051 00052 00053 00054
00055 00056 00057 00058 00059 00060 00061a 00062 00063 00064 00065 00066 00067 00068 00069
00069a 00069b 00070 00071 00072 00073 00073a 00074 00075 00076 00077 00078 00079 00080 00081
00082 00083 00084 00085 00086 00087 00087b 00088 00089 00090 00091 00091a 00091b 00091c 00092
00093 00094 00095 00096 00097 00098 00099 00100 00101 00102 00103 00104 00105 00106 00107 00108
00109 00110 00111 00112 00113 00114 00115 00116a 00117 00118 00119 00120 00121 00121a 00122
00122a 00123 00124 00125 00126 00127 00128 00128a 00129 00130 00131 00132 00133 00134 00135
00136 00137 00138 00139 00140 00141 00142 00143 00143a 00144 00145 00146 00147 00148 00149
00150 00151 00152 00154 00155 00156 00157 00158 00159 00160 00161 00162 00163 00164 00165
00165b 00166 00167 00168 00169 00169b 00170 00171 00172 00173 00174 00176 00177 00177b 00178
00178b 00179 00180 00181 00182 00183 00184 00185 00186 00187 00188 00188a 00189 00190 00191
00192 00193 00193b 00194 00195 00196 00197 00198 00199 00200 00201 00202 00203 00204 00205
00206 00207 00208 00209 00210 00211 00212 00213 00214 00215 00217 00218 00219 00220 00221 00222
00223 00224 00225 00226 00227 00228 00229 00230 00231 00232 00233 00234 00235 00235b 00236
00237 00238 00239 00240 00241 00242 00243 00244 00245 00246 00247]],
        GREGORY = [[00001 00002 00003 00004 00005 00006 00007 00008 00008_alt 00009 00010 00011 00012 00013 00014
00015 00015a 00016 00017 00018 00019 00020 00021 00022 00023 00024 00025 00025a 00026 00027
00028 00029 00030 00031 00032 00033 00034 00035 00036 00037 00038 00039 00040 00040a 00042
00043 00044 00045 00046 00047 00048 00049 00050 00051 00052 00053 00054 00055 00056 00057 00058
00059 00060 00061 00062 00062a 00063 00064 00065 00066 00067 00068 00069 00070 00071 00072
00073 00074 00075 00076 00077 00078 00079 00080 00081 00082 00083 00084 00085 00086 00087 00088
00089 00090 00091 00092 00093 00094 00095 00096 00096a 00097 00098 00099 00100 00101 00102
00103 00104 00105 00106 00107 00108 00109 00110 00111 00112 00113 00114 00115 00116 00117 00118
00119 00120 00121 00122 00124 00125 00126 00127 00127a 00128 00128b 00129 00130 00131 00132
00133 00134 00135 00136 00136b 00137 00138 00139 00140 00141 00142 00143 00144 00146 00147
00148 00149 00150 00151 00152 00153 00154 00156 00157 00158 00159 00159b 00160 00161]],
    }) do
        for id in ids:gmatch("%S+") do voice.lines[who .. "_" .. id] = who end
    end
    register("customVoices", "Custom voices", "World", {
        { type = "checkbox", id = "on", label = "Replace the voices of Freddy, Gregory and Chica (needs the model pack)",
            default = true, saveInProfile = true },
        number("volume", "Voice volume (%)", 100, 0, 200),
        { type = "checkbox", id = "killQuips", label = "Gregory makes a remark when he blows up a robot",
            default = true, saveInProfile = true },
    })
    function voice.warn(key, message)
        if voice.warned[key] then return end
        voice.warned[key] = true
        print("[FnafSBTrainer] Custom voices: " .. tostring(message) .. "\n")
    end
    -- Eerst de volledige eventnaam, dan de regel zonder achtervoegsel
    -- (CHICA_00018_SearchingNormal -> CHICA_00018). Varianten als CHICA_00001_02 (gekakel) niet.
    function voice.pick(name)
        if voice.lines[name] then return name, voice.lines[name] end
        local id, rest = name:match("^(%u+_%d+%a?)(_%a.*)$")
        if id and rest and voice.lines[id] then return id, voice.lines[id] end
    end
    function voice.onPost(_, eventParam, actorParam)
        if menu.Get("customVoices", "on") == false or not _G.FnafSBTrainerLoadPak then return end
        local ok, problem = pcall(function()
            local event = eventParam:get()
            if not valid(event) then return end
            local id, who = voice.pick(event:GetFName():ToString())
            if not id then return end
            local actor = actorParam:get()
            -- Het event leeg maken hielp niet (de game postte het toch): na de aanroep stoppen.
            voice.stopNext = { event = event, actor = actor }
            voice.queue[#voice.queue + 1] = { id = id, who = who, actor = actor, event = event }
        end)
        if not ok then voice.warn("hook", problem) end
    end
    -- Na de aanroep: Wwise dit ene event laten stoppen (actie 0 = Stop), op het personage en
    -- voor de zekerheid ook zonder personage (een 2D-regel hangt niet aan een actor).
    function voice.afterPost()
        local stop = voice.stopNext
        voice.stopNext = nil
        if not stop then return end
        local ok, problem = pcall(function()
            local statics = StaticFindObject("/Script/AkAudio.Default__AkGameplayStatics")
            if not valid(statics) then error("AkGameplayStatics not found", 0) end
            if valid(stop.actor) then statics:ExecuteActionOnEvent(stop.event, 0, stop.actor, 0, 0, 0) end
            statics:ExecuteActionOnEvent(stop.event, 0, nil, 0, 0, 0)
        end)
        voice.lastStop = ok and "stopped" or tostring(problem)
        if not ok then voice.warn("stop", "could not stop the original line: " .. tostring(problem)) end
    end
    -- Geluid elke keer opnieuw opzoeken: een eerder gevonden geluid kan opgeruimd zijn (crash).
    function voice.play(job)
        -- De na-aanroep van de hook draait niet altijd: stop het origineel hier nog eens.
        if job.event then voice.stopNext = { event = job.event, actor = job.actor }; voice.afterPost() end
        local sound = _G.FnafSBTrainerLoadPak(("/Game/Mods/FnafSBTrainer/VO/%s.%s"):format(job.id, job.id))
        if not valid(sound) then voice.warn("missing " .. job.id, job.id .. " is not in the model pack"); return end
        -- Eén regel tegelijk per personage. De game start bij één treffer soms drie regels binnen
        -- een fractie van een seconde (Wwise speelt er daar maar één van): die extra's vallen weg.
        -- Een latere regel onderbreekt de vorige.
        local now = os.clock()
        local last = voice.active[job.who]
        if last and valid(last.audio) then
            if now - last.at < .6 then return end
            pcall(function() last.audio:Stop() end)
        end
        local volume = (tonumber(menu.Get("customVoices", "volume")) or 100) / 100
        local statics = ue.GetGameplayStatics()
        local audio
        if job.who == "CHICA" and valid(job.actor) then
            audio = statics:SpawnSoundAtLocation(job.actor, sound, job.actor:K2_GetActorLocation(),
                { Pitch = 0, Yaw = 0, Roll = 0 }, volume * 1.6, 1, 0, nil, nil, true)
        else
            local ok, pawn = pcall(player)
            local context = ok and pawn or job.actor
            if not valid(context) then return end
            audio = statics:SpawnSound2D(context, sound, volume * 1.2, 1, 0, nil, false, true)
        end
        voice.active[job.who] = { audio = audio, at = now }
        if voice.logged < 5 then
            voice.logged = voice.logged + 1
            print(("[FnafSBTrainer] Custom voices: %s played (original: %s)\n"):format(job.id, tostring(voice.lastStop)))
        end
    end
    function voice.tick()
        if not voice.registered then
            voice.registered = pcall(function()
                local fn = StaticFindObject(path)
                if not valid(fn) then error("not loaded") end
            end)
            if voice.registered then
                local ok, message = pcall(RegisterHook, path, voice.onPost, voice.afterPost)
                print("[FnafSBTrainer] Custom voices: " .. (ok and "hooked" or ("hook failed: " .. tostring(message))) .. "\n")
            end
        end
        if #voice.queue == 0 then return end
        local jobs = voice.queue
        voice.queue = {}
        for _, job in ipairs(jobs) do
            local ok, problem = pcall(voice.play, job)
            if not ok then voice.warn("play", problem) end
        end
    end
    LoopInGameThreadWithDelay(50, voice.tick)
end

-- Minimap met de kaart van de Fazwatch. De kaart-widget van de game (FazwatchMapUI) kent de
-- wereldhoeken van de kaart (TopLeftBound en BottomRightBound: een vierkant van 500 x 500 m)
-- en heeft per verdieping een plaatje van 2048 x 2048. Welk plaatje bij welke hoogte hoort,
-- leert de trainer telkens als de Fazwatch-kaart opent (de game zet dan de juiste verdieping);
-- dat wordt bewaard in mvleest-minimap-floors.txt. Zonder geleerde verdieping: de begane grond.
do
    local enabled, hud, serial = false, nil, 0
    local ui = package.loaded["ModMenu.core.umg"]
    local bounds = { left = -22674.98, top = 10289.98, right = 27324.98, bottom = 60290.02 }
    local defaultTexture = "/Game/Blueprints/Player/UI/CameraMaps/UniformSize/minimaps_Floor00_2k.minimaps_Floor00_2k"
    local floors, floorsLoaded = {}, false -- { z, pad } paren
    local size, center = 240, 120
    local danger = { [0] = true, [1] = true, [2] = true, [3] = true, [4] = true, [10] = true, [11] = true, [14] = true }

    local function floorsPath() return (os.getenv("LOCALAPPDATA") or ".") .. "/fnaf9/Saved/mvleest-minimap-floors.txt" end

    local function loadFloors()
        floorsLoaded = true
        local file = io.open(floorsPath(), "rb")
        if not file then return end
        local data = file:read(16384) or ""
        file:close()
        for line in data:gmatch("[^\r\n]+") do
            local z, path = line:match("^(%-?[%d%.]+)\t(/Game/[%w_/%.]+)$")
            if z then floors[#floors + 1] = { z = tonumber(z), path = path } end
        end
    end

    local function learnFloor(z, path)
        if not floorsLoaded then loadFloors() end
        for _, entry in ipairs(floors) do
            if math.abs(entry.z - z) < 100 and entry.path == path then return end
        end
        floors[#floors + 1] = { z = z, path = path }
        while #floors > 64 do table.remove(floors, 1) end
        local lines = {}
        for _, entry in ipairs(floors) do lines[#lines + 1] = ("%.0f\t%s"):format(entry.z, entry.path) end
        pcall(function()
            local file = assert(io.open(floorsPath(), "wb"))
            file:write(table.concat(lines, "\n") .. "\n")
            file:close()
        end)
        print(("[FnafSBTrainer] Minimap: height %.0f uses %s\n"):format(z, path))
    end

    local function textureFor(z)
        if not floorsLoaded then loadFloors() end
        local best, bestGap
        for _, entry in ipairs(floors) do
            local gap = math.abs(entry.z - z)
            if not bestGap or gap < bestGap then best, bestGap = entry.path, gap end
        end
        if best then return best end
        -- Nog niets geleerd: het plaatje van de begane grond uit de kaart-widget van de game.
        local found = defaultTexture
        pcall(function()
            local texture = FindFirstOf("FazwatchMapUI_C").minimap00.Brush.ResourceObject
            found = texture:GetFullName():match("^%S+%s+(.+)$") or found
        end)
        return found
    end

    -- Als de Fazwatch-kaart opent: hoeken van de kaart overnemen en de verdieping leren.
    local hooked, pendingMap = false, nil
    local function registerMapHook()
        if hooked then return end
        local mapUI = FindFirstOf("FazwatchMapUI_C")
        if not valid(mapUI) then return end
        local classPath = mapUI:GetClass():GetFullName():match("^%S+%s+(.+)$")
        if not classPath then return end
        hooked = true
        -- De game roept SetPlayerPos elk frame aan zolang kaart of camera's open zijn. De hook
        -- onthoudt daarom alleen de widget; het werk gebeurt in de lus hieronder (game-thread).
        -- Geen ExecuteWithDelay vanuit een hook: honderden tegelijk lieten de game crashen.
        pcall(function()
            RegisterHook(classPath .. ":SetPlayerPos", function(context)
                pendingMap = context:get()
            end)
        end)
    end

    local function processMap()
        local widget = pendingMap
        pendingMap = nil
        if not valid(widget) then return end
        pcall(function()
            local topLeft, bottomRight = widget.TopLeftBound, widget.BottomRightBound
            if type(topLeft.X) == "number" and type(bottomRight.X) == "number"
                and bottomRight.X > topLeft.X and bottomRight.Y > topLeft.Y then
                bounds = { left = topLeft.X, top = topLeft.Y, right = bottomRight.X, bottom = bottomRight.Y }
            end
        end)
        pcall(function()
            local texture = widget.MapSwitcher:GetActiveWidget().Brush.ResourceObject
            local path = texture:GetFullName():match("^%S+%s+(.+)$")
            if path then learnFloor(player():K2_GetActorLocation().Z, path) end
        end)
    end
    _G.FnafSBTrainerMinimapHookTick = function() pcall(registerMapHook); pcall(processMap) end
    LoopInGameThreadWithDelay(1000, _G.FnafSBTrainerMinimapHookTick)

    local function clear()
        if hud and valid(hud.root) then hud.root:RemoveFromParent() end
        hud = nil
    end

    local placements = {
        topLeft = { anchor = { X = 0, Y = 0 }, position = { X = 14, Y = 14 } },
        center = { anchor = { X = .5, Y = 1 }, position = { X = 0, Y = -110 } },
        left = { anchor = { X = 0, Y = 1 }, position = { X = 20, Y = -20 } },
        right = { anchor = { X = 1, Y = 1 }, position = { X = -20, Y = -140 } },
    }

    local function build(world)
        serial = serial + 1
        local name = "TrainerMinimap_" .. serial
        local root = ui.Construct("/Script/UMG.UserWidget", world, name)
        local tree = ui.Construct("/Script/UMG.WidgetTree", root, name .. "_Tree")
        root.WidgetTree = tree
        local canvas = ui.Construct("/Script/UMG.CanvasPanel", tree, name .. "_Canvas")
        tree.RootWidget = canvas
        local frame = ui.Construct("/Script/UMG.CanvasPanel", canvas, name .. "_Frame")
        local frameSlot = canvas:AddChildToCanvas(frame)
        frameSlot:SetSize({ X = size + 20, Y = size + 44 })
        local function add(parent, kind, suffix, left, top, w, h)
            local child = ui.Construct("/Script/UMG." .. kind, parent, name .. "_" .. suffix)
            local slot = parent:AddChildToCanvas(child)
            slot:SetOffsets({ Left = left, Top = top, Right = w, Bottom = h })
            return child, slot
        end
        add(frame, "Border", "Panel", 2, 2, size + 16, size + 40):SetBrushColor(rgba(0, 0, 0, .5))
        local edges = 0
        _G.FnafSBTrainerHudOutline(function(kind, x, y, w, h)
            edges = edges + 1
            return add(frame, kind, "Edge" .. edges, x, y, w, h)
        end, 0, 0, size + 20, size + 44, rgba(1, .10, .16, .9))
        local view = add(frame, "CanvasPanel", "View", 10, 10, size, size)
        pcall(function() view:SetClipping(1) end) -- alleen binnen het vierkant tekenen
        local image, imageSlot = add(view, "Image", "Map", 0, 0, 10, 10)
        image:SetColorAndOpacity(rgba(1, 1, 1, .9))
        local layer = add(view, "CanvasPanel", "Dots", 0, 0, size, size)
        local arrow, arrowSlot = add(view, "TextBlock", "Player", center - 9, center - 12, 18, 22)
        ui.StyleText(arrow, 16, rgba(.05, .95, 1, 1))
        arrow:SetJustification(1)
        ui.SetLabelText(arrow, "▲")
        pcall(function() arrow:SetRenderTransformPivot({ X = .5, Y = .55 }) end)
        local caption = add(frame, "TextBlock", "Caption", 10, size + 14, size, 22)
        ui.StyleText(caption, 12, rgba(.90, .91, .95, 1))
        root:SetVisibility(3)
        root:AddToViewport(83); registerHudRoot(root)
        hud = { root = root, frameSlot = frameSlot, image = image, imageSlot = imageSlot, layer = layer,
            arrow = arrow, arrowSlot = arrowSlot, caption = caption, add = add, dots = {}, actors = {}, scan = 0,
            world = world:GetAddress() }
    end

    local function acquire(pawn)
        local actors = {}
        eachLoadedAI(pawn, function(actor, kind)
            local className = actor:GetClass():GetFName():ToString():lower()
            if className:find("gregory", 1, true) then return end
            -- Zelfde keuze als het kompas: animatronics, Freddy, endo's, M.X.E.S. en S.T.A.F.F.-bots.
            local staff = kind == 9 or className:find("staff", 1, true) ~= nil
            local useful = kind ~= nil and (danger[kind] or kind == 5 or kind == 7 or kind == 13)
            if not useful and not staff then return end
            actors[actor:GetAddress()] = { actor = actor, face = kind and faceByKind[kind] or nil,
                danger = kind ~= nil and danger[kind] == true or kind == 5 }
        end)
        hud.actors = actors
    end

    local function dotFor(id, entry)
        local dot = hud.dots[id]
        if dot then return dot end
        serial = serial + 1
        local widget, slot
        if entry.face then
            -- Gezichtje van 21 px op een donker vlakje met rode rand, zodat het opvalt op de kaart.
            widget, slot = hud.add(hud.layer, "CanvasPanel", "Face" .. serial, 0, 0, 27, 27)
            local edge = ui.Construct("/Script/UMG.Border", widget, "TrainerMinimapFaceEdge_" .. serial)
            widget:AddChildToCanvas(edge):SetOffsets({ Left = 0, Top = 0, Right = 27, Bottom = 27 })
            registerHudFrame(edge, .95):SetBrushColor(rgba(1, .10, .16, .95))
            local back = ui.Construct("/Script/UMG.Border", widget, "TrainerMinimapFaceBack_" .. serial)
            widget:AddChildToCanvas(back):SetOffsets({ Left = 2, Top = 2, Right = 23, Bottom = 23 })
            back:SetBrushColor(rgba(.015, .005, .01, .9))
            drawFace(widget, "TrainerMinimapFace_" .. serial, entry.face, 3, 3, 3)
            dot = { widget = widget, slot = slot, size = 27 }
        else
            widget, slot = hud.add(hud.layer, "Border", "Dot" .. serial, 0, 0, 7, 7)
            widget:SetBrushColor(entry.danger and rgba(1, .12, .16, 1) or rgba(.92, .93, .97, 1))
            dot = { widget = widget, slot = slot, size = 7 }
        end
        hud.dots[id] = dot
        return dot
    end

    local function update()
        local ready, pawn, controller = pcall(player)
        if not ready then clear(); return end
        local world = pawn:GetWorld()
        if not valid(world) then clear(); return end
        if not hud or hud.world ~= world:GetAddress() or not valid(hud.root) then
            clear()
            build(world)
        end
        local here = pawn:K2_GetActorLocation()
        if hud.scan == 0 then
            acquire(pawn)
            -- Verdieping kiezen op hoogte; het plaatje alleen wisselen als het verandert.
            local path = textureFor(here.Z)
            if path ~= hud.path then
                local texture = StaticFindObject(path)
                if valid(texture) then
                    hud.path = path
                    hud.image:SetBrushFromTexture(texture, false)
                    pcall(function()
                        local brush = hud.image.Brush
                        print(("[FnafSBTrainer] Minimap texture: %s class=%s brush=%s size=%s x %s draw=%s\n"):format(
                            path, texture:GetClass():GetFName():ToString(), tostring(brush.ResourceObject:GetFullName()),
                            tostring(brush.ImageSize.X), tostring(brush.ImageSize.Y), tostring(brush.DrawAs)))
                    end)
                    -- Eenmalig: hoe tekent de Fazwatch zelf zijn kaartplaatje? Tint, kleur, textuurinstellingen.
                    if not hud.loggedGameImage then
                        hud.loggedGameImage = true
                        pcall(function()
                            local game = FindFirstOf("FazwatchMapUI_C").minimap00
                            local c = game.ColorAndOpacity
                            local t = game.Brush.TintColor.SpecifiedColor
                            print(("[FnafSBTrainer] Minimap game image: color=(%.2f %.2f %.2f %.2f) tint=(%.2f %.2f %.2f %.2f) draw=%s opacity=%s visible=%s\n")
                                :format(c.R, c.G, c.B, c.A, t.R, t.G, t.B, t.A, tostring(game.Brush.DrawAs),
                                    tostring(game.RenderOpacity), tostring(game:GetVisibility())))
                        end)
                        pcall(function()
                            print(("[FnafSBTrainer] Minimap texture settings: compression=%s srgb=%s group=%s size=%s x %s\n")
                                :format(tostring(texture.CompressionSettings), tostring(texture.SRGB), tostring(texture.LODGroup),
                                    tostring(texture:Blueprint_GetSizeX()), tostring(texture:Blueprint_GetSizeY())))
                        end)
                        pcall(function()
                            local c = hud.image.ColorAndOpacity
                            print(("[FnafSBTrainer] Minimap own image: color=(%.2f %.2f %.2f %.2f) opacity=%s visible=%s\n")
                                :format(c.R, c.G, c.B, c.A, tostring(hud.image.RenderOpacity), tostring(hud.image:GetVisibility())))
                        end)
                    end
                    ui.SetLabelText(hud.caption, ((path:match("minimaps_([%w]+)") or "Map"):gsub("Floor", "FLOOR ")))
                else
                    ui.SetLabelText(hud.caption, "Open the Fazwatch map once to load it")
                end
            end
        end
        hud.scan = (hud.scan + 1) % 40

        local whole = menu.Get("minimap", "whole") == true
        local range = (tonumber(menu.Get("minimap", "range")) or 60) * 100
        local mapWidth, mapHeight = bounds.right - bounds.left, bounds.bottom - bounds.top
        local perUnit = whole and size / mapWidth or size / range
        local displayWidth, displayHeight = mapWidth * perUnit, mapHeight * perUnit
        -- Gemeten tegen de Fazwatch-kaart: de wereld loopt andersom over het plaatje. Hoge X staat
        -- links, hoge Y bovenaan (op de kaart wijst "boven" dus naar +Y, yaw 90).
        local u, v = (bounds.right - here.X) / mapWidth, (bounds.bottom - here.Y) / mapHeight
        local yaw = controller:GetControlRotation().Yaw
        local rotate = menu.Get("minimap", "rotate") ~= false and not whole
        -- Kaart draaien zodat de kijkrichting naar boven wijst (of noord boven en de pijl draait).
        -- Hele kaart: alles in beeld, niet gedraaid; de pijl staat op jouw plek op de kaart.
        local angle = rotate and (90 - yaw) or 0
        local originX, originY = center, center
        if whole then originX, originY = u * size, v * size end
        hud.imageSlot:SetOffsets({ Left = originX - u * displayWidth, Top = originY - v * displayHeight,
            Right = displayWidth, Bottom = displayHeight })
        hud.image:SetRenderTransformPivot({ X = u, Y = v })
        hud.image:SetRenderTransformAngle(angle)
        hud.arrow:SetRenderTransformAngle(rotate and 0 or (yaw - 90))
        hud.arrowSlot:SetOffsets({ Left = originX - 9, Top = originY - 12, Right = 18, Bottom = 22 })
        if not hud.loggedPosition then
            hud.loggedPosition = true
            print(("[FnafSBTrainer] Minimap position: world=(%.0f, %.0f) map=(%.3f, %.3f)\n"):format(here.X, here.Y, u, v))
        end

        local radians = math.rad(angle)
        local cosA, sinA = math.cos(radians), math.sin(radians)
        local seen = {}
        for id, entry in pairs(hud.actors) do
            local actor = entry.actor
            if valid(actor) and sameWorld(actor, pawn) and not actor.bHidden then
                seen[id] = true
                local there = actor:K2_GetActorLocation()
                local dx, dy = (here.X - there.X) * perUnit, (here.Y - there.Y) * perUnit
                local x, y = dx * cosA - dy * sinA, dx * sinA + dy * cosA
                local outside = false
                local dot = dotFor(id, entry)
                if not whole then
                    local reach = math.sqrt(x * x + y * y)
                    local limit = center - dot.size / 2 - 2
                    outside = reach > limit
                    if outside then x, y = x / reach * limit, y / reach * limit end
                end
                dot.slot:SetOffsets({ Left = originX + x - dot.size / 2, Top = originY + y - dot.size / 2,
                    Right = dot.size, Bottom = dot.size })
                dot.widget:SetRenderOpacity(outside and .45 or 1)
            end
        end
        for id, dot in pairs(hud.dots) do
            if not seen[id] then dot.widget:RemoveFromParent(); hud.dots[id] = nil end
        end

        local place = placements[menu.Get("minimap", "position")] or placements.topLeft
        if hud.placement ~= place then
            hud.placement = place
            hud.frameSlot:SetAnchors({ Minimum = place.anchor, Maximum = place.anchor })
            hud.frameSlot:SetAlignment(place.anchor)
            hud.frameSlot:SetPosition(place.position)
        end
    end

    local function tick()
        if not enabled then return end
        if not gameReady() then clear(); return end
        local ok, reason = pcall(update)
        if not ok then
            enabled = false
            clear()
            menu.Set("minimap", "show", false)
            report("Minimap: " .. tostring(reason))
        end
    end

    register("hudLook", "HUD appearance", "World", {
        number("opacity", "HUD opacity in % (20-100): compass, minimap, distance HUD and battery bars", 70, 20, 100),
    })

    register("minimap", "Minimap", "World", {
        { type = "checkbox", id = "show", label = "Show minimap with the Fazwatch map and animatronics",
            default = false, saveInProfile = true, onChange = function(on)
                enabled = on
                if not on then clear() end
            end },
        { type = "checkbox", id = "rotate", label = "Rotate the map with your view (off: north up)", default = true },
        { type = "checkbox", id = "whole", label = "Show the whole map (overview)", default = false },
        number("range", "Area shown in meters (20-200)", 60, 20, 200),
        { type = "dropdown", id = "position", label = "Position", default = "topLeft", options = {
            { label = "Top left", value = "topLeft" },
            { label = "Bottom center (above the distance HUD)", value = "center" }, { label = "Bottom left", value = "left" },
            { label = "Bottom right (above the battery bars)", value = "right" },
        } },
        { type = "label", id = "hint",
            label = "Open the Fazwatch map once on every floor: the trainer then learns which map belongs to which height." },
    })
    _G.FnafSBTrainerMinimapTick = tick
    LoopInGameThreadWithDelay(40, tick)
end

-- Richtkruis voor de Fazblaster. Het kruis staat waar de loop op richt (of, als je dat kiest,
-- in het midden van het scherm). Het is alleen zichtbaar zolang Gregory de Fazblaster
-- vasthoudt: het wapen bestaat, hangt aan de speler en is niet verborgen.
do
    local enabled, overlay, serial = false, nil, 0

    local ui = package.loaded["ModMenu.core.umg"]
    local palette = {
        red = rgba(1, .12, .16, 1), amber = rgba(1, .65, .06, 1), cyan = rgba(.05, .95, 1, 1),
        white = rgba(.92, .93, .97, 1),
    }
    local shadow = rgba(0, 0, 0, .65)

    local function clear()
        if overlay and valid(overlay.root) then overlay.root:RemoveFromParent() end
        overlay = nil
    end

    local function build(world)
        serial = serial + 1
        local name = "TrainerCrosshair_" .. serial
        local root = ui.Construct("/Script/UMG.UserWidget", world, name)
        local tree = ui.Construct("/Script/UMG.WidgetTree", root, name .. "_Tree")
        root.WidgetTree = tree
        local canvas = ui.Construct("/Script/UMG.CanvasPanel", tree, name .. "_Canvas")
        tree.RootWidget = canvas
        local box = ui.Construct("/Script/UMG.CanvasPanel", canvas, name .. "_Box")
        local slot = canvas:AddChildToCanvas(box)
        slot:SetAnchors({ Minimum = { X = .5, Y = .5 }, Maximum = { X = .5, Y = .5 } })
        slot:SetAlignment({ X = .5, Y = .5 })
        slot:SetPosition({ X = 0, Y = 0 })
        local parts = {}
        -- Per streep eerst een donkere rand, dan de gekleurde lijn: zo blijft hij overal zichtbaar.
        for index = 1, 10 do
            local line = ui.Construct("/Script/UMG.Border", box, name .. "_Part" .. index)
            parts[index] = { widget = line, slot = box:AddChildToCanvas(line) }
        end
        root:SetVisibility(3)
        box:SetVisibility(3)
        root:AddToViewport(83)
        overlay = { root = root, box = box, slot = slot, parts = parts, world = world:GetAddress(), shown = true }
    end

    -- Vier streepjes rond een open midden plus een stip, in een vak van 4 * size pixels.
    local function shape(size, color)
        if overlay.size == size and overlay.color == color then return end
        overlay.size, overlay.color = size, color
        local s, gap = size * 4, math.max(3, size * 0.45)
        local thick, length, c = math.max(2, size / 6), size, size * 2
        overlay.slot:SetSize({ X = s, Y = s })
        local bars = {
            { c - thick / 2, c - gap - length, thick, length }, -- boven
            { c - thick / 2, c + gap, thick, length },          -- onder
            { c - gap - length, c - thick / 2, length, thick }, -- links
            { c + gap, c - thick / 2, length, thick },          -- rechts
            { c - thick / 2, c - thick / 2, thick, thick },     -- stip
        }
        for index, bar in ipairs(bars) do
            local back, front = overlay.parts[index * 2 - 1], overlay.parts[index * 2]
            back.slot:SetOffsets({ Left = bar[1] - 1, Top = bar[2] - 1, Right = bar[3] + 2, Bottom = bar[4] + 2 })
            back.widget:SetBrushColor(shadow)
            front.slot:SetOffsets({ Left = bar[1], Top = bar[2], Right = bar[3], Bottom = bar[4] })
            front.widget:SetBrushColor(color)
        end
    end

    local function setShown(shown)
        if overlay.shown == shown then return end
        overlay.shown = shown
        overlay.box:SetVisibility(shown and 3 or 1)
    end

    -- De Fazblaster in de hand: het wapen hangt aan de speler en is niet verborgen.
    local function heldBlaster(pawn)
        local held = findBlaster(pawn)
        if not held then return nil end
        local parent = held:GetAttachParentActor()
        if not (valid(parent) and parent:GetAddress() == pawn:GetAddress()) then return nil end
        local hidden = false
        pcall(function() hidden = held.bHidden end)
        return not hidden and held or nil
    end

    local function update()
        local ready, pawn, controller = pcall(player)
        if not ready then clear(); return end
        local world = pawn:GetWorld()
        if not valid(world) then clear(); return end
        if not overlay or overlay.world ~= world:GetAddress() or not valid(overlay.root) then
            clear()
            build(world)
        end
        shape(tonumber(menu.Get("crosshair", "size")) or 10, palette[menu.Get("crosshair", "color")] or palette.red)
        local held = heldBlaster(pawn)
        setShown(held ~= nil)
        if not held then return end
        -- Het schot gaat naar het midden van het scherm (gemeten per schot). De loop zelf is geen
        -- goed richtpunt: de game tekent het wapen met een eigen kijkhoek (UseFOV).
        overlay.slot:SetPosition({ X = 0, Y = 0 })
    end

    local function setCrosshair(show)
        enabled = show
        if not show then clear() end
    end

    register("crosshair", "Fazblaster crosshair", "Equipment", {
        { type = "checkbox", id = "show", label = "Show crosshair while holding the Fazblaster", default = false,
            saveInProfile = true, onChange = setCrosshair },
        number("size", "Crosshair size", 10, 4, 30),
        { type = "dropdown", id = "color", label = "Crosshair color", default = "red", options = {
            { label = "Red", value = "red" }, { label = "Amber", value = "amber" },
            { label = "Cyan", value = "cyan" }, { label = "White", value = "white" },
        } },
    })

    local function tick()
        if not enabled then return end
        if not gameReady() then clear(); return end
        local ok, reason = pcall(update)
        if not ok then
            enabled = false
            clear()
            menu.Set("crosshair", "show", false)
            report("Crosshair: " .. tostring(reason))
        end
    end
    _G.FnafSBTrainerCrosshairTick = tick
    LoopInGameThreadWithDelay(50, tick)
end


-- Aim assist voor de Fazblaster: houdt Gregory de Fazblaster vast en is een animatronic binnen
-- de ingestelde afstand en in beeld (binnen de kijkhoek en zonder muur ertussen), dan draait de
-- camera naar zijn hoofd. De Fazblaster verlamt Chica, Roxy en Monty; overige robots staan
-- er alleen bij als je dat aanzet.
do
    local enabled, candidates, scan, logged = false, {}, 0, {}
    local lastSet, suspendUntil = nil, 0
    local headBones = { "head", "Head", "HeadSocket", "head_socket", "neck_01", "Neck" }
    local glamrocks = { [0] = true, [1] = true, [2] = true }
    local excluded = { [3] = true, [7] = true, [10] = true, [11] = true, [13] = true, [14] = true }

    local function acquire(pawn)
        local list = {}
        local others = menu.Get("aimAssist", "others") == true
        eachLoadedAI(pawn, function(actor, kind)
            if kind ~= nil and glamrocks[kind] then
                list[#list + 1] = { actor = actor, name = aiNames[kind] }
            elseif others and not (kind ~= nil and excluded[kind]) then
                local className = actor:GetClass():GetFName():ToString():lower()
                if not className:find("freddy", 1, true) and not className:find("gregory", 1, true) then
                    list[#list + 1] = { actor = actor, name = kind and aiNames[kind] or className }
                end
            end
        end)
        candidates = list
    end

    -- Plek van het hoofd: eerst een bot of socket in het skelet, anders 85% van de capsulehoogte.
    local function headOf(entry)
        local actor = entry.actor
        if entry.bone == nil then
            entry.bone = false
            pcall(function()
                local mesh = actor.Mesh
                for _, bone in ipairs(headBones) do
                    if mesh:DoesSocketExist(FName(bone)) then entry.bone = bone; break end
                end
            end)
            if not logged[entry.name] then
                logged[entry.name] = true
                print("[FnafSBTrainer] Aim assist " .. tostring(entry.name) .. ": aims at "
                    .. (entry.bone and ("bone " .. entry.bone) or "85% of its height") .. "\n")
            end
        end
        if entry.bone then
            local ok, point = pcall(function() return actor.Mesh:GetSocketLocation(FName(entry.bone)) end)
            if ok and point then return point end
        end
        local base = actor:K2_GetActorLocation()
        local half = 90
        pcall(function() half = actor.CapsuleComponent:GetScaledCapsuleHalfHeight() end)
        return { X = base.X, Y = base.Y, Z = base.Z + half * 0.7 }
    end

    local function normalize(angle)
        angle = angle % 360
        if angle > 180 then angle = angle - 360 end
        return angle
    end

    local function holdingBlaster(pawn)
        local gun = findBlaster(pawn)
        if not gun then return false end
        local parent = gun:GetAttachParentActor()
        if not (valid(parent) and parent:GetAddress() == pawn:GetAddress()) then return false end
        local hidden = false
        pcall(function() hidden = gun.bHidden end)
        return not hidden
    end

    local function rightMouseDown(controller)
        local ok, down = pcall(function()
            return controller:IsInputKeyDown({ KeyName = FName("RightMouseButton") })
                or controller:IsInputKeyDown({ KeyName = FName("Gamepad_LeftTrigger") })
        end)
        return ok and down == true
    end

    local function update()
        local ready, pawn, controller = pcall(player)
        if not ready then return end
        if not holdingBlaster(pawn) then scan = 0; lastSet = nil; return end -- alleen zoeken met de blaster in de hand
        if scan == 0 then acquire(pawn) end
        scan = (scan + 1) % 30 -- elke ~1 s opnieuw zoeken
        if menu.Get("aimAssist", "mouse") == true and not rightMouseDown(controller) then return end

        local range = (tonumber(menu.Get("aimAssist", "range")) or 10) * 100
        local cone = (tonumber(menu.Get("aimAssist", "cone")) or 60) / 2
        local camera = controller.PlayerCameraManager
        local eye = camera:GetCameraLocation()
        local view = controller:GetControlRotation()
        -- Loslaten: draait de speler zelf (de kijkrichting wijkt af van wat de aimbot vorige keer
        -- zette), dan 2 s niets doen. Zo kun je altijd wegkijken en wegrennen.
        local now = ue.GetGameplayStatics():GetRealTimeSeconds(pawn)
        if lastSet then
            local turned = math.abs(normalize(view.Yaw - lastSet.Yaw)) + math.abs(normalize(view.Pitch - lastSet.Pitch))
            lastSet = nil
            if turned > 1.5 then suspendUntil = now + 2 end
        end
        if now < suspendUntil then return end
        local best, bestScore
        for _, entry in ipairs(candidates) do
            local actor = entry.actor
            if valid(actor) and sameWorld(actor, pawn) and not actor.bHidden then
                local head = headOf(entry)
                local dx, dy, dz = head.X - eye.X, head.Y - eye.Y, head.Z - eye.Z
                local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
                if distance <= range and distance > 1 then
                    local yaw = math.deg(math.atan(dy, dx))
                    local pitch = math.deg(math.atan(dz, math.sqrt(dx * dx + dy * dy)))
                    local offYaw, offPitch = normalize(yaw - view.Yaw), normalize(pitch - view.Pitch)
                    local off = math.sqrt(offYaw * offYaw + offPitch * offPitch)
                    if off <= cone and controller:LineOfSightTo(actor, { X = 0, Y = 0, Z = 0 }, false) then
                        local score = off + distance / 100 -- liefst dichtbij het vizier en dichtbij
                        if not bestScore or score < bestScore then
                            best, bestScore = { yaw = yaw, pitch = pitch, offYaw = offYaw, offPitch = offPitch }, score
                        end
                    end
                end
            end
        end
        if not best then return end
        -- Snelheid 10 = direct op het doel, lager = vloeiend bijdraaien.
        local speed = math.max(1, math.min(10, tonumber(menu.Get("aimAssist", "speed")) or 6))
        local step = speed >= 10 and 1 or speed / 12
        lastSet = { Pitch = view.Pitch + best.offPitch * step, Yaw = view.Yaw + best.offYaw * step, Roll = view.Roll }
        controller:SetControlRotation(lastSet)
    end

    local function tick()
        if not enabled or not gameReady() or _G.FnafSBTrainerScopeActive then return end -- ingezoomd: niet rukken
        local ok, reason = pcall(update)
        if not ok then
            enabled = false
            menu.Set("aimAssist", "show", false)
            report("Aim assist: " .. tostring(reason))
        end
    end

    register("aimAssist", "Fazblaster aim assist", "Equipment", {
        { type = "checkbox", id = "show", label = "Aim at the head of a nearby animatronic while holding the Fazblaster",
            default = false, saveInProfile = true, onChange = function(on) enabled = on; scan = 0 end },
        row(number("range", "Distance in meters (2-30)", 10, 2, 30),
            number("cone", "Field of view in degrees (10-180)", 60, 10, 180)),
        number("speed", "Aim speed (1 = smooth, 10 = instant)", 6, 1, 10),
        { type = "checkbox", id = "mouse", label = "Only while holding the right mouse button", default = false,
            saveInProfile = true },
        { type = "checkbox", id = "others", label = "Also aim at other robots (Chica, Roxy and Monty are always on)",
            default = false, saveInProfile = true, onChange = function() scan = 0 end },
    })
    _G.FnafSBTrainerAimAssistTick = tick
    LoopInGameThreadWithDelay(33, tick)
end

-- Camera-alarm: staat er een animatronic in beeld van een camera in de HUD (of van de grote
-- feed), dan krijgt dat venster een rode rand met de naam. Zelfde gedrag als de doelmarkering:
-- eerst snel rood knipperen, daarna een vaste rand zolang hij in beeld is. Pas na 5 s uit beeld
-- knippert het opnieuw. "In beeld" = binnen 40 m, binnen de kijkhoek van de camera en geen muur
-- tussen camera en animatronic.
do
    local actors, scan = {}, 0
    local alertKinds = { [0] = true, [1] = true, [2] = true, [3] = true, [4] = true, [11] = true, [13] = true, [14] = true }
    local banner = {}
    local blinkFor, blinkStep, forgetAfter, reach = 1.2, .12, 5, 4000

    local function acquire(pawn)
        local list = {}
        eachLoadedAI(pawn, function(actor, kind)
            -- Alleen de echte animatronics geven een melding: Chica, Roxy, Monty, Vanessa/Vanny,
            -- DJ Music Man, Sun/Moon, Headless Freddy en Mimic. Gewone robots (S.T.A.F.F.-bots,
            -- endo's, M.X.E.S., Map Bot, Mask Bot en onbekende robots) niet.
            if not (kind ~= nil and alertKinds[kind]) then return end
            list[#list + 1] = { actor = actor, name = aiNames[kind] }
        end)
        actors = list
    end

    local function dot(a, b) return a.X * b.X + a.Y * b.Y + a.Z * b.Z end

    -- Namen van de animatronics die deze camera nu ziet.
    local function spotted(entry, pawn)
        local component = entry.captures and entry.captures[1]
        if not valid(component) or not valid(entry.camera) then return {} end
        local origin = component:K2_GetComponentLocation()
        local forward, right, up = component:GetForwardVector(), component:GetRightVector(), component:GetUpVector()
        local fov = 90
        pcall(function() fov = component.FOVAngle end)
        local spread = math.tan(math.rad(fov / 2))
        local names, seen = {}, {}
        for _, target in ipairs(actors) do
            local actor = target.actor
            if valid(actor) and sameWorld(actor, pawn) and not actor.bHidden then
                local point = actor:K2_GetActorLocation()
                local delta = { X = point.X - origin.X, Y = point.Y - origin.Y, Z = point.Z - origin.Z }
                local ahead = dot(delta, forward)
                if ahead > 50 and ahead < reach and math.abs(dot(delta, right)) <= ahead * spread
                    and math.abs(dot(delta, up)) <= ahead * spread * 0.75 then
                    local distance = math.sqrt(dot(delta, delta))
                    local hit, color = {}, { R = 0, G = 0, B = 0, A = 0 }
                    local blocked = ue.GetKismetSystemLibrary():LineTraceSingle(entry.camera, origin, point, 0, false,
                        { entry.camera, actor }, 0, hit, true, color, color, 0)
                    -- Geraakt vlak voor het doel telt als zicht (bijvoorbeeld de animatronic zelf).
                    if not blocked or (type(hit.Distance) == "number" and hit.Distance >= distance - 120) then
                        if not seen[target.name] then
                            seen[target.name] = true
                            names[#names + 1] = target.name
                        end
                    end
                end
            end
        end
        return names
    end

    local function setAlert(entry, shown, opacity, text)
        local alert = entry.alert
        if not alert then return end
        if alert.shown ~= shown then
            alert.shown = shown
            for _, strip in ipairs(alert.strips) do strip:SetVisibility(shown and 3 or 1) end
            alert.label:SetVisibility(shown and 3 or 1)
        end
        if shown then
            for _, strip in ipairs(alert.strips) do strip:SetRenderOpacity(opacity) end
            if alert.text ~= text then
                alert.text = text
                package.loaded["ModMenu.core.umg"].SetLabelText(alert.label, text)
            end
        end
    end

    local function entries()
        local list = {}
        if cameraPreview then list[1] = cameraPreview end
        for _, entry in ipairs(cameraHud) do list[#list + 1] = entry end
        return list
    end

    -- Elke 0,5 s zoeken wie er in beeld is.
    local function detect()
        local list = entries()
        if #list == 0 or menu.Get("hudCameras", "spotAlert") == false then
            for _, entry in ipairs(list) do entry.seenNames = nil end
            banner.active = nil
            return
        end
        local ok, pawn = pcall(player)
        if not ok then return end
        if scan == 0 then acquire(pawn) end
        scan = (scan + 1) % 4 -- elke 2 s de lijst met animatronics vernieuwen
        local now = ue.GetGameplayStatics():GetRealTimeSeconds(pawn)
        for _, entry in ipairs(list) do
            local found, names = pcall(spotted, entry, pawn)
            names = found and names or {}
            if #names > 0 then
                local wasSeen = entry.seenNames ~= nil
                entry.seenNames = table.concat(names, ", "):upper()
                if not entry.lastSpotted or now - entry.lastSpotted > forgetAfter then entry.spotStart = now end
                -- Elke keer dat de camera vergroot (opnieuw in beeld): melding onder het kompas.
                if not wasSeen then
                    banner.text = ("%s ON CAMERA %s"):format(entry.seenNames, tostring(entry.label):upper())
                    banner.start = now
                end
                entry.lastSpotted = now
            else
                entry.seenNames = nil
            end
        end
        -- De melding blijft staan zolang een camera vergroot is, met de actuele namen.
        banner.active = nil
        for _, entry in ipairs(list) do
            if entry.seenNames then
                banner.active = true
                if not banner.start or now - banner.start >= 3 then
                    banner.text = ("%s ON CAMERA %s"):format(entry.seenNames, tostring(entry.label):upper())
                end
                break
            end
        end
    end

    -- Melding bovenin (onder het kompas): een eigen schermvullende widget met één tekstregel.
    local bannerFor = 3
    local function showBanner(pawn, now)
        local visible = banner.start ~= nil and (now - banner.start < bannerFor or banner.active == true)
        if not visible then
            if banner.widget and valid(banner.widget) and banner.shown then
                banner.widget:SetVisibility(1)
                banner.shown = false
            end
            return
        end
        local world = pawn:GetWorld()
        local ui = package.loaded["ModMenu.core.umg"]
        if not (banner.widget and valid(banner.widget)) or banner.world ~= world:GetAddress() then
            if banner.widget and valid(banner.widget) then banner.widget:RemoveFromParent() end
            banner.serial = (banner.serial or 0) + 1
            local name = "TrainerCameraBanner_" .. banner.serial
            local widget = ui.Construct("/Script/UMG.UserWidget", world, name)
            local tree = ui.Construct("/Script/UMG.WidgetTree", widget, name .. "_Tree")
            widget.WidgetTree = tree
            local canvas = ui.Construct("/Script/UMG.CanvasPanel", tree, name .. "_Canvas")
            tree.RootWidget = canvas
            local back = ui.Construct("/Script/UMG.Border", canvas, name .. "_Back")
            local backSlot = canvas:AddChildToCanvas(back)
            backSlot:SetAnchors({ Minimum = { X = .5, Y = 0 }, Maximum = { X = .5, Y = 0 } })
            backSlot:SetAlignment({ X = .5, Y = 0 })
            backSlot:SetSize({ X = 520, Y = 34 })
            backSlot:SetPosition({ X = 0, Y = 140 })
            back:SetBrushColor(rgba(.02, .005, .01, .85))
            local label = ui.Construct("/Script/UMG.TextBlock", canvas, name .. "_Text")
            local labelSlot = canvas:AddChildToCanvas(label)
            labelSlot:SetAnchors({ Minimum = { X = .5, Y = 0 }, Maximum = { X = .5, Y = 0 } })
            labelSlot:SetAlignment({ X = .5, Y = 0 })
            labelSlot:SetSize({ X = 520, Y = 30 })
            labelSlot:SetPosition({ X = 0, Y = 144 })
            ui.StyleText(label, 17, neon.rec)
            label:SetJustification(1)
            widget:SetVisibility(3)
            widget:AddToViewport(88)
            banner.widget, banner.label, banner.world, banner.text_shown = widget, label, world:GetAddress(), nil
            banner.shown = true
        end
        if not banner.shown then banner.widget:SetVisibility(3); banner.shown = true end
        if banner.text_shown ~= banner.text then
            banner.text_shown = banner.text
            ui.SetLabelText(banner.label, banner.text)
        end
        local elapsed = now - banner.start
        banner.widget:SetRenderOpacity(elapsed < blinkFor and (math.floor(elapsed / blinkStep) % 2 == 0 and 1 or .2) or 1)
    end

    -- Elke 60 ms de rand tekenen, zodat het knipperen even snel is als bij de doelmarkering.
    -- Vensters zijn half doorzichtig (instelling), behalve als er een animatronic in beeld is.
    local function paint()
        local list = entries()
        local ok, pawn = pcall(player)
        if not ok then return end
        -- Tijdens het laden: camera-vensters en melding verbergen.
        local ready = gameReady()
        for _, entry in ipairs(list) do
            if entry.hiddenForLoad ~= not ready and valid(entry.widget) then
                entry.hiddenForLoad = not ready
                entry.widget:SetVisibility(ready and 3 or 1)
            end
        end
        if not ready then
            if banner.widget and valid(banner.widget) and banner.shown then
                banner.widget:SetVisibility(1)
                banner.shown = false
            end
            return
        end
        local now = ue.GetGameplayStatics():GetRealTimeSeconds(pawn)
        pcall(showBanner, pawn, now)
        if #list == 0 then return end
        local base = math.max(20, math.min(100, tonumber(menu.Get("hudCameras", "opacity")) or 75)) / 100
        for _, entry in ipairs(list) do
            local seen = entry.seenNames ~= nil and entry.spotStart ~= nil
            if seen then
                -- Knippert zolang de animatronic in beeld is: eerst 2 s snel, daarna rustiger.
                local elapsed = now - entry.spotStart
                local step = elapsed < 2 and blinkStep or .4
                local opacity = math.floor(elapsed / step) % 2 == 0 and 1 or .1
                pcall(setAlert, entry, true, opacity, entry.seenNames)
            else
                pcall(setAlert, entry, false)
            end
            -- Groter worden bij een animatronic in beeld, vloeiend in een paar stappen.
            if entry.frame and valid(entry.frame) then
                local small = hudIdleScale()
                if entry.placedScale ~= small then pcall(placeHudCamera, entry, pawn) end
                local goal = seen and 1 or small
                local current = entry.scale or small
                if math.abs(goal - current) > .005 then
                    current = current + (goal - current) * .35
                    if math.abs(goal - current) <= .005 then current = goal end
                end
                if entry.scale ~= current then
                    entry.scale = current
                    entry.frame:SetRenderScale({ X = current, Y = current })
                    -- Een vergroot venster komt boven de andere te liggen.
                    if seen ~= entry.raised then
                        entry.raised = seen
                        pcall(function()
                            entry.widget:RemoveFromParent()
                            entry.widget:AddToViewport(seen and 87 or 85)
                        end)
                    end
                end
            end
            local windowOpacity = seen and 1 or base
            if entry.windowOpacity ~= windowOpacity and valid(entry.widget) then
                entry.windowOpacity = windowOpacity
                entry.widget:SetRenderOpacity(windowOpacity)
            end
        end
    end

    _G.FnafSBTrainerSpotDetectTick = function() pcall(detect) end
    _G.FnafSBTrainerSpotPaintTick = function() pcall(paint) end
    LoopInGameThreadWithDelay(500, _G.FnafSBTrainerSpotDetectTick)
    LoopInGameThreadWithDelay(60, _G.FnafSBTrainerSpotPaintTick)
end

local function refreshAnimatronics()
    local pawn = player()
    local list = {}
    local actors = {}
    eachLoadedAI(pawn, function(actor, index)
        local name = aiNames[index] or actor:GetFName():ToString():gsub("_C_%d+$", "")
        local id = actor:GetFullName()
        if not actors[id] then
            list[#list + 1] = { label = ("%s / %.1f m"):format(name, pawn:GetDistanceTo(actor) / 100), value = id }
            actors[id] = { actor = actor, name = name }
        end
    end)
    table.sort(list, function(a, b) return a.label < b.label end)
    local count = #list
    if count == 0 then list = { noAnimatronics[1] } end
    trackedAnimatronics = actors
    menu.SetOptions("aiManager", "actor", list, "")
    return ("%d loaded AI characters."):format(count)
end

local function selectedAnimatronic()
    local pawn = player()
    local match = trackedAnimatronics[menu.Get("aiManager", "actor")]
    if not match or not valid(match.actor) then error("Choose a loaded AI character first.", 0) end
    if not sameWorld(match.actor, pawn) then error("Refresh the list for this map.", 0) end
    return match, pawn
end

register("aiManager", "Loaded animatronics", "AI", {
    { type = "dropdown", id = "actor", label = "Loaded animatronics (type to filter)", searchable = true,
        options = noAnimatronics, default = "", maxVisible = 8 },
    row(button("refresh", "Refresh list", refreshAnimatronics),
        button("stop", "Stop chase", function()
            local match = selectedAnimatronic()
            match.actor:EndTrackToPlayer()
            local controller = match.actor:GetController()
            if valid(controller) then controller:StopMovement() end
            return "Chase stopped for " .. match.name .. "."
        end),
        button("move", "Bring to me", function()
            local match, pawn = selectedAnimatronic()
            local here, direction = pawn:K2_GetActorLocation(), pawn:GetActorForwardVector()
            local position = { X = here.X + 440 * direction.X, Y = here.Y + 440 * direction.Y, Z = here.Z + 120 }
            local hit = floorPoint(pawn, position, 750)
            teleportActor(match.actor, hit, pawn:K2_GetActorRotation().Yaw)
            return "Moved: " .. match.name
        end)),
})

local function rabbit()
    if player():GetPlayerPawnType() ~= 5 then error("Load a Ruin chapter as Cassie.", 0) end
    return subsystem("AIDLC_RabbitSystem", true)
end

register("rabbit", "M.X.E.S. and AR", "Ruin", {
    systemToggle("rabbit", "soft", "Fewer scares outside AR", rabbit,
        "GetSoftJumpscareChance", "SetSoftJumpscareChance", 0),
    systemToggle("rabbit", "arSoft", "Fewer scares in AR", rabbit,
        "GetARSoftJumpscareChance", "SetARSoftJumpscareChance", 0),
    systemToggle("rabbit", "arSpawn", "Delay AR spawn", rabbit,
        "GetARSpawnTime", "SetARSpawnTime", 3600),
    systemToggle("rabbit", "arClose", "Zero nearby AR spawn chance", rabbit,
        "GetARSpawnCloseChance", "SetARSpawnCloseChance", 0),
    row(
        button("cancelAlert", "Stop pseudo alert", function() rabbit():StopPsuedoAlert() end),
        button("spawnTime", "Read spawn time", function()
            return ("Spawn time: %.1f s"):format(rabbit():GetRemainingSpawnTime())
        end)
    ),
})

local function maskSystem()
    if player():GetPlayerPawnType() ~= 5 then error("Load a Ruin chapter as Cassie.", 0) end
    return subsystem("TeleportationSubsystem", true)
end

register("mask", "V.A.N.N.I. mask", "Ruin", {
    flag("mask", "restrictions", "Disable mask restrictions", maskSystem, "bDisableRestrictions"),
    row(button("swap", "Switch AR / real world", function()
        local pawn = player()
        local teleport = maskSystem()
        if pawn.SecurityMaskObtained ~= true then error("Collect the V.A.N.N.I. mask first.", 0) end
        if teleport.bIsTeleporting then error("Wait until the transition is finished.", 0) end
        if not teleport.bDisableRestrictions and not teleport:CanTeleport() then
            error("The game blocks the mask switch here.", 0)
        end
        teleport:ForceTeleport()
        return "Mask switch started."
    end), button("status", "Mask status", function()
        return maskSystem():IsPlayerInNormal() and "Cassie is in the real world." or "Cassie is in AR."
    end)),
})

register("mxes", "M.X.E.S. timers", "Ruin", {
    row(button("pause", "Pause", function() rabbit():PauseTimers() end),
        button("resume", "Resume", function() rabbit():UnpauseTimers() end)),
    systemToggle("mxes", "spawn", "Delay spawn outside AR", rabbit,
        "GetSpawnTime", "SetSpawnTime", 3600),
    systemToggle("mxes", "close", "Zero nearby spawn chance outside AR", rabbit,
        "GetSpawnCloseChance", "SetSpawnCloseChance", 0),
})

local function nameInput(section, id)
    local value = tostring(menu.Get(section, id) or "")
    if #value > 120 or not value:match("^[%w_%.%-]+$") then
        error("Enter a valid internal ID.", 0)
    end
    return FName(value)
end

local itemCategories = {
    [1] = "Message", [2] = "Equipment", [3] = "Food", [4] = "Toy",
    [5] = "Trophy", [6] = "Found items", [7] = "Character",
    [8] = "Clothing", [9] = "Security badge", [10] = "Party Pass",
    [11] = "Retro CD", [12] = "Ruin", [13] = "Ruin real", [14] = "Ruin AR",
}
local emptyItems = { { label = "Choose a collectible", value = "" } }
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
                    label = entry.label .. " / " .. entry.category .. (entry.owned and " / Owned" or ""),
                    value = entry.value,
                }
                current[entry.value] = entry
            end
        end
    end
    if #options > 1 then table.remove(options, 1) end
    local previous = menu.Get("collectibles", "selected")
    menu.SetOptions("collectibles", "selected", options, current[previous] and previous or "")
    listedItems = current
    local message = ("%d/%d collected. %d to go."):format(owned, total, total - owned)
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
                    add("message", id, displayText(data.Title, id), "Message", inv:HasMessage(name))
                end
            end)
        end)
        if not ok then print("[FnafSBTrainer] Message list: " .. tostring(message) .. "\n") end
    end

    table.sort(list, function(a, b)
        if a.label == b.label then return a.value < b.value end
        return a.label:lower() < b.label:lower()
    end)
    catalog = list
    local categoryOptions = { { label = "All categories", value = "" } }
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
    if not entry then error("Choose a collectible first.", 0) end
    local inv, name = inventory(), FName(entry.id)
    if entry.kind == "message" then
        if not inv:IsMessageValid(name) then error("This message is not available here.", 0) end
        if inv:HasMessage(name) then return "You already have this message." end
        inv:AwardMessage(name, true)
        if not inv:HasMessage(name) then error("The game did not add this message.", 0) end
    else
        if not inv:IsItemValid(name) then error("This item is not available here.", 0) end
        if inv:HasItem(name) then return "You already have this item." end
        inv:AwardItem(name, true)
        if not inv:HasItem(name) then error("The game did not add this item.", 0) end
    end
    refreshCollectibles()
    return "Added: " .. entry.label
end


-- Voegt het gekozen uitrustingsstuk toe aan de inventaris. De item-ID's verschillen per
-- gameversie, daarom zoekt de trainer in de itemtabel van de game op naam.
giveEquipment = function()
    local choice = menu.Get("equipment", "selected")
    local hints = ({
        blaster = { "fazerblaster", "fazblaster", "lasergun", "blaster" },
        fazcam = { "fazcam" },
        flashlight = { "flashlight" },
        fazwatch = { "fazwatch" },
    })[choice]
    if not hints then error("Choose equipment from the list first.", 0) end
    pcall(refreshCollectibles)
    -- Eerst alleen de categorie Equipment, daarna de rest (zonder passes).
    local match
    for _, equipmentOnly in ipairs({ true, false }) do
        for _, hint in ipairs(hints) do
            for _, entry in ipairs(catalog) do
                if entry.kind == "item" and (not equipmentOnly or entry.category == "Equipment")
                    and not entry.id:lower():find("pass", 1, true)
                    and (entry.id .. " " .. entry.label):lower():gsub("[^%w]", ""):find(hint, 1, true) then
                    match = entry
                    break
                end
            end
            if match then break end
        end
        if match then break end
    end
    if not match then error("This equipment is not a separate item in this game version.", 0) end
    local inv, name = inventory(), FName(match.id)
    print("[FnafSBTrainer] Give equipment " .. tostring(choice) .. " -> item " .. match.id .. "\n")
    if inv:HasItem(name) then return "You already have " .. match.label .. "." end
    inv:AwardItem(name, true)
    if not inv:HasItem(name) then error("The game did not add this item.", 0) end
    pcall(refreshCollectibles)
    return "Added: " .. match.label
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
        error("This pass is not a separate item in this game version or catalog.", 0)
    end
    local name = FName(match.id)
    if not inv:IsItemValid(name) then error("The game does not accept this pass.", 0) end
    if inv:HasItem(name) then return match.label .. " is already owned." end
    inv:AwardItem(name, true)
    if not inv:HasItem(name) then error("The pass could not be added to the inventory.", 0) end
    refreshCollectibles()
    return "Added: " .. match.label
end

register("collectibles", "Collectibles tracker", "Collectibles", {
    { type = "dropdown", id = "category", label = "Category and progress", searchable = true,
        options = { { label = "All categories", value = "" } }, default = "", maxVisible = 8,
        onChange = refreshCollectibleFilter },
    { type = "checkbox", id = "missing", label = "Missing items only", default = false,
        onChange = refreshCollectibleFilter },
    { type = "label", id = "count", label = "Load the list to see progress." },
    { type = "dropdown", id = "selected", label = "Collectibles (type to filter)", searchable = true,
        options = emptyItems, default = "", maxVisible = 10 },
    button("award", "Give selected item", awardCollectible),
    button("refresh", "Refresh list", refreshCollectibles),
})

register("mission", "Missions (test save)", "Progress", {
    { type = "textinput", id = "name", label = "Internal mission ID", default = "" },
    { type = "checkbox", id = "confirm", label = "Change the mission on this test save", default = false },
    button("complete", "Complete active mission", function()
        if not menu.Get("mission", "confirm") then error("Tick the test save option first.", 0) end
        local missions = subsystem("FNAFMissionSystem")
        local name = nameInput("mission", "name")
        if not missions:IsValidMission(name) or not missions:IsActiveMission(name) then
            error("This mission does not exist or is not active.", 0)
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
    if not appData then error("The local settings folder is not available.", 0) end
    return appData .. "/fnaf9/Saved/"
end

local locationHeader = "mvleest-code FNAFSB locations 1"
local emptyLocations = { { label = "No location selected", value = "" } }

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
        error("The location file is invalid.", 0)
    end
    local locations = {}
    for line in contents:gmatch("[^\n]+") do
        local map, name, x, y, z, yaw = line:match("^([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]+)$")
        x, y, z, yaw = tonumber(x), tonumber(y), tonumber(z), tonumber(yaw)
        if not validLocationName(name) or not finiteCoordinate(x) or not finiteCoordinate(y)
            or not finiteCoordinate(z) or not finiteCoordinate(yaw) then
            error("The location file contains an invalid entry.", 0)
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
    if #options > 1 then table.remove(options, 1) end -- de lege regel staat na het sorteren vooraan
    menu.SetOptions("locations", "saved", options, selected or "")
end

local function saveLocation()
    local pawn = player()
    local name = tostring(menu.Get("locations", "name") or ""):match("^%s*(.-)%s*$")
    if not validLocationName(name) then error("Enter a location name of at most 80 bytes.", 0) end
    local map = locationMap(pawn)
    local saved, path = readLocations()
    local position, yaw = location(pawn), pawn:K2_GetActorRotation().Yaw
    if not finiteCoordinate(position.X) or not finiteCoordinate(position.Y)
        or not finiteCoordinate(position.Z) or not finiteCoordinate(yaw) then
        error("This position cannot be saved.", 0)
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
    if #data > 65536 then error("The location list is full.", 0) end
    writeSettings(path, data)
    refreshLocations(locations, map, name)
    return "Location saved: " .. name
end

local function teleportToLocation()
    local pawn = player()
    local map, name = locationMap(pawn), menu.Get("locations", "saved")
    if not validLocationName(name) then error("Choose a saved location first.", 0) end
    for _, mark in ipairs(readLocations()) do
        if mark.map == map and mark.name == name then
            pawn:TeleportPlayer(mark.position, mark.yaw)
            return "Teleported to " .. name
        end
    end
    error("This location does not belong to the current map.", 0)
end

register("locations", "Saved locations", "World", {
    row(
        { type = "textinput", id = "name", label = "Location name", default = "", fill = false, fieldWidth = 210 },
        button("save", "Save here", saveLocation)
    ),
    { type = "dropdown", id = "saved", label = "Locations on this map", searchable = true,
        options = emptyLocations, default = "", maxVisible = 8 },
    button("teleport", "Go to location", teleportToLocation),
})

-- Automatisch verder met de laatste save bij het opstarten (scheelt het menu bij het testen).
-- De keuze staat in een eigen bestand, want de gewone instellingen komen pas terug in een save.
-- In het hoofdmenu roept de trainer het save-systeem van de game aan (AsyncLoadGameLastLoaded),
-- net als "Continue". Elke spelstart hooguit één keer.
do
    local flagPath = settingsDirectory() .. "mvleest-autocontinue.txt"
    local state = { done = false, started = os.clock(), menuSince = nil, seen = {}, tried = 0 }
    local function enabledOnDisk()
        local file = io.open(flagPath, "rb")
        if file then file:close() return true end
        return false
    end
    local function setEnabled(on)
        if on then
            local file = io.open(flagPath, "wb")
            if file then file:write("1\n") file:close() end
        else
            os.remove(flagPath)
        end
    end
    local function menuWidget()
        local found
        for _, widget in ipairs(FindAllOf("UserWidget") or {}) do
            pcall(function()
                local name = widget:GetClass():GetFName():ToString()
                if name == "TitleUI_C" and widget:IsInViewport() then
                    found = widget
                    if not state.seen[name] then
                        state.seen[name] = true
                        local names = {}
                        widget:GetClass():ForEachFunction(function(fn)
                            local fname = fn:GetFName():ToString()
                            local lower = fname:lower()
                            if lower:find("continue", 1, true) or lower:find("load", 1, true) then names[#names + 1] = fname end
                        end)
                        print("[FnafSBTrainer] Auto continue, title menu functions: " .. table.concat(names, ", ") .. string.char(10))
                    end
                end
            end)
        end
        return found
    end
    local function tick()
        if state.done then return end
        if os.clock() - state.started > 300 then state.done = true return end
        if not enabledOnDisk() then state.done = true return end
        if pcall(player) then state.done = true return end -- al in een spel
        if os.clock() < (state.nextCheck or 0) then return end
        state.nextCheck = os.clock() + 1
        local widget = menuWidget()
        if not widget then state.menuSince = nil return end
        state.menuSince = state.menuSince or os.clock()
        if os.clock() - state.menuSince < 2 then return end
        if state.tried > 0 and os.clock() - state.lastTry < 15 then return end
        if state.tried >= 2 then state.done = true return end
        state.tried, state.lastTry = state.tried + 1, os.clock()
        local system = FindFirstOf("FNAFSaveGameSystem")
        if not valid(system) then
            print("[FnafSBTrainer] Auto continue: no save system found" .. string.char(10))
            return
        end
        local hasSave = true
        pcall(function() hasSave = system:HasSaveData() end)
        if not hasSave then
            print("[FnafSBTrainer] Auto continue: no save to continue" .. string.char(10))
            state.done = true
            return
        end
        local ok, problem = pcall(function() system:AsyncLoadGameLastLoaded() end)
        print(("[FnafSBTrainer] Auto continue: loading the last save from %s (%s)\n"):format(
            widget:GetClass():GetFName():ToString(), ok and "ok" or tostring(problem)))
    end
    register("autoContinue", "Game start", "World", {
        { type = "checkbox", id = "show", label = "Continue the last save automatically when the game starts",
            default = enabledOnDisk(), onChange = setEnabled },
    })
    LoopInGameThreadWithDelay(100, function() pcall(tick) end)
end

local profileHeader = "mvleest-code FNAFSB profile 1"

do
    local autoControls = {}
    -- Walk through walls niet automatisch terugzetten: na het laden zet de game de vliegmodus
    -- terug naar lopen terwijl de botsing uit blijft, en dan val je door de vloer.
    local neverRestore = { ["player.collision"] = true }
    for _, control in ipairs(profileControls) do
        if not neverRestore[control.profileKey] then autoControls[#autoControls + 1] = control end
    end
    for _, key in ipairs({ "distanceHud", "targetHud" }) do
        local section = key
        autoControls[#autoControls + 1] = { section = section, id = "show", profileKey = section .. ".show" }
    end
    -- Getallen en keuzes die ook bewaard worden: { sectie, id, min, max } of { sectie, id, { keuzes } }.
    local savedValues = {
        { "targetHud", "size", 8, 40 }, { "targetHud", "duration", 300, 2000 },
        { "targetHud", "color", { "red", "amber", "cyan" } },
        { "hudCameras", "autoCount", 1, 6 }, { "hudCameras", "opacity", 20, 100 }, { "hudCameras", "size", 50, 100 },
        { "cameraLook", "brightness", 0, 10 }, { "cameraLook", "fps", 1, 30 },
        { "crosshair", "size", 4, 30 },
        { "crosshair", "color", { "red", "amber", "cyan", "white" } },
        { "edgeWarning", "range", 5, 40 },
        { "hudLook", "opacity", 20, 100 }, { "minimap", "range", 20, 200 }, { "minimap", "position", { "topLeft", "center", "left", "right" } },
        { "aimAssist", "range", 2, 30 }, { "aimAssist", "cone", 10, 180 }, { "aimAssist", "speed", 1, 10 },
        { "vision", "strength", 1, 8 }, { "vision", "range", 5, 60 }, { "vision", "palette", { "whiteHot", "ironbow", "rainbow" } },
        { "rapidFire", "rate", 1, 20 }, { "blasterScope", "zoom", 2, 20 }, { "blasterScope", "vision", { "off", "night", "thermal" } },
        { "blasterSkin", "skin", { "off", "chicken", "brush", "cat", "sniper", "roll", "smg", "glock" } }, { "blasterSkin", "size", 50, 200 },
        { "blasterSkin", "x", -40, 40 }, { "blasterSkin", "y", -40, 40 }, { "blasterSkin", "z", -40, 40 },
        { "flashlightBoost", "brightness", 100, 500 }, { "flashlightBoost", "range", 100, 300 }, { "flashlightBoost", "cone", 0, 80 },
    }
    local header = "mvleest-code FNAFSB autosettings 1"
    local filePath = settingsDirectory() .. "mvleest-autosettings.txt"
    local restored, lastSaved, retry = false, nil, 0

    local function snapshot()
        local lines = { header }
        for _, control in ipairs(autoControls) do
            if menu.Get(control.section, control.id) == true then lines[#lines + 1] = control.profileKey end
        end
        for _, setting in ipairs(savedValues) do
            local value = tostring(menu.Get(setting[1], setting[2]) or "")
            if value:match("^[%w_]+$") then lines[#lines + 1] = setting[1] .. "." .. setting[2] .. "=" .. value end
        end
        return table.concat(lines, "\n") .. "\n"
    end

    local function restore()
        local file = io.open(filePath, "rb") or io.open(filePath .. ".bak", "rb")
        if not file then restored = true; return end
        local data = file:read(8193) or ""
        file:close()
        local fileHeader, contents = data:match("^([^\n]+)\n(.*)$")
        if #data > 8192 or fileHeader ~= header then error("Saved trainer settings are invalid.", 0) end
        local enabled, values = {}, {}
        for line in contents:gmatch("[^\n]+") do
            local key, value = line:match("^([%w_]+%.[%w_]+)=([%w_]+)$")
            if key then values[key] = value
            elseif line:match("^[%w_]+%.[%w_]+$") then enabled[line] = true
            else error("Saved trainer settings are invalid.", 0) end
        end
        for _, setting in ipairs(savedValues) do
            local raw = values[setting[1] .. "." .. setting[2]]
            local number = tonumber(raw)
            if type(setting[3]) == "number" and number and number >= setting[3] and number <= setting[4] then
                menu.Set(setting[1], setting[2], number)
            elseif type(setting[3]) == "table" and raw then
                for _, allowed in ipairs(setting[3]) do
                    if raw == allowed then menu.Set(setting[1], setting[2], raw) end
                end
            end
        end
        for _, control in ipairs(autoControls) do
            if enabled[control.profileKey] then
                if control.onChange then
                    menu.Set(control.section, control.id, true)
                    local ok, message = pcall(control.onChange, true)
                    if not ok then
                        menu.Set(control.section, control.id, false)
                        print("[FnafSBTrainer] Auto restore " .. control.profileKey .. ": " .. tostring(message) .. "\n")
                    end
                else
                    menu.Set(control.section, control.id, true)
                    -- HUD controls are registered separately and use their normal callbacks.
                    local section = control.section
                    if section == "distanceHud" then _G.FnafSBTrainerRestoreDistanceHud(true) end
                    if section == "targetHud" then _G.FnafSBTrainerRestoreTargetHud(true) end
                end
            end
        end
        restored = true
        lastSaved = snapshot()
        print("[FnafSBTrainer] Saved trainer settings restored.\n")
    end

    local function tick()
        local ok = pcall(player)
        if not ok then return end
        if not restored then
            local loaded, message = pcall(restore)
            if not loaded then
                restored = true
                lastSaved = snapshot()
                print("[FnafSBTrainer] Loading saved settings failed: " .. tostring(message) .. "\n")
            end
            return
        end
        local data = snapshot()
        if data ~= lastSaved then
            if retry > 0 then retry = retry - 1; return end
            local saved, message = pcall(writeSettings, filePath, data)
            if saved then lastSaved = data
            else
                retry = 5
                print("[FnafSBTrainer] Saving settings failed: " .. tostring(message) .. "\n")
            end
        end
    end
    _G.FnafSBTrainerAutoSettingsTick = tick
    LoopInGameThreadWithDelay(2000, tick)
end

local function validProfileName(name)
    return type(name) == "string" and #name >= 1 and #name <= 40 and name:match("^[%w_%-]+$") ~= nil
end

local function profileFile(name)
    return settingsDirectory() .. "mvleest-profile-" .. name .. ".txt"
end

local function profilePath(name)
    name = name or tostring(menu.Get("profiles", "name") or "")
    if not validProfileName(name) then
        error("Use 1-40 letters, digits, dashes or underscores.", 0)
    end
    return profileFile(name), name
end

-- Lua kan geen map uitlezen, daarom houdt de trainer een lijst met profielnamen bij.
-- Alleen namen waarvan het bestand nog bestaat komen in het menu.
local function profileIndexPath()
    return settingsDirectory() .. "mvleest-profiles.txt"
end

local function exists(path)
    local file = io.open(path, "rb")
    if file then file:close() end
    return file ~= nil
end

local function readProfileNames()
    local names, seen = {}, {}
    local function add(name)
        if validProfileName(name) and not seen[name:lower()] and exists(profileFile(name)) then
            seen[name:lower()] = true
            names[#names + 1] = name
        end
    end
    local file = io.open(profileIndexPath(), "rb")
    if file then
        local data = file:read(16384) or ""
        file:close()
        for line in data:gmatch("[^\r\n]+") do add(line) end
    end
    add("default") -- profielen van voor de lijst
    table.sort(names, function(a, b) return a:lower() < b:lower() end)
    return names
end

local function writeProfileNames(names)
    writeSettings(profileIndexPath(), table.concat(names, "\n") .. "\n")
end

local noProfiles = { { label = "No saved profiles yet", value = "" } }

local function refreshProfiles(selected)
    local options = {}
    for _, name in ipairs(readProfileNames()) do options[#options + 1] = { label = name, value = name } end
    if #options == 0 then options = noProfiles end
    menu.SetOptions("profiles", "saved", options, selected or "")
    return #options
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
    local names = readProfileNames()
    local known = false
    for _, existing in ipairs(names) do known = known or existing:lower() == name:lower() end
    if not known then names[#names + 1] = name end
    writeProfileNames(names)
    refreshProfiles(name)
    return "Profile " .. name .. " saved."
end

local function loadProfile(chosen)
    player()
    local path, name = profilePath(chosen)
    local file = io.open(path, "rb") or io.open(path .. ".bak", "rb")
    if not file then error("Profile " .. name .. " does not exist yet.", 0) end
    local data = file:read(8193) or ""
    file:close()
    if #data > 8192 then error("The profile file is too large.", 0) end
    local header, contents = data:match("^([^\n]+)\n(.*)$")
    if header ~= profileHeader then error("Unknown profile file.", 0) end

    local enabled = {}
    for entry in contents:gmatch("[^\n]+") do
        if not entry:match("^[%w_]+%.[%w_]+$") then error("The profile file is invalid.", 0) end
        enabled[entry] = true
    end
    local failed = 0
    for _, control in ipairs(profileControls) do
        local desired = enabled[control.profileKey] == true
        if (menu.Get(control.section, control.id) == true) ~= desired then
            menu.Set(control.section, control.id, desired)
            if control.onChange then control.onChange(desired) end
            if (menu.Get(control.section, control.id) == true) ~= desired then failed = failed + 1 end
        end
    end
    pcall(menu.Set, "profiles", "name", name)
    if failed > 0 then
        return ("Profile %s loaded. %d options were not available."):format(name, failed)
    end
    return "Profile " .. name .. " loaded."
end

local function deleteProfile()
    local chosen = menu.Get("profiles", "saved")
    local path, name = profilePath(validProfileName(chosen) and chosen or nil)
    if not exists(path) then error("Profile " .. name .. " does not exist.", 0) end
    local removed, reason = os.remove(path)
    if not removed then error(tostring(reason), 0) end
    os.remove(path .. ".bak")
    local names = {}
    for _, existing in ipairs(readProfileNames()) do
        if existing:lower() ~= name:lower() then names[#names + 1] = existing end
    end
    writeProfileNames(names)
    refreshProfiles()
    return "Profile " .. name .. " deleted."
end

register("profiles", "Trainer profiles", "Profiles", {
    { type = "dropdown", id = "saved", label = "Saved profiles (click one to switch to it)", searchable = false,
        options = noProfiles, default = "", onChange = function(value)
            if validProfileName(value) then run("Load profile", function() return loadProfile(value) end) end
        end },
    { type = "textinput", id = "name", label = "Profile name", default = "default" },
    row(button("save", "Save current options", saveProfile), button("load", "Load by name", function() return loadProfile() end)),
    button("delete", "Delete selected profile", deleteProfile),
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
        error("Tick the backup confirmation first.", 0)
    end
    local directory = settingsDirectory() .. "SaveGames/"
    local stamp = os.date("%Y%m%d-%H%M%S")
    local names = { "AutoSave", "MasterDataSlot", "PlayerSettingsSlot" }
    for slot = 0, 9 do names[#names + 1] = "SaveGameSlot" .. slot end
    local copied = 0
    for _, name in ipairs(names) do
        local source = directory .. name .. ".sav"
        local destination = source .. ".mvleest-" .. stamp .. ".bak"
        if copySaveFile(source, destination) then copied = copied + 1 end
    end
    menu.Set("backup", "confirm", false)
    if copied == 0 then error("No save files found in Saved/SaveGames.", 0) end
    return ("%d save file(s) backed up (%s). To restore, copy a backup back manually."):format(copied, stamp)
end

register("backup", "Save backup", "Progress", {
    { type = "checkbox", id = "confirm", label = "I want to make a backup", default = false },
    button("save", "Back up saves", backupSaves),
})

for _, tab in ipairs(tabs) do
    register("status_" .. tab, "Status", tab, {
        { type = "label", id = "message", label = "Game session active." },
    })
end

menu.OnOpen(function()
    local ok, pawnOrReason = pcall(player)
    if ok then
        local listed, message = pcall(function()
            refreshLocations(readLocations(), locationMap(pawnOrReason))
        end)
        report(listed and "Game session active." or message)
        local camerasLoaded, cameraStatus = pcall(refreshCameras)
        if not camerasLoaded then
            print("[FnafSBTrainer] Loading cameras failed: " .. tostring(cameraStatus) .. "\n")
        else
            menu.SetLabel("status_Cameras", "message", cameraStatus)
        end
        -- Lijsten direct vullen, zodat er meteen iets te kiezen is.
        local itemsLoaded, itemStatus = pcall(refreshCollectibles)
        menu.SetLabel("status_Collectibles", "message", itemsLoaded and itemStatus or tostring(itemStatus))
        pcall(refreshAnimatronics)
        pcall(refreshProfiles)
    else
        report(pawnOrReason)
    end
end)

print("[FnafSBTrainer] mvleest-code trainer loaded. Press Insert.\n")
