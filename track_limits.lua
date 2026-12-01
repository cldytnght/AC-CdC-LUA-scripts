-- Track limits counter: active whenever the session type is Race (no wait for the start).
-- 5 track-limit violations -> counter resets to 0 and a drive-through is issued.

local MAX_WARNINGS   = 5     -- violations before a penalty
local WHEELS_OUTSIDE = 4     -- wheels that must be off track (4 = all, like real rules)
local WARN_DISPLAY   = 4.0   -- seconds the "violation" message stays on screen

local count         = 0
local wasOutside    = false
local lastSession   = -1
local flashUntil    = 0
local flashText     = ''
local clock         = 0

local function say(text)
  flashText = text
  flashUntil = clock + WARN_DISPLAY
end

-- Isolated so it is easy to adapt to your CSP version / server setup.
local function giveDriveThrough()
  local ok = pcall(function()
    physics.setCarPenalty(0, physics.PenaltyType.Pits) -- verify name in your CSP SDK
  end)
  if not ok then
    ac.log('track limits: drive-through API call failed, check physics.setCarPenalty in your CSP version')
  end
  say('DRIVE-THROUGH PENALTY: track limits')
end

local function isRaceActive(sim)
  local session = ac.getSession(sim.currentSessionIndex)
  if not session or session.type ~= ac.SessionType.Race then return false end
  return true
end

function script.update(dt)
  clock = clock + dt
  local sim = ac.getSim()
  local car = ac.getCar(0)
  if not car then return end

  -- reset on any session change
  if sim.currentSessionIndex ~= lastSession then
    lastSession = sim.currentSessionIndex
    count, wasOutside = 0, false
  end

  if not isRaceActive(sim) or car.isInPitlane then
    wasOutside = false
    return
  end

  local outside = car.wheelsOutside >= WHEELS_OUTSIDE

  -- count only on the moment the car leaves the track (once per excursion)
  if outside and not wasOutside then
    count = count + 1
    if count >= MAX_WARNINGS then
      count = 0
      giveDriveThrough()
    else
      say(string.format('Track limits %d/%d', count, MAX_WARNINGS))
    end
  end
  wasOutside = outside
end

function script.drawUI()
  local sim = ac.getSim()
  if not isRaceActive(sim) then return end
  ui.transparentWindow('trackLimits', vec2(20, 220), vec2(320, 70), function()
    ui.text(string.format('Track limits: %d/%d', count, MAX_WARNINGS))
    if clock < flashUntil then
      ui.textColored(flashText, rgbm(1, 0.3, 0.2, 1))
    end
  end)
end
