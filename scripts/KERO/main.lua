--------------------------------------------------------------------------
-- KERO  -  turbine dashboard widget for FrSky Ethos
--
-- A single full-screen widget:
--
--   KERO Turbine  -  tabbed: ENGINE / FUEL / SYSTEM / ALERTS
--
-- Geometry is written against a 784 x 400 reference and scaled to the
-- real widget zone, so it also fits X18/X14/X10.
--
-- Install: copy this folder to  SD:/scripts/KERO/
--------------------------------------------------------------------------

local VERSION = "2.1"

local REF_W, REF_H = 784, 400
local PAINT_HZ = 5

--------------------------------------------------------------------------
-- SOUNDS
--
-- SCRIPT_DIR must match the folder this script actually lives in, because
-- Ethos resolves playFile and io.open from the storage root, not from the
-- script itself. It is also where the Glass run counters are kept. If
-- you rename the folder, change this one line.
--
-- Both files are plain 16-bit PCM mono WAV. Any WAV of that kind works -
-- supply your own, or leave them out entirely: the calls are wrapped in
-- pcall, so a missing file costs you the sound and nothing else.
--------------------------------------------------------------------------

local SCRIPT_DIR  = "/scripts/KERO/"
local SND_ENGCUT  = SCRIPT_DIR .. "alert-engine-cut.wav"
local SND_FUELLOW = SCRIPT_DIR .. "alert-fuel-low.wav"

-- defaults for the five user-set gauge limits
local DEF_RPM_MAX, DEF_RPM_AMBER = 160000, 92
local DEF_EGT_MAX, DEF_EGT_AMBER, DEF_EGT_RED = 900, 700, 800

--------------------------------------------------------------------------
-- PALETTES
--------------------------------------------------------------------------

local PALETTE = {
  bg={11,15,20}, panel={17,21,26}, rule={42,48,56}, off={34,40,48},
  text={235,240,245}, dim={139,149,161}, accent={0,229,255}, hot={0,229,255},
  green={25,194,74}, amber={255,196,0}, red={255,59,48},
  cyan={0,229,255}, blue={90,150,255},
  dimAmber={44,34,6}, dimRed={50,16,14}, onFill={11,15,20},
  black={0,0,0}, tabOn={14,42,53},
}

-- lcd.RGB is only valid once the screen exists, so the table is built on
-- the first paint rather than at load time.
local C = nil
local function initColors()
  if C then return end
  C = {}
  for n, rgb in pairs(PALETTE) do C[n] = lcd.RGB(rgb[1], rgb[2], rgb[3]) end
end

--------------------------------------------------------------------------
-- ECU STATUS
-- Codes 0..19 from Swiwin's own ZK-Protocol V1.2, appendix 1.
-- Codes 20+ map appendix 2 error codes, offset by 20.
-- class: idle | start | run | cool | fault | caution
--------------------------------------------------------------------------

local STATUS_TABLES = {}

STATUS_TABLES.swiwin = {
  [0]={"STOP","idle"},        [1]={"STANDBY","idle"},
  [2]={"IGNITION LO","start"},[3]={"IGNITION","start"},
  [4]={"PREHEAT","start"},    [5]={"FUEL RAMP","start"},
  [6]={"LEARN MAX","start"},  [7]={"LEARN MIN","start"},
  [8]={"LEARN IDLE","start"}, [9]={"RUN IDLE","run"},
  [10]={"PUMP LIMIT","caution"},[11]={"RUNNING","run"},
  [12]={"COOLING","cool"},    [13]={"RESTART","start"},
  [14]={"TEST GLOW","idle"},  [15]={"TEST MAIN V","idle"},
  [16]={"TEST IGN V","idle"}, [17]={"TEST PUMP","idle"},
  [18]={"TEST STARTER","idle"},[19]={"PURGE AIR","idle"},
  [21]={"TIME OUT","fault"},  [22]={"LOW VOLTAGE","fault"},
  [23]={"GLOW FAIL","fault"}, [24]={"PUMP FAIL","fault"},
  [25]={"STARTER FAIL","fault"},[26]={"RPM LOW","fault"},
  [27]={"RPM UNSTABLE","fault"},[28]={"EGT HIGH","fault"},
  [29]={"EGT LOW","fault"},   [30]={"EGT SENSOR","fault"},
  [31]={"IGN VALVE","fault"}, [32]={"MAIN VALVE","fault"},
  [33]={"SIGNAL LOST","fault"},[34]={"STARTER TEMP","fault"},
  [35]={"PUMP TEMP","fault"}, [36]={"CLUTCH FAIL","fault"},
  [37]={"OVERCURRENT","fault"},[38]={"ENGINE OFFL","fault"},
}

-- fallback: fill in from your own ECU manual
STATUS_TABLES.generic = {
  [0]={"OFF","idle"}, [1]={"STANDBY","idle"}, [2]={"STARTING","start"},
  [3]={"RUNNING","run"}, [4]={"COOLING","cool"}, [5]={"FAULT","fault"},
}

-- Ethos form.addChoiceField accepts numeric values only, so the keys are
-- indices into ECU_KEYS rather than strings.
local ECU_KEYS    = { "swiwin", "generic" }
local ECU_CHOICES = { { "Swiwin", 1 }, { "Generic", 2 } }

--------------------------------------------------------------------------
-- OWN FUEL SENSOR
--
-- The widget publishes its fuel percentage as a real Ethos DIY telemetry
-- sensor, so the log file, voice alerts, logical switches and any other
-- widget can read it. Nothing else is needed for this - it does not
-- depend on any other script being installed.
--
-- appId lives in the FrSky DIY range (0x5100-0x52FF). Change it if it
-- collides with something else on your model.
--------------------------------------------------------------------------

local FUEL_APPID = 0x52A0
local FUEL_NAME  = "KeroFuel"

-- Ethos marks a telemetry sensor as lost after 4 s without a value, so an
-- unchanged value still has to be re-sent. 2 s keeps every gap under 2.5 s.
local SENSOR_REFRESH = 2.0

-- Ethos up to 26.0 takes sensor:value(v); 26.1 and later want
-- sensor:rawValue(v). This cannot be probed at runtime: both methods exist
-- on the userdata either way, and calling the wrong one creates the sensor
-- but never populates it. It has to be an explicit version gate.
local useRawValue = false
do
  local ok, v = pcall(system.getVersion)
  if ok and type(v) == "table" then
    local maj = tonumber(v.major) or 0
    local min = tonumber(v.minor) or 0
    useRawValue = (maj > 26) or (maj == 26 and min >= 1)
  end
end

local function pushSensor(sensor, v)
  if useRawValue then sensor:rawValue(v) else sensor:value(v) end
end

local function fuelSensor(wd)
  if wd.fuelSensor then return wd.fuelSensor end
  if wd.fuelSensorFailed then return nil end

  local ok, existing = pcall(system.getSource,
        { category = CATEGORY_TELEMETRY_SENSOR, appId = FUEL_APPID })
  if ok and existing then
    wd.fuelSensor = existing
    return existing
  end

  local ok2, sensor = pcall(model.createSensor, { type = SENSOR_TYPE_DIY })
  if not ok2 or not sensor then
    wd.fuelSensorFailed = true           -- older Ethos: carry on without it
    return nil
  end
  pcall(function()
    sensor:name(FUEL_NAME)
    sensor:appId(FUEL_APPID)
    sensor:physId(0)
    sensor:module(0)
    sensor:unit(UNIT_PERCENT)
    sensor:protocolUnit(UNIT_PERCENT)
    sensor:decimals(0)
    sensor:protocolDecimals(0)
    sensor:minimum(0)
    sensor:maximum(100)
  end)
  wd.fuelSensor = sensor
  return sensor
end

