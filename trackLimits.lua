ac.debug("!version", "trackLimits v3.4")

--==============================================================================
-- Settings
--==============================================================================
local WARNINGS_FIRST_PENALTY = 5    -- warnings needed for the first time penalty
local WARNINGS_NEXT_PENALTY  = 2    -- warnings needed for every penalty after that
local PENALTY_SECONDS        = 5   -- seconds added per penalty
local WHEELS_OUT_LIMIT       = 4    -- wheels outside needed to count as off-track
local SLOW_SPEED_KMH         = 40   -- going below this speed while off-track = no warning

-- HUD
local HUD_TOP    = 40     -- default distance from the top of the screen
local NOTIF_TIME = 3.5    -- seconds a notification stays on screen
local MOVABLE    = true   -- false = old behaviour, fixed position, no dragging

--==============================================================================
-- State
--==============================================================================
local car = ac.getCar(0)
local sim = ac.getSim()

local warnings       = 0
local totalWarnings  = 0
local penaltySeconds = 0
local penaltyCount   = 0
local isOffTrack     = false
local finished       = false
local excursionSlow  = false   -- dropped below SLOW_SPEED_KMH during this off-track

-- warnings needed for the next penalty: 5 for the first, 2 for all the others
local function currentLimit()
    return penaltyCount == 0 and WARNINGS_FIRST_PENALTY or WARNINGS_NEXT_PENALTY
end

-- notification shown under the panel
local notif = { age = 999, kind = "", box = "", name = "", value = "" }

local function notify(kind, box, name, value)
    notif.age   = 0
    notif.kind  = kind
    notif.box   = box
    notif.name  = name
    notif.value = value
end

local function isRace()
    return sim.raceSessionType == ac.SessionType.Race
end

local function resetState()
    warnings       = 0
    totalWarnings  = 0
    penaltySeconds = 0
    penaltyCount   = 0
    isOffTrack     = false
    excursionSlow  = false
    finished       = false
    notif.age      = 999
end

--==============================================================================
-- Finish detection (only used to stop counting after the flag)
--==============================================================================
local FINISH_FIELDS = { "isRaceFinished", "raceFinished", "isFinished", "hasFinished" }

local function hasFinished()
    for _, field in ipairs(FINISH_FIELDS) do
        local ok, v = pcall(function() return car[field] end)
        if ok and v ~= nil then
            return v == true
        end
    end
    return false
end

--==============================================================================
-- Reporting (chat message, so it ends up in the server log)
--==============================================================================
local function announce(text)
    ac.log(text)
    pcall(ac.sendChatMessage, text)
end

--==============================================================================
-- Logic
--==============================================================================
local function addWarning()
    warnings = warnings + 1
    totalWarnings = totalWarnings + 1
    ac.log("Track limits warning " .. warnings)

    if warnings >= currentLimit() then
        warnings = 0
        penaltyCount = penaltyCount + 1
        penaltySeconds = penaltySeconds + PENALTY_SECONDS
        announce("[TRACK LIMITS] " .. car:driverName() .. " +" .. PENALTY_SECONDS ..
                 "s time penalty (total: +" .. penaltySeconds .. "s)")
        notify("penalty", "!", "Time penalty", "+" .. PENALTY_SECONDS .. "s")
    else
        notify("warning", tostring(warnings), "Warning", warnings .. "/" .. currentLimit())
    end
end

-- Ends the current off-track excursion (if any) and decides the warning:
-- no warning only if the driver dropped below SLOW_SPEED_KMH at some point during it
local function resolveExcursion()
    if not isOffTrack then return end
    isOffTrack = false
    if excursionSlow then
        ac.log("Off-track below " .. SLOW_SPEED_KMH .. " km/h: no warning")
        notify("excused", "-", "No warning", "< " .. SLOW_SPEED_KMH .. " km/h")
    else
        addWarning()
    end
    excursionSlow = false