local function publishFuel(wd, pct)
  if not wd.PublishFuel then return end
  local sensor = fuelSensor(wd)
  if not sensor then return end
  local now = os.clock()
  if wd.lastPct == pct and (now - (wd.lastPush or 0)) < SENSOR_REFRESH then
    return
  end
  pcall(pushSensor, sensor, pct)
  wd.lastPct, wd.lastPush = pct, now
end

-- Storage written by an older version of this widget holds strings here,
-- so never index ECU_KEYS with the raw stored value.
local function ecuKey(wd)
  local i = wd and wd.Ecu
  if type(i) ~= "number" then i = 1 end
  return ECU_KEYS[i] or ECU_KEYS[1]
end

local function ecuName(wd) return string.upper(ecuKey(wd)) end

--------------------------------------------------------------------------
-- HELPERS
--------------------------------------------------------------------------

local function clamp(v, lo, hi)
  if v == nil then return lo end
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

local function val(src)
  if src == nil then return nil end
  local ok, v = pcall(function() return src:value() end)
  if ok and type(v) == "number" then return v end
  return nil
end

local TRIM_MEMBER  = { [1]=2, [2]=1, [3]=2, [4]=1 }
local STICK_MEMBER = { [1]=2, [2]=1, [3]=2, [4]=1 }

local function norm(src)
  local v = val(src)
  if v == nil then return nil end
  local lo, hi = -1024, 1024
  local ok,  a = pcall(function() return src:minimum() end)
  local ok2, b = pcall(function() return src:maximum() end)
  if ok and ok2 and type(a) == "number" and type(b) == "number" and b > a then
    lo, hi = a, b
  end
  return clamp((v - lo) / (hi - lo), 0, 1)
end

local function textW(s)
  local ok, w = pcall(lcd.getTextSize, s)
  if ok and w then return w end
  return #s * 8
end

local function textH(s)
  local ok, _, h = pcall(lcd.getTextSize, s)
  if ok and h then return h end
  return 16
end

-- font size in spec pixels -> nearest Ethos font
local function fontFor(px)
  if     px <= 10 then return FONT_XXS
  elseif px <= 12 then return FONT_XS
  elseif px <= 17 then return FONT_S
  elseif px <= 23 then return FONT_STD
  elseif px <= 32 then return FONT_L
  elseif px <= 60 then return FONT_XL
  else                 return FONT_XXL end
end


-- Largest font from a starting size downward whose rendered text still
-- fits in maxW. Ethos font steps are coarse, so a numeral that fits on
-- one radio can collide with the ring on another; this makes it safe.
local FONT_LADDER = { FONT_XXL, FONT_XL, FONT_L, FONT_STD, FONT_S, FONT_XS, FONT_XXS }

local function fitFont(s, maxW, startPx)
  local start = fontFor(startPx)
  local seen = false
  for _, fnt in ipairs(FONT_LADDER) do
    if fnt == start then seen = true end
    if seen then
      lcd.font(fnt)
      if textW(s) <= maxW then return fnt end
    end
  end
  lcd.font(FONT_XXS)
  return FONT_XXS
end

local function spacedW(s, ls)
  local w = 0
  for i = 1, #s do w = w + textW(s:sub(i, i)) + ls end
  return w - ls
end

-- draw text vertically centred on cy; align l | c | r ; ls = letter spacing
local function drawT(x, cy, s, align, ls)
  if s == nil then return end
  local y = cy - textH(s) / 2
  if ls and ls > 0 then
    local w = spacedW(s, ls)
    if align == "r" then x = x - w elseif align == "c" then x = x - w / 2 end
    for i = 1, #s do
      local ch = s:sub(i, i)
      lcd.drawText(x, y, ch)
      x = x + textW(ch) + ls
    end
  else
    local w = textW(s)
    if align == "r" then x = x - w elseif align == "c" then x = x - w / 2 end
    lcd.drawText(x, y, s)
  end
end

local function statusOf(wd)
  local code = val(wd.Status)
  if wd.engineCut then return "ENGINE CUT", "fault" end
  if code == nil then return "NO STATUS", "idle" end
  code = math.floor(code)
  local tbl = STATUS_TABLES[ecuKey(wd)] or STATUS_TABLES.generic
  local e = tbl[code]
  local name, class
  if e then name, class = e[1], e[2] else name, class = "CODE " .. code, "idle" end
  if wd.ShowRawCode then name = name .. " [" .. code .. "]" end
  return name, class
end

local function classColor(class)
  if class == "start"   then return C.cyan
  elseif class == "run"     then return C.green
  elseif class == "cool"    then return C.blue
  elseif class == "fault"   then return C.red
  elseif class == "caution" then return C.amber
  else return C.dim end
end

-- the five limits, resolved
local function limits(wd)
  local rMax = wd.RpmMax   or DEF_RPM_MAX
  local eMax = wd.EgtMax   or DEF_EGT_MAX
  local eRed = clamp(wd.EgtRed   or DEF_EGT_RED,   0, eMax)
  local eAmb = clamp(wd.EgtAmber or DEF_EGT_AMBER, 0, eRed)
  return rMax, (wd.RpmAmber or DEF_RPM_AMBER) / 100, eMax, eAmb / eMax, eRed / eMax
end

--------------------------------------------------------------------------
-- GLASS  -  tabbed layout: ENGINE | FUEL | SYSTEM | ALERTS
--
-- Tape gauges with green / amber / red bands, a live alert list with
-- history, fuel in ml with flow and endurance, and a system page.
-- Pages change by touch on the tab bar, by PAGE UP / PAGE DOWN, or from
-- an optional analog source (see "Glass display" in the widget setup).
--------------------------------------------------------------------------

local TAB_NAMES = { "ENGINE", "FUEL", "SYSTEM", "ALERTS" }
local TAB_X     = { 18, 208, 398, 588 }
local TAB_W, TAB_Y, TAB_H = 178, 356, 32

local STATS_FILE = SCRIPT_DIR .. "stats.txt"

local function fi(v) return math.floor(v + 0.5) end

local function mmss(sec)
  if sec == nil then return "--:--" end
  sec = math.max(0, math.floor(sec))
  return string.format("%02d:%02d", math.floor(sec / 60) % 100, sec % 60)
end

local function mss(sec)
  if sec == nil then return "--:--" end
  sec = math.max(0, math.floor(sec))
  return string.format("%d:%02d", math.floor(sec / 60) % 100, sec % 60)
end

-- a telemetry source counts as alive when Ethos says so; if the state
-- call is unavailable, fall back to "it returns a number"
local function alive(src)
  if src == nil then return false end
  local ok, st = pcall(function() return src:state() end)
  if ok and type(st) == "boolean" then return st end
  return val(src) ~= nil
end

local function sevColor(sev)
  if sev and sev >= 3 then return C.red
  elseif sev == 2 then return C.amber
  else return C.cyan end
end

--------------------------------------------------------------------------
-- PERSISTENT STATS  (run time, starts, last fault)
-- Plain text file on the SD card. If io is not available the counters
-- simply run for the session only.
--------------------------------------------------------------------------

local function loadStats(wd)
  wd.runSecs, wd.starts, wd.lastFault = 0, 0, "NONE"
  if type(io) ~= "table" or type(io.open) ~= "function" then return end
  local ok, f = pcall(io.open, STATS_FILE, "r")
  if ok and f then
    local okr, line = pcall(f.read, f, "l")
    pcall(f.close, f)
    if okr and type(line) == "string" then
      local a, b, c = line:match("^(%d+)%s+(%d+)%s+(.+)$")
      if a then
        wd.runSecs, wd.starts, wd.lastFault = tonumber(a), tonumber(b), c
      end
    end
  end
end