end

function script.update(dt)
    notif.age = notif.age + dt

    if not isRace() then
        resetState()
        return
    end

    if not finished and hasFinished() then
        finished = true
        resolveExcursion()   -- off-track at the flag: decide the warning first
        if penaltySeconds > 0 then
            announce("[TRACK LIMITS] " .. car:driverName() .. " final penalty: +" .. penaltySeconds .. "s")
        end
    end

    -- Nothing new counts before the start, after the finish, or in the pitlane.
    -- An excursion still open when the car enters the pitlane is decided right now.
    if finished or sim.timeToSessionStart > 0 or car.isInPitlane then
        resolveExcursion()
        return
    end

    local wheelsOut = car.wheelsOutside

    -- Leaving the track with all wheels starts an off-track excursion
    if wheelsOut >= WHEELS_OUT_LIMIT and not isOffTrack then
        isOffTrack = true
        excursionSlow = false
    end

    if isOffTrack then
        -- Even a brief moment under the speed threshold excuses the whole excursion
        if car.speedKmh < SLOW_SPEED_KMH then
            excursionSlow = true
        end

        -- Fully back on track: the excursion ends and the warning is decided
        if wheelsOut == 0 then
            resolveExcursion()
        end
    end
end

--==============================================================================
-- UI (styled after the CMRT HUD sectors app)
--==============================================================================
local COLORS = {
    BG        = rgbm(0.08, 0.08, 0.08, 0.88),
    LIGHT_BG  = rgbm(0.16, 0.16, 0.16, 0.92),
    TEXT_GRAY = rgbm(0.78, 0.78, 0.78, 1),
    WHITE     = rgbm(1, 1, 1, 1),
    BLACK     = rgbm(0, 0, 0, 1),
    GREEN     = rgbm(0.25, 0.85, 0.35, 1),
    YELLOW    = rgbm(1.00, 0.85, 0.15, 1),
    ORANGE    = rgbm(1.00, 0.60, 0.10, 1),
    RED       = rgbm(0.95, 0.20, 0.20, 1),
}

-- Fixed layout (pixels)
local W         = 320                 -- panel width
local ROW_H     = 24
local TOP_H     = ROW_H * 2 + 8       -- labels/values area
local STRIP_H   = 22                  -- cell strip
local PAD       = 10
local TXT       = 14                  -- text size
local VAL_OFF   = 74                  -- x offset of values from labels
local NOTIF_W   = 213
local NOTIF_H   = 44
local NOTIF_GAP = 8
local PANEL_H   = TOP_H + STRIP_H                        -- draggable part
local TOTAL_H   = PANEL_H + NOTIF_GAP + NOTIF_H + 4      -- panel + notification

-- Font: Segoe UI if available, otherwise whatever the default is
local hudFont = nil
pcall(function()
    hudFont = ui.DWriteFont('Segoe UI')
    pcall(function() hudFont = hudFont:weight(ui.DWriteFont.Weight.SemiBold) end)
end)

local function mix(a, b, t, alpha)
    return rgbm(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, alpha or 1)
end

local function drawCentered(str, size, center, color)
    local m = ui.measureDWriteText(str, size)
    ui.dwriteDrawText(str, size, center - m / 2, color)
end

-- Draws the whole HUD with its top-left corner at (ox, oy)
local function drawHud(ox, oy)
    local N = currentLimit()

    if hudFont then ui.pushDWriteFont(hudFont) end

    --------------------------------------------------------------------------
    -- Top panel: labels + values
    --------------------------------------------------------------------------
    ui.drawRectFilled(vec2(ox, oy), vec2(ox + W, oy + TOP_H), COLORS.BG, 5, ui.CornerFlags.Top)

    local rowY1 = oy + 4
    local rowY2 = rowY1 + ROW_H
    local colL  = ox + PAD
    local colR  = ox + W / 2 + PAD

    ui.dwriteDrawText("Warnings:", TXT, vec2(colL, rowY1), COLORS.TEXT_GRAY)
    ui.dwriteDrawText(warnings .. "/" .. N, TXT, vec2(colL + VAL_OFF, rowY1), COLORS.WHITE)

    ui.dwriteDrawText("Penalty:", TXT, vec2(colR, rowY1), COLORS.TEXT_GRAY)
    ui.dwriteDrawText("+" .. penaltySeconds .. "s", TXT, vec2(colR + VAL_OFF, rowY1),
        penaltySeconds > 0 and COLORS.ORANGE or COLORS.WHITE)

    ui.dwriteDrawText("Status:", TXT, vec2(colL, rowY2), COLORS.TEXT_GRAY)
    ui.dwriteDrawText(isOffTrack and "OFF TRACK" or "ON TRACK", TXT, vec2(colL + VAL_OFF, rowY2),
        isOffTrack and COLORS.RED or COLORS.GREEN)

    ui.dwriteDrawText("Total:", TXT, vec2(colR, rowY2), COLORS.TEXT_GRAY)
    ui.dwriteDrawText(tostring(totalWarnings), TXT, vec2(colR + VAL_OFF, rowY2), COLORS.WHITE)

    --------------------------------------------------------------------------
    -- Cell strip: one cell per warning
    --------------------------------------------------------------------------
    local stripY = oy + TOP_H
    ui.drawRectFilled(vec2(ox, stripY), vec2(ox + W, stripY + STRIP_H), COLORS.LIGHT_BG)

    local penaltyFlash = notif.kind == "penalty" and notif.age < NOTIF_TIME
    local cw = W / N

    for i = 1, N do
        local cx0 = ox + (i - 1) * cw
        local lit = penaltyFlash or i <= warnings
        if lit then
            local c = penaltyFlash and COLORS.RED
                or mix(COLORS.YELLOW, COLORS.RED, (i - 1) / math.max(N - 1, 1), 0.75)
            if penaltyFlash then c = rgbm(c.r, c.g, c.b, 0.75) end
            ui.drawRectFilled(vec2(cx0, stripY), vec2(cx0 + cw, stripY + STRIP_H), c)
        end
        drawCentered(tostring(i), TXT, vec2(cx0 + cw / 2, stripY + STRIP_H / 2), COLORS.WHITE)
    end

    for i = 1, N - 1 do
        local lx = ox + i * cw
        ui.drawLine(vec2(lx, stripY), vec2(lx, stripY + STRIP_H), COLORS.WHITE, 1)
    end

    --------------------------------------------------------------------------
    -- Notification: slides out under the panel
    --------------------------------------------------------------------------
    if notif.age < NOTIF_TIME then
        local nx = ox
        local ny = stripY + STRIP_H + NOTIF_GAP

        local slide = 0.2
        local inP   = math.clamp(notif.age / slide, 0, 1)
        local outP  = math.clamp((notif.age - (NOTIF_TIME - slide)) / slide, 0, 1)

        ui.pushClipRect(vec2(nx + NOTIF_W * outP, ny), vec2(nx + NOTIF_W * inP, ny + NOTIF_H))

        -- backgrounds
        ui.drawRectFilled(vec2(nx, ny), vec2(nx + NOTIF_W, ny + NOTIF_H / 2), COLORS.BG)
        ui.drawRectFilled(vec2(nx, ny + NOTIF_H / 2), vec2(nx + NOTIF_W, ny + NOTIF_H), COLORS.LIGHT_BG)

        -- colored gradient on the right of the lower half
        local tint  = COLORS.ORANGE
        if notif.kind == "penalty" then tint = COLORS.RED
        elseif notif.kind == "excused" then tint = COLORS.GREEN end
        local clear = rgbm(tint.r, tint.g, tint.b, 0)
        local solid = rgbm(tint.r, tint.g, tint.b, 0.55)
        local gA = vec2(nx + NOTIF_W * 0.4, ny + NOTIF_H / 2)
        local gB = vec2(nx + NOTIF_W, ny + NOTIF_H)
        if not pcall(ui.drawRectFilledMultiColor, gA, gB, clear, solid, solid, clear) then
            ui.drawRectFilled(gA, gB, solid)
        end

        -- title
        ui.dwriteDrawText("Track Limits", TXT, vec2(nx + 12, ny + 4), COLORS.TEXT_GRAY)

        -- white box with number / "!"
        local sq    = NOTIF_H / 2 - 4
        local sqPos = vec2(nx + 2, ny + NOTIF_H / 2 + 2)
        ui.drawRectFilled(sqPos, sqPos + vec2(sq, sq), COLORS.WHITE, 6, ui.CornerFlags.BottomRight)
        drawCentered(notif.box, TXT, sqPos + vec2(sq / 2, sq / 2), COLORS.BLACK)

        -- name on the left, value on the right
        ui.dwriteDrawText(notif.name, TXT, vec2(sqPos.x + sq + 10, ny + NOTIF_H / 2 + 3), COLORS.WHITE)
        local vm = ui.measureDWriteText(notif.value, TXT)
        ui.dwriteDrawText(notif.value, TXT, vec2(nx + NOTIF_W - vm.x - 12, ny + NOTIF_H / 2 + 3), COLORS.WHITE)

        ui.popClipRect()
    end

    if hudFont then ui.popDWriteFont() end