local function saveStats(wd)
  if type(io) ~= "table" or type(io.open) ~= "function" then return end
  local ok, f = pcall(io.open, STATS_FILE, "w")
  if ok and f then
    pcall(f.write, f, string.format("%d %d %s\n",
          math.floor(wd.runSecs or 0), wd.starts or 0, wd.lastFault or "NONE"))
    pcall(f.close, f)
  end
end

--------------------------------------------------------------------------
-- FUEL FLOW AND ENDURANCE  (all in ml)
-- Flow is the drop in fuelLeft per second, smoothed over about 20 s so a
-- throttle chop does not make the endurance figure jump around.
--------------------------------------------------------------------------

local function updateFlow(wd, now)
  if not wd.flowT then
    wd.flowT, wd.flowPrev, wd.flow, wd.flowHist = now, wd.fuelLeft, 0, {}
    return
  end
  local dt = now - wd.flowT
  if dt < 1 then return end
  local inst = (wd.flowPrev - wd.fuelLeft) * 60 / dt
  if inst < 0 then inst = 0 end                 -- refill or reset
  wd.flow = wd.flow + (inst - wd.flow) * math.min(1, dt / 20)
  wd.flowPrev, wd.flowT = wd.fuelLeft, now
  local h = wd.flowHist
  h[#h + 1] = wd.flow
  if #h > 60 then table.remove(h, 1) end
end

local function endurance(wd)
  if wd.flow and wd.flow >= 30 and wd.fuelLeft then
    return wd.fuelLeft / wd.flow * 60
  end
  return nil
end

--------------------------------------------------------------------------
-- ALERT ENGINE
-- Conditions are re-evaluated 4 times a second. A condition has to hold
-- for `hold` seconds before it becomes an alert, and be gone for 1 s
-- before it is cleared into the history, so a single noisy sample does
-- not flash a warning.
-- Severity: 3 warning (red), 2 caution (amber), 1 advisory (cyan)
--------------------------------------------------------------------------

local function ackAll(wd)
  for _, a in pairs(wd.alerts or {}) do a.acked = true end
end

local function newAlert(wd, sev)
  if sev >= 3 then pcall(system.playHaptic, 40, 0, 3)
  elseif sev == 2 then pcall(system.playHaptic, 20, 0, 2) end
  if wd.AutoAlerts and sev >= 3 then wd.page = 4 end
end

local function evalAlerts(wd, now)
  if now - (wd.evalT or 0) < 0.25 then return end
  wd.evalT = now
  wd.alerts = wd.alerts or {}
  wd.hist   = wd.hist   or {}
  wd.seen   = wd.seen   or {}

  local cur = {}
  local function cond(id, sev, name, detail, hold)
    cur[id] = { sev = sev, name = name, detail = detail, hold = hold or 0.8 }
  end

  local rMax, rAmb, eMax, eAmbF, eRedF = limits(wd)
  local rpm, egt = val(wd.RPM), val(wd.EGT)

  if egt and eMax > 0 then
    local ef = egt / eMax
    if ef >= eRedF then
      cond("egt", 3, "EGT HIGH", string.format("%d C, above %d C", fi(egt), fi(eRedF * eMax)))
    elseif ef >= eAmbF then
      cond("egt", 2, "EGT HIGH", string.format("%d C, above %d C", fi(egt), fi(eAmbF * eMax)))
    end
  end

  if rpm and rMax > 0 and rpm / rMax >= rAmb then
    cond("rpm", 2, "RPM HIGH", string.format("%d%% of max", fi(rpm / rMax * 100)))
  end

  local alertMl = wd.FuelTankAlert or 0
  local left = wd.fuelLeft
  if alertMl > 0 and left then
    if left <= alertMl then
      cond("fuel", 3, "FUEL LOW", string.format("%d ml, below reserve", fi(left)))
    elseif left <= alertMl * 2 then
      cond("fuel", 2, "FUEL LOW", string.format("%d ml, nearing reserve", fi(left)))
    end
  end

  local ev = val(wd.EcuV)
  if ev and ev > 0.5 then
    local low, crit = (wd.EcuLow or 70) / 10, (wd.EcuCrit or 60) / 10
    if ev <= crit then
      cond("ecubat", 3, "ECU BATT LOW", string.format("%.1f V, critical", ev))
    elseif ev <= low then
      cond("ecubat", 2, "ECU BATT LOW", string.format("%.1f V, below %.1f V", ev, low))
    end
  end

  local rx = val(wd.RXbatt1)
  if rx and rx > 0.5 then
    local low, crit = (wd.RxLow or 70) / 10, (wd.RxCrit or 60) / 10
    if rx <= crit then
      cond("rxbat", 3, "RX BATT LOW", string.format("%.1f V, critical", rx))
    elseif rx <= low then
      cond("rxbat", 2, "RX BATT LOW", string.format("%.1f V, below %.1f V", rx, low))
    end
  end

  local rssi = val(wd.RSSI1) or val(wd.RSSI2)
  if rssi and rssi > 0 and rssi < (wd.RssiLow or 45) then
    cond("link", 2, "LINK LOW", string.format("RSSI %d", fi(rssi)))
  end

  if wd.RPM or wd.EGT then
    if alive(wd.RPM) or alive(wd.EGT) then
      wd.telemSeen = true
    elseif wd.telemSeen then
      cond("telem", 2, "TELEMETRY LOST", "no sensor data", 1.5)
    end
  end

  local name, class = statusOf(wd)
  if class == "fault" then
    cond("ecu", 3, name, "ECU fault", 0)
  elseif class == "caution" then
    cond("ecu", 2, name, "ECU caution", 0.5)
  elseif class == "cool" then
    cond("cool", 1, "COOLING", "turbine cooling down", 1.0)
  end

  local stamp = wd.timerVal or (now - (wd.t0 or now))

  for id, c in pairs(cur) do
    local s = wd.seen[id]
    if not s then s = { first = now }; wd.seen[id] = s end
    s.last = now
    if now - s.first >= c.hold then
      local a = wd.alerts[id]
      if not a then
        wd.alerts[id] = { id = id, sev = c.sev, name = c.name, detail = c.detail,
                          t = stamp, born = now, acked = false }
        newAlert(wd, c.sev)
        if id == "ecu" and c.sev >= 3 then
          wd.lastFault = c.name
          saveStats(wd)
        end
      else
        if c.sev > a.sev then a.acked = false; newAlert(wd, c.sev) end
        a.sev, a.name, a.detail = c.sev, c.name, c.detail
      end
    end
  end

  for id, s in pairs(wd.seen) do
    if not cur[id] and now - s.last >= 1.0 then
      local a = wd.alerts[id]
      if a then
        table.insert(wd.hist, 1, { name = a.name, dur = now - a.born, t = a.t, sev = a.sev })
        if #wd.hist > 6 then table.remove(wd.hist) end
        wd.alerts[id] = nil
      end
      wd.seen[id] = nil
    end
  end

  local list, maxSev = {}, 0
  for _, a in pairs(wd.alerts) do
    list[#list + 1] = a
    if a.sev > maxSev then maxSev = a.sev end
  end
  table.sort(list, function(p, q)
    if p.sev ~= q.sev then return p.sev > q.sev end
    return p.born > q.born
  end)
  wd.alertList, wd.alertCount, wd.alertMaxSev = list, #list, maxSev
end

-- everything the glass layout needs that is not simply read from a sensor
local function glassUpdate(wd, now)
  if not wd.glassInit then
    wd.glassInit = true
    wd.t0 = now
    wd.page = wd.page or 1
    wd.lastRT = now
    loadStats(wd)
  end

  local rpm = val(wd.RPM) or 0
  local running = rpm > (wd.EngineCutRPM or 250) * 100
  local dt = now - (wd.lastRT or now)
  wd.lastRT = now

  if running and dt > 0 and dt < 2 then
    wd.runSecs = wd.runSecs + dt
    if now - (wd.saveT or 0) > 60 then wd.saveT = now; saveStats(wd) end
  end
  if running and not wd.gRun then
    if now - (wd.stopAt or -1000) > 10 then
      wd.starts = wd.starts + 1
      saveStats(wd)
    end
  elseif wd.gRun and not running then
    wd.stopAt = now
    saveStats(wd)
  end
  wd.gRun = running

  updateFlow(wd, now)
  evalAlerts(wd, now)

  if wd.PageSrc then
    local f = norm(wd.PageSrc)
    if f then
      local p = clamp(math.floor(f * 4) + 1, 1, 4)
      if p ~= wd.srcPage then wd.srcPage = p; wd.page = p end
    end
  end
end

--------------------------------------------------------------------------
-- GLASS DRAWING HELPERS
--------------------------------------------------------------------------

local function bandColor(f, amb, red)
  if f == nil then return C.text end
  if red and f >= red then return C.red end
  if amb and f >= amb then return C.amber end
  return C.text
end

-- banded bar with a white pointer above it; bands = { {from, to, colour} }
local function tape(X, Y, xl, xr, yc, bands, frac)
  for _, b in ipairs(bands) do
    if b[2] > b[1] then
      lcd.color(b[3])
      lcd.drawFilledRectangle(X(xl + (xr - xl) * b[1]), Y(yc - 7),
                              X((xr - xl) * (b[2] - b[1])), Y(14))
    end
  end
  if frac then
    local px = X(xl + (xr - xl) * clamp(frac, 0, 1))
    lcd.color(C.text)
    lcd.drawFilledTriangle(px - X(8), Y(yc - 27), px + X(8), Y(yc - 27), px, Y(yc - 10))
  end
end

local function readoutBox(X, Y, x, yc, w, h, s, col, sc)
  lcd.color(C.black); lcd.drawFilledRectangle(X(x), Y(yc - h / 2), X(w), Y(h))
  lcd.color(C.dim);   lcd.drawRectangle(X(x), Y(yc - h / 2), X(w), Y(h))
  fitFont(s, X(w - 12), 22 * sc)
  lcd.color(col or C.text)
  drawT(X(x + w / 2), Y(yc), s, "c")
end

local function panel(X, Y, x, y, w, h)
  lcd.color(C.panel); lcd.drawFilledRectangle(X(x), Y(y), X(w), Y(h))
  lcd.color(C.rule);  lcd.drawRectangle(X(x), Y(y), X(w), Y(h))
end

local function glassTop(wd, X, Y, sc, w)
  lcd.color(C.rule); lcd.drawFilledRectangle(0, Y(41), w, 1)

  lcd.font(fontFor(15 * sc)); lcd.color(C.text)
  drawT(X(18), Y(21), wd.modelName or "TURBINE", "l", 1.5 * sc)

  local name, class = statusOf(wd)
  local col = classColor(class)
  lcd.font(fontFor(14 * sc))
  local cw = math.max(X(130), textW(name) + X(30))
  local cx = X(392) - cw / 2
  lcd.color(C.panel); lcd.drawFilledRectangle(cx, Y(7), cw, Y(28))
  lcd.color(col);     lcd.drawRectangle(cx, Y(7), cw, Y(28))
  drawT(X(392), Y(21), name, "c")

  local n = wd.alertCount or 0
  lcd.font(fontFor(13 * sc))
  if n == 0 then
    lcd.color(C.green); drawT(X(766), Y(21), "NO ALERTS", "r")
  else
    lcd.color(sevColor(wd.alertMaxSev))
    drawT(X(766), Y(21), n .. (n == 1 and " ALERT" or " ALERTS"), "r")
  end
end

local function glassTabs(wd, X, Y, sc)
  local page = wd.page or 1
  for i = 1, 4 do
    local x, on = TAB_X[i], (i == page)
    lcd.color(on and C.tabOn or C.panel)
    lcd.drawFilledRectangle(X(x), Y(TAB_Y), X(TAB_W), Y(TAB_H))
    lcd.color(on and C.accent or C.rule)
    lcd.drawRectangle(X(x), Y(TAB_Y), X(TAB_W), Y(TAB_H))
    lcd.font(fontFor(14 * sc))
    lcd.color(on and C.accent or C.text)
    drawT(X(x + TAB_W / 2), Y(TAB_Y + TAB_H / 2), TAB_NAMES[i], "c", 1.5 * sc)
  end
  local n = wd.alertCount or 0
  if n > 0 then
    local bx, by = X(TAB_X[4] + TAB_W - 20), Y(TAB_Y + TAB_H / 2)
    lcd.color(sevColor(wd.alertMaxSev))
    lcd.drawFilledCircle(bx, by, math.max(7, 10 * sc))
    lcd.font(fontFor(11 * sc)); lcd.color(C.black)
    drawT(bx, by, tostring(math.min(n, 9)), "c")
  end
end

--------------------------------------------------------------------------
-- PAGE 1  ENGINE
--------------------------------------------------------------------------

local function glassEngine(wd, X, Y, sc)
  local rMax, rAmb, eMax, eAmbF, eRedF = limits(wd)
  local rpm, egt = val(wd.RPM), val(wd.EGT)
  local n1f  = rpm and clamp(rpm / rMax, 0, 1) or nil
  local egtf = egt and clamp(egt / eMax, 0, 1) or nil

  local size = wd.FuelTankSize or 1000
  local left = clamp(wd.fuelLeft or size, 0, size)
  local ff   = size > 0 and left / size or 0
  local res  = size > 0 and (wd.FuelTankAlert or 0) / size or 0
  local fAmb = math.min(res * 2, 1)

  local pMax  = (wd.PumpMax or 60) / 10
  local pAmb  = clamp((wd.PumpAmber or 50) / 10, 0, pMax)
  local pRed  = clamp((wd.PumpRed or 56) / 10, pAmb, pMax)
  local pump  = val(wd.Pump)
  local pf    = pump and clamp(pump / pMax, 0, 1) or nil

  local redF = 0.98
  local ambR = math.min(rAmb, redF)

  local fcol = C.text
  if ff <= res then fcol = C.red elseif ff <= fAmb then fcol = C.amber end

  local rows = {
    { "RPM", "%", n1f,
      { { 0, ambR, C.green }, { ambR, redF, C.amber }, { redF, 1, C.red } },
      n1f and string.format("%.1f", n1f * 100) or "--", "0", "100",
      bandColor(n1f, rAmb, redF) },
    { "EGT", "C", egtf,
      { { 0, eAmbF, C.green }, { eAmbF, eRedF, C.amber }, { eRedF, 1, C.red } },
      egt and string.format("%d", fi(egt)) or "--", "0", string.format("%d", fi(eMax)),
      bandColor(egtf, eAmbF, eRedF) },
    { "FUEL", "ml", ff,
      { { 0, res, C.red }, { res, fAmb, C.amber }, { fAmb, 1, C.green } },
      string.format("%d", fi(left)), "0", string.format("%d", fi(size)), fcol },
    { "PUMP", "V", pf,
      { { 0, pAmb / pMax, C.green }, { pAmb / pMax, pRed / pMax, C.amber },
        { pRed / pMax, 1, C.red } },
      pump and string.format("%.2f", pump) or "--", "0", string.format("%.1f", pMax),
      bandColor(pf, pAmb / pMax, pRed / pMax) },
  }

  for i, r in ipairs(rows) do
    local yc = 100 + (i - 1) * 72
    lcd.font(fontFor(15 * sc)); lcd.color(C.text); drawT(X(18), Y(yc - 8), r[1], "l")
    lcd.font(fontFor(11 * sc)); lcd.color(C.dim);  drawT(X(18), Y(yc + 11), r[2], "l")
    tape(X, Y, 112, 500, yc, r[4], r[3])
    lcd.font(fontFor(10 * sc)); lcd.color(C.dim)
    drawT(X(112), Y(yc + 22), r[6], "l")
    drawT(X(500), Y(yc + 22), r[7], "r")
    readoutBox(X, Y, 514, yc, 90, 34, r[5], r[8], sc)
  end

  panel(X, Y, 618, 56, 148, 282)
  lcd.font(fontFor(11 * sc)); lcd.color(C.accent)
  drawT(X(692), Y(76), "ENDURANCE", "c", 1.5 * sc)
  local es = mss(endurance(wd))
  fitFont(es, X(124), 40 * sc); lcd.color(C.text)
  drawT(X(692), Y(118), es, "c")
  lcd.font(fontFor(11 * sc)); lcd.color(C.dim)
  drawT(X(692), Y(152), "MIN", "c")
  lcd.color(C.rule); lcd.drawFilledRectangle(X(630), Y(172), X(124), 1)

  local ev, tr, th = val(wd.EcuV), wd.trimFrac, wd.thrFrac
  local info = {
    { "FLT TIME", wd.timerVal and mmss(wd.timerVal) or "--:--" },
    { "ECU BATT", ev and string.format("%.1f V", ev) or "--" },
    { "TRIM",     tr and string.format("%d %%", fi(tr * 100)) or "--" },
    { "THR",      th and string.format("%d %%", fi(th * 100)) or "--" },
  }
  for i, it in ipairs(info) do
    local y = 196 + (i - 1) * 30
    lcd.font(fontFor(11 * sc)); lcd.color(C.dim);  drawT(X(630), Y(y), it[1], "l")
    lcd.font(fontFor(14 * sc)); lcd.color(C.text); drawT(X(754), Y(y), it[2], "r")
  end
end

--------------------------------------------------------------------------
-- PAGE 2  FUEL
--------------------------------------------------------------------------

local function glassFuel(wd, X, Y, sc)
  local size  = wd.FuelTankSize or 1000
  local left  = clamp(wd.fuelLeft or size, 0, size)
  local ff    = size > 0 and left / size or 0
  local resMl = wd.FuelTankAlert or 0
  local res   = size > 0 and resMl / size or 0
  local fAmb  = math.min(res * 2, 1)
  local fcol  = C.text
  if ff <= res then fcol = C.red elseif ff <= fAmb then fcol = C.amber end

  lcd.font(fontFor(16 * sc)); lcd.color(C.text)
  drawT(X(18), Y(64), "FUEL", "l", 1.5 * sc)
  lcd.font(fontFor(12 * sc)); lcd.color(C.dim)
  drawT(X(76), Y(64), "ml", "l")
  readoutBox(X, Y, 660, 64, 106, 32, string.format("%d", fi(left)), fcol, sc)

  tape(X, Y, 18, 766, 112,
       { { 0, res, C.red }, { res, fAmb, C.amber }, { fAmb, 1, C.green } }, ff)
  lcd.font(fontFor(10 * sc)); lcd.color(C.dim)
  drawT(X(18), Y(134), "0", "l")
  drawT(X(766), Y(134), string.format("%d", fi(size)), "r")
  if resMl > 0 then
    lcd.color(C.amber)
    drawT(X(math.max(18 + 748 * res, 36)), Y(134), "reserve " .. fi(resMl), "l")
  end

  local flow = wd.flow or 0
  local pump = val(wd.Pump)
  local pMax = (wd.PumpMax or 60) / 10
  local duty = pump and fi(clamp(pump / pMax, 0, 1) * 100) or nil
  local tiles = {
    { "FLOW",      string.format("%d", fi(flow)),        "ml/min" },
    { "USED",      string.format("%d", fi(size - left)), "ml" },
    { "ENDURANCE", mss(endurance(wd)),                   "min" },
    { "PUMP DUTY", duty and tostring(duty) or "--",      "%" },
  }
  for i, t in ipairs(tiles) do
    local x = 18 + (i - 1) * 190
    panel(X, Y, x, 150, 178, 86)
    lcd.font(fontFor(11 * sc)); lcd.color(C.accent)
    drawT(X(x + 14), Y(166), t[1], "l", 1.5 * sc)
    fitFont(t[2], X(150), 34 * sc); lcd.color(C.text)
    drawT(X(x + 14), Y(193), t[2], "l")
    lcd.font(fontFor(11 * sc)); lcd.color(C.dim)
    drawT(X(x + 14), Y(224), t[3], "l")
  end

  panel(X, Y, 18, 248, 748, 90)
  lcd.font(fontFor(11 * sc)); lcd.color(C.accent)
  drawT(X(32), Y(262), "FLOW LAST 60 S", "l", 1.5 * sc)
  lcd.color(C.dim); drawT(X(752), Y(262), "ml/min", "r")

  local hist = wd.flowHist or {}
  local n = #hist
  local gx0, gx1, gy0, gy1 = 34, 750, 276, 328
  lcd.color(C.rule); lcd.drawFilledRectangle(X(gx0), Y(gy1), X(gx1 - gx0), 1)
  if n >= 2 then
    local mx = 100
    for i = 1, n do if hist[i] > mx then mx = hist[i] end end
    mx = mx * 1.15
    local step = (gx1 - gx0) / 59
    lcd.color(C.accent)
    for i = 2, n do
      local xa = gx1 - (n - (i - 1)) * step
      local xb = gx1 - (n - i) * step
      local ya = gy1 - (hist[i - 1] / mx) * (gy1 - gy0)
      local yb = gy1 - (hist[i] / mx) * (gy1 - gy0)
      lcd.drawLine(X(xa), Y(ya), X(xb), Y(yb))
    end
  end
end

--------------------------------------------------------------------------
-- PAGE 3  SYSTEM
--------------------------------------------------------------------------

local function glassSystem(wd, X, Y, sc)
  local bMax = math.max(1, (wd.BattMax or 90) / 10)
  local rows = {
    { "ECU BATT", val(wd.EcuV),    (wd.EcuLow or 70) / 10, (wd.EcuCrit or 60) / 10 },
    { "RX BATT",  val(wd.RXbatt1), (wd.RxLow or 70) / 10,  (wd.RxCrit or 60) / 10 },
  }

  panel(X, Y, 18, 52, 370, 286)
  lcd.font(fontFor(11 * sc)); lcd.color(C.accent)
  drawT(X(32), Y(68), "POWER", "l", 1.5 * sc)

  for i, r in ipairs(rows) do
    local base = 96 + (i - 1) * 104
    local v = r[2]
    local crit = clamp(r[4] / bMax, 0, 1)
    local low  = clamp(r[3] / bMax, crit, 1)
    lcd.font(fontFor(15 * sc)); lcd.color(C.text); drawT(X(32), Y(base), r[1], "l")
    lcd.font(fontFor(11 * sc)); lcd.color(C.dim);  drawT(X(118), Y(base), "V", "l")
    local vf = v and clamp(v / bMax, 0, 1) or nil
    local vc = C.text
    if v and v <= r[4] then vc = C.red elseif v and v <= r[3] then vc = C.amber end
    readoutBox(X, Y, 292, base, 82, 30, v and string.format("%.1f", v) or "--", vc, sc)
    tape(X, Y, 32, 374, base + 48,
         { { 0, crit, C.red }, { crit, low, C.amber }, { low, 1, C.green } }, vf)
    lcd.font(fontFor(10 * sc)); lcd.color(C.dim)
    drawT(X(32), Y(base + 70), "0", "l")
    drawT(X(374), Y(base + 70), string.format("%d", fi(bMax)), "r")
  end

  lcd.color(C.rule); lcd.drawFilledRectangle(X(32), Y(290), X(342), 1)
  lcd.font(fontFor(11 * sc))
  lcd.color(C.dim);   drawT(X(32), Y(306), "ECU LOW / CRIT", "l")
  lcd.color(C.text);  drawT(X(374), Y(306), string.format("%.1f / %.1f V",
        (wd.EcuLow or 70) / 10, (wd.EcuCrit or 60) / 10), "r")
  lcd.color(C.dim);   drawT(X(32), Y(326), "RX LOW / CRIT", "l")
  lcd.color(C.text);  drawT(X(374), Y(326), string.format("%.1f / %.1f V",
        (wd.RxLow or 70) / 10, (wd.RxCrit or 60) / 10), "r")

  panel(X, Y, 400, 52, 366, 286)
  lcd.font(fontFor(11 * sc)); lcd.color(C.accent)
  drawT(X(414), Y(68), "LINK AND ECU", "l", 1.5 * sc)

  local rssi = val(wd.RSSI1) or val(wd.RSSI2)
  local q = rssi and fi(clamp((rssi - 30) / 70, 0, 1) * 100) or nil
  local telOk = alive(wd.RPM) or alive(wd.EGT)
  local name, class = statusOf(wd)

  local have, ok = 0, 0
  for _, k in ipairs({ "RPM", "EGT", "Status", "EcuV", "Pump" }) do
    if wd[k] then
      have = have + 1
      if alive(wd[k]) then ok = ok + 1 end
    end
  end

  local list = {
    { "LINK QUALITY", q and (q .. " %") or "--",
      (q and q < 40) and C.amber or C.text },
    { "TELEMETRY",    telOk and "OK" or "LOST", telOk and C.green or C.red },
    { "ECU",          name, classColor(class) },
    { "SENSORS",      have > 0 and (ok .. " / " .. have) or "--",
      (have > 0 and ok == have) and C.green or C.amber },
    { "RUN TIME",     string.format("%.1f h", (wd.runSecs or 0) / 3600), C.text },
    { "STARTS",       tostring(wd.starts or 0), C.text },
    { "LAST FAULT",   wd.lastFault or "NONE",
      (wd.lastFault and wd.lastFault ~= "NONE") and C.amber or C.text },
    { "ECU TYPE",     ecuName(wd), C.text },
  }
  for i, it in ipairs(list) do
    local y = 96 + (i - 1) * 30
    lcd.font(fontFor(11 * sc)); lcd.color(C.dim);  drawT(X(414), Y(y), it[1], "l")
    lcd.font(fontFor(14 * sc)); lcd.color(it[3]);  drawT(X(752), Y(y), it[2], "r")
    if i < #list then
      lcd.color(C.rule); lcd.drawFilledRectangle(X(414), Y(y + 15), X(338), 1)
    end
  end
end

--------------------------------------------------------------------------
-- PAGE 4  ALERTS
--------------------------------------------------------------------------

local function glassAlerts(wd, X, Y, sc)
  local list = wd.alertList or {}

  lcd.font(fontFor(12 * sc)); lcd.color(C.accent)
  drawT(X(18), Y(66), "ACTIVE  " .. #list, "l", 1.5 * sc)

  local lx = X(190)
  lcd.font(fontFor(10 * sc))
  for _, it in ipairs({ { C.red, "WARNING" }, { C.amber, "CAUTION" }, { C.cyan, "ADVISORY" } }) do
    lcd.color(it[1]); lcd.drawFilledRectangle(lx, Y(62), X(8), Y(8))
    lcd.color(C.dim); drawT(lx + X(14), Y(66), it[2], "l")
    lx = lx + X(14) + textW(it[2]) + X(16)
  end

  lcd.color(C.panel); lcd.drawFilledRectangle(X(658), Y(52), X(108), Y(28))
  lcd.color(C.dim);   lcd.drawRectangle(X(658), Y(52), X(108), Y(28))
  lcd.font(fontFor(13 * sc)); lcd.color(C.text)
  drawT(X(712), Y(66), "ACK ALL", "c")

  if #list == 0 then
    lcd.font(fontFor(15 * sc)); lcd.color(C.dim)
    drawT(X(392), Y(160), "NO ACTIVE ALERTS", "c", 2 * sc)
  end

  for i = 1, math.min(#list, 4) do
    local a = list[i]
    local y = 90 + (i - 1) * 42
    local col = sevColor(a.sev)
    local fill = C.panel
    if not a.acked then
      if a.sev >= 3 then fill = C.dimRed elseif a.sev == 2 then fill = C.dimAmber end
    end
    lcd.color(fill); lcd.drawFilledRectangle(X(18), Y(y), X(748), Y(36))
    lcd.color(col);  lcd.drawRectangle(X(18), Y(y), X(748), Y(36))
    lcd.drawFilledRectangle(X(18), Y(y), math.max(4, X(6)), Y(36))
    lcd.font(fontFor(15 * sc)); drawT(X(36), Y(y + 18), a.name, "l")
    lcd.font(fontFor(12 * sc)); lcd.color(C.text); drawT(X(300), Y(y + 18), a.detail, "l")
    lcd.color(C.dim); drawT(X(752), Y(y + 18), mmss(a.t), "r")
  end
  if #list > 4 then
    lcd.font(fontFor(11 * sc)); lcd.color(C.dim)
    drawT(X(36), Y(264), "+ " .. (#list - 4) .. " MORE", "l")
  end

  lcd.font(fontFor(12 * sc)); lcd.color(C.accent)
  drawT(X(18), Y(282), "HISTORY", "l", 1.5 * sc)
  local hist = wd.hist or {}
  for i = 1, math.min(#hist, 2) do
    local e = hist[i]
    local y = 294 + (i - 1) * 26
    lcd.color(C.panel); lcd.drawFilledRectangle(X(18), Y(y), X(748), Y(22))
    lcd.color(C.rule);  lcd.drawRectangle(X(18), Y(y), X(748), Y(22))
    lcd.font(fontFor(13 * sc)); lcd.color(C.dim); drawT(X(36), Y(y + 11), e.name, "l")
    lcd.font(fontFor(11 * sc))
    drawT(X(300), Y(y + 11), string.format("cleared after %d s", fi(e.dur)), "l")
    drawT(X(752), Y(y + 11), mmss(e.t), "r")
  end
end

--------------------------------------------------------------------------
-- GLASS PAINT AND EVENTS
--------------------------------------------------------------------------

local function paintGlass(wd)
  local w, h = lcd.getWindowSize()
  local kx, ky = w / REF_W, h / REF_H
  wd.kx, wd.ky = kx, ky
  local sc = math.min(kx, ky)
  local X = function(v) return v * kx end
  local Y = function(v) return v * ky end
  local page = wd.page or 1

  lcd.color(C.bg); lcd.drawFilledRectangle(0, 0, w, h)
  glassTop(wd, X, Y, sc, w)
  if     page == 1 then glassEngine(wd, X, Y, sc)
  elseif page == 2 then glassFuel(wd, X, Y, sc)
  elseif page == 3 then glassSystem(wd, X, Y, sc)
  else                  glassAlerts(wd, X, Y, sc) end
  glassTabs(wd, X, Y, sc)
end

-- Touch on a tab, PAGE UP / DOWN, ENTER to acknowledge on the ALERTS page.
-- Constants are checked before use so a missing one cannot match nil == nil.
local function glassEvent(wd, category, value, x, y)
  local handled = false
  if EVT_TOUCH and category == EVT_TOUCH then
    local up = TOUCH_END or TOUCH_START
    if up and value == up and x and y and wd.kx and wd.ky then
      local rx, ry = x / wd.kx, y / wd.ky
      if ry >= TAB_Y - 6 then
        for i = 1, 4 do
          if rx >= TAB_X[i] and rx <= TAB_X[i] + TAB_W then
            wd.page = i
            handled = true
          end
        end
      elseif wd.page == 4 and rx >= 658 and ry >= 52 and ry <= 80 then
        ackAll(wd)
        handled = true
      end
    end
  elseif EVT_KEY and category == EVT_KEY then
    if KEY_PAGE_DOWN and value == KEY_PAGE_DOWN then
      wd.page = (wd.page or 1) % 4 + 1
      handled = true
    elseif KEY_PAGE_UP and value == KEY_PAGE_UP then
      wd.page = ((wd.page or 1) + 2) % 4 + 1
      handled = true
    elseif KEY_ENTER_BREAK and value == KEY_ENTER_BREAK and wd.page == 4 then
      ackAll(wd)
      handled = true
    end
  end
  if handled then lcd.invalidate() end
  return handled
end

--------------------------------------------------------------------------
-- WAKEUP
--------------------------------------------------------------------------

local function wakeup(wd)
  local now = os.clock()

  if not wd.srcReady then
    wd.srcReady = true
    local function try(t) local ok, r = pcall(system.getSource, t); return ok and r or nil end
    wd.txBattSrc = try({ category = CATEGORY_SYSTEM, member = MAIN_VOLTAGE })
    wd.timerSrc  = try({ category = CATEGORY_TIMER,  member = 0 })
    wd.autoStick = try({ category = CATEGORY_ANALOG, member = STICK_MEMBER[wd.StickMode or 2] })
    wd.autoTrim  = try({ category = CATEGORY_TRIM,   member = TRIM_MEMBER[wd.StickMode or 2] })
    wd.autoSlide = try({ category = CATEGORY_ANALOG, member = ANALOG_FIRST_SLIDER })
  end

  wd.txBatt     = val(wd.txBattSrc)
  wd.timerVal   = val(wd.timerSrc)
  wd.thrFrac    = norm(wd.ThrSrc   or wd.autoStick)
  wd.trimFrac   = norm(wd.TrimSrc  or wd.autoTrim)
  wd.sliderFrac = norm(wd.SlideSrc or wd.autoSlide)

  -- fuel
  local size = wd.FuelTankSize or 1000
  if wd.fuelLeft == nil then wd.fuelLeft = size end
  local direct = val(wd.FuelCapacity)

  if direct then
    wd.fuelLeft = clamp(direct, 0, size)
  else
    local pump = val(wd.Pump) or 0
    local dt   = wd.lastT and (now - wd.lastT) or 0
    if dt > 0 and dt < 2 then
      wd.fuelLeft = clamp(wd.fuelLeft - pump * (wd.FuelFactor or 0) * dt / 60, 0, size)
    end
  end
  wd.lastT = now

  if wd.RstSwitch then
    local s = val(wd.RstSwitch)
    if s and s > 0 then wd.fuelLeft = size end
  end

  -- make the fuel percentage available to the rest of the radio
  publishFuel(wd, math.floor((size > 0 and wd.fuelLeft / size or 0) * 100 + 0.5))

  if wd.variant == "kerogl" then glassUpdate(wd, now) end

  -- alarms
  local rpm = val(wd.RPM) or 0
  local running = rpm > (wd.EngineCutRPM or 250) * 100
  if wd.wasRunning and not running then wd.engineCut = true end
  if running then wd.engineCut = false end
  wd.wasRunning = running

  if wd.EngineCutAlertOnOff and wd.engineCut then
    if not wd.lastCut or now - wd.lastCut > (wd.EngineCutCycleTime or 8) then
      wd.lastCut = now
      pcall(system.playFile, SND_ENGCUT)
      pcall(system.playHaptic, 20, 0, 2)
    end
  end
  if wd.FuelAlertOnOff and running
     and wd.fuelLeft <= (wd.FuelTankAlert or 0) then
    if not wd.lastFuel or now - wd.lastFuel > (wd.FuelLowCycleTime or 10) then
      wd.lastFuel = now
      pcall(system.playFile, SND_FUELLOW)
    end
  end

  if not wd.lastPaint or now - wd.lastPaint > 1 / PAINT_HZ then
    wd.lastPaint = now
    lcd.invalidate()
  end
end

--------------------------------------------------------------------------
-- CONFIGURATION
--------------------------------------------------------------------------

local LIMIT_FIELDS = {
  { "RpmMax",   "Max RPM (full scale)", 10000, 400000, DEF_RPM_MAX,   1000, " rpm" },
  { "RpmAmber", "RPM amber from",          50,    100, DEF_RPM_AMBER,    1, " %"   },
  { "EgtMax",   "Max EGT (full scale)",   200,   1400, DEF_EGT_MAX,     10, " C"   },
  { "EgtAmber", "EGT amber from",         100,   1400, DEF_EGT_AMBER,   10, " C"   },
  { "EgtRed",   "EGT red from",           100,   1400, DEF_EGT_RED,     10, " C"   },
}

local NUM_FIELDS = {
  { "FuelTankSize",       "Tank size",         0, 20000, 2000, 10, " ml" },
  { "FuelFactor",         "Fuel factor",       0,   500,   60,  1, " ml/min/V" },
  { "FuelTankAlert",      "Low fuel alert",    0, 20000,  150, 10, " ml" },
  { "FuelLowCycleTime",   "Low fuel repeat",   1,    60,   10,  1, " s" },
  { "EngineCutRPM",       "Engine cut RPM",    0,  2000,  250,  5, " x100" },
  -- Keep this above the length of alert-engine-cut.wav, or the next
  -- repeat starts while the previous one is still playing.
  { "EngineCutCycleTime", "Engine cut repeat", 1,    60,    8,  1, " s" },
}

-- Glass layout. Voltages are stored in tenths of a volt (decimals = 1).
local GLASS_FIELDS = {
  { "PumpMax",   "Pump full scale",    10, 150, 60, 1, " V", 1 },
  { "PumpAmber", "Pump amber from",     0, 150, 50, 1, " V", 1 },
  { "PumpRed",   "Pump red from",       0, 150, 56, 1, " V", 1 },
  { "BattMax",   "Battery scale max",  30, 150, 90, 1, " V", 1 },
  { "EcuLow",    "ECU batt low",        0, 150, 70, 1, " V", 1 },
  { "EcuCrit",   "ECU batt critical",   0, 150, 60, 1, " V", 1 },
  { "RxLow",     "RX batt low",         0, 150, 70, 1, " V", 1 },
  { "RxCrit",    "RX batt critical",    0, 150, 60, 1, " V", 1 },
  { "RssiLow",   "Link low (RSSI)",     0, 100, 45, 1, "",   nil },
}

local ALL_NUM = {}
for _, f in ipairs(LIMIT_FIELDS) do ALL_NUM[#ALL_NUM + 1] = f end
for _, f in ipairs(NUM_FIELDS)   do ALL_NUM[#ALL_NUM + 1] = f end
for _, f in ipairs(GLASS_FIELDS) do ALL_NUM[#ALL_NUM + 1] = f end

local SRC_FIELDS = {
  { "RPM",          "RPM sensor" },
  { "EGT",          "Temp 1  (EGT)" },
  { "Status",       "Temp 2  (ECU status)" },
  { "EcuV",         "ADC 3 / VFAS  (ECU volts)" },
  { "Pump",         "ADC 4 / Current  (pump PW)" },
  { "FuelCapacity", "DIY 1  (fuel, optional)" },
  { "Current",      "Current sensor" },
  { "mAh",          "Consumption sensor" },
  { "RSSI1",        "RSSI 1" },
  { "RSSI2",        "RSSI 2" },
  { "RXbatt1",      "Rx battery 1" },
  { "RXbatt2",      "Rx battery 2" },
}

local function normaliseBands(wd)
  local mx = wd.EgtMax or DEF_EGT_MAX
  wd.EgtRed   = clamp(wd.EgtRed   or DEF_EGT_RED,   0, mx)
  wd.EgtAmber = clamp(wd.EgtAmber or DEF_EGT_AMBER, 0, wd.EgtRed)
end

local function addNumber(line, wd, f)
  local fld = form.addNumberField(line, nil, f[3], f[4],
    function() return wd[f[1]] or f[5] end,
    function(v) wd[f[1]] = v; normaliseBands(wd) end)
  if fld then
    if f[6] then pcall(function() fld:step(f[6]) end) end
    if f[8] then pcall(function() fld:decimals(f[8]) end) end
    if f[7] then pcall(function() fld:suffix(f[7]) end) end
    pcall(function() fld:default(f[5]) end)
  end
end

local function configure(wd)
  local line

  line = form.addLine("ECU type")
  form.addChoiceField(line, nil, ECU_CHOICES,
    function() return wd.Ecu or 1 end,
    function(v) wd.Ecu = v; lcd.invalidate() end)

  line = form.addLine("Show raw status code")
  form.addBooleanField(line, nil,
    function() return wd.ShowRawCode end,
    function(v) wd.ShowRawCode = v; lcd.invalidate() end)

  line = form.addLine("Publish fuel % as sensor")
  form.addBooleanField(line, nil,
    function() return wd.PublishFuel end,
    function(v) wd.PublishFuel = v end)

  line = form.addLine("Stick mode")
  form.addChoiceField(line, nil,
    { { "Mode 1", 1 }, { "Mode 2", 2 }, { "Mode 3", 3 }, { "Mode 4", 4 } },
    function() return wd.StickMode or 2 end,
    function(v) wd.StickMode = v; wd.srcReady = nil end)

  form.addLine("Gauge limits")
  for _, f in ipairs(LIMIT_FIELDS) do
    line = form.addLine("  " .. f[2]); addNumber(line, wd, f)
  end

  form.addLine("Alerts and fuel")
  line = form.addLine("  Low fuel alert")
  form.addBooleanField(line, nil,
    function() return wd.FuelAlertOnOff end,
    function(v) wd.FuelAlertOnOff = v end)
  line = form.addLine("  Engine cut alert")
  form.addBooleanField(line, nil,
    function() return wd.EngineCutAlertOnOff end,
    function(v) wd.EngineCutAlertOnOff = v end)
  for _, f in ipairs(NUM_FIELDS) do
    line = form.addLine("  " .. f[2]); addNumber(line, wd, f)
  end
  line = form.addLine("  Fuel reset switch")
  form.addSwitchField(line, nil,
    function() return wd.RstSwitch end,
    function(v) wd.RstSwitch = v end)

  form.addLine("Glass display")
  line = form.addLine("  Auto-open ALERTS on warning")
  form.addBooleanField(line, nil,
    function() return wd.AutoAlerts end,
    function(v) wd.AutoAlerts = v end)
  line = form.addLine("  Page select (analog source)")
  form.addSourceField(line, nil,
    function() return wd.PageSrc end,
    function(v) wd.PageSrc = v end)
  for _, f in ipairs(GLASS_FIELDS) do
    line = form.addLine("  " .. f[2]); addNumber(line, wd, f)
  end

  form.addLine("Sticks and trims (empty = automatic)")
  for _, f in ipairs({ { "ThrSrc", "  Throttle stick" },
                       { "TrimSrc", "  Throttle trim" },
                       { "SlideSrc", "  Side slider" } }) do
    line = form.addLine(f[2])
    form.addSourceField(line, nil,
      function() return wd[f[1]] end,
      function(v) wd[f[1]] = v end)
  end

  form.addLine("Sensors")
  for _, f in ipairs(SRC_FIELDS) do
    line = form.addLine("  " .. f[2])
    form.addSourceField(line, nil,
      function() return wd[f[1]] end,
      function(v) wd[f[1]] = v end)
  end
end

-- Anything that comes back from storage may have been written by an
-- older version of this widget, so it is validated rather than trusted.
local function numOr(v, default, lo, hi)
  if type(v) ~= "number" then return default end
  if lo and (v < lo or v > hi) then return default end
  return v
end

local function read(wd)
  wd.FuelAlertOnOff      = storage.read("fuelAlert")
  wd.EngineCutAlertOnOff = storage.read("cutAlert")
  for _, f in ipairs(ALL_NUM) do
    wd[f[1]] = numOr(storage.read(f[1]), f[5], f[3], f[4])
  end
  wd.RstSwitch   = storage.read("rstSw")
  wd.StickMode   = numOr(storage.read("stickMode"), 2, 1, 4)
  wd.Ecu         = numOr(storage.read("ecu"),       1, 1, #ECU_KEYS)
  wd.ShowRawCode = storage.read("showRaw") and true or false
  wd.PublishFuel = storage.read("pubFuel")
  if wd.PublishFuel == nil then wd.PublishFuel = true end
  wd.AutoAlerts  = storage.read("autoAlerts") and true or false
  wd.PageSrc     = storage.read("pageSrc")
  wd.fuelSensor, wd.fuelSensorFailed, wd.lastPct, wd.lastPush = nil, nil, nil, nil
  for _, k in ipairs({ "ThrSrc", "TrimSrc", "SlideSrc" }) do wd[k] = storage.read(k) end
  for _, f in ipairs(SRC_FIELDS) do wd[f[1]] = storage.read(f[1]) end
  normaliseBands(wd)
  wd.fuelLeft = wd.FuelTankSize
  wd.arcJobs  = nil
end

local function write(wd)
  storage.write("fuelAlert", wd.FuelAlertOnOff)
  storage.write("cutAlert",  wd.EngineCutAlertOnOff)
  for _, f in ipairs(ALL_NUM) do storage.write(f[1], wd[f[1]]) end
  storage.write("rstSw",     wd.RstSwitch)
  storage.write("stickMode", wd.StickMode)
  storage.write("ecu",       wd.Ecu)
  storage.write("showRaw",   wd.ShowRawCode)
  storage.write("pubFuel", wd.PublishFuel)
  storage.write("autoAlerts", wd.AutoAlerts)
  storage.write("pageSrc", wd.PageSrc)
  for _, k in ipairs({ "ThrSrc", "TrimSrc", "SlideSrc" }) do storage.write(k, wd[k]) end
  for _, f in ipairs(SRC_FIELDS) do storage.write(f[1], wd[f[1]]) end
end

--------------------------------------------------------------------------
-- REGISTRATION  -  three widgets, one codebase
--------------------------------------------------------------------------

local function makeCreate(variant)
  return function()
    local wd = { variant = variant, page = 1 }
    for _, f in ipairs(ALL_NUM) do wd[f[1]] = f[5] end
    wd.FuelAlertOnOff      = true
    wd.EngineCutAlertOnOff = true
    wd.StickMode           = 2
    wd.Ecu                 = 1
    wd.PublishFuel         = true
    wd.fuelLeft            = wd.FuelTankSize
    local ok, m = pcall(function() return model.name() end)
    wd.modelName = ok and m or "MODEL"
    return wd
  end
end

local VARIANTS = {
  { key = "kerogl", name = "KERO Turbine",
    paint = paintGlass, event = glassEvent },
}

local function init()
  for _, v in ipairs(VARIANTS) do
    local def = {
      key       = v.key,
      name      = v.name,
      create    = makeCreate(v.key),
      paint     = function(wd) initColors(); v.paint(wd) end,
      wakeup    = wakeup,
      configure = configure,
      read      = read,
      write     = write,
      title     = false,
    }
    if v.event then def.event = v.event end
    system.registerWidget(def)
  end
end

return { init = init }