end

--==============================================================================
-- Movable window: position is remembered between sessions
--==============================================================================
local store = nil
pcall(function() store = ac.storage{ x = -1, y = -1 } end)

local hudX, hudY = -1, -1      -- negative = use the default position
if store then
    hudX = store.x or -1
    hudY = store.y or -1
end

local dragging     = false
local windowFailed = false

local function savePosition()
    if store then
        pcall(function()
            store.x = hudX
            store.y = hudY
        end)
    end
end

function script.drawUI()
    if not isRace() then return end

    local win = ui.windowSize()
    local defaultX = win.x / 2 - W / 2
    local defaultY = HUD_TOP

    if not MOVABLE or windowFailed then
        drawHud(defaultX, defaultY)
        return
    end

    if hudX < 0 or hudY < 0 then
        hudX, hudY = defaultX, defaultY
    end

    -- keep it on screen (also covers resolution changes)
    hudX = math.clamp(hudX, 0, math.max(win.x - W, 0))
    hudY = math.clamp(hudY, 0, math.max(win.y - TOTAL_H, 0))

    local ok, err = pcall(ui.transparentWindow, 'trackLimits/hud',
        vec2(hudX, hudY), vec2(W, TOTAL_H), true, true, function()
            drawHud(0, 0)

            local hovered = ui.rectHovered(vec2(0, 0), vec2(W, PANEL_H))

            -- right click on the panel: back to the default position
            if hovered and ui.mouseClicked(ui.MouseButton.Right) then
                hudX, hudY = defaultX, defaultY
                savePosition()
            end

            -- drag with the left mouse button
            if hovered and ui.mouseClicked(ui.MouseButton.Left) then
                dragging = true
            end
            if dragging then
                if ui.mouseDown(ui.MouseButton.Left) then
                    local d = ui.mouseDelta()
                    hudX = hudX + d.x
                    hudY = hudY + d.y
                else
                    dragging = false
                    savePosition()
                end
            end
        end)

    if not ok then
        -- window API not available: fall back to the fixed HUD
        ac.log("trackLimits: movable window failed, using fixed HUD: " .. tostring(err))
        windowFailed = true
        drawHud(defaultX, defaultY)
    end
end

--==============================================================================
-- Reset on session change
--==============================================================================
ac.onSessionStart(function(sessionIndex, restarted)
    resetState()
end)
