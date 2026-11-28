-- ControlByWeb I/O modules and WebRelays.
--
-- Polls the module's state page (src/controlbyweb/api.lua) and shows each point it reports
-- (src/controlbyweb/points.lua): a relay, input, digital I/O, temperature or humidity sensor as a
-- connection, and every reading as a variable. A relay or digital I/O connection takes the relay
-- commands. It installs over the earlier ControlByWeb driver in place and keeps its connections,
-- variables and settings; src/controlbyweb/earlier.lua converts the readings that driver saved.

--#ifndef DRIVERCENTRAL
DRIVER_GITHUB_REPO = "finitelabs/control4-controlbyweb"
--#endif

require("lib.utils")
require("drivers-common-public.global.handlers")
require("drivers-common-public.global.lib")
require("drivers-common-public.global.timer")

JSON = require("JSON")

local log = require("lib.logging")
local persist = require("lib.persist")
local values = require("lib.values")
local bindings = require("lib.bindings")
local updateSettings = require("lib.update-settings")
--#ifdef DRIVERCENTRAL
local drivercentral = require("lib.drivercentral")
local supportCode = require("lib.support-code")
local diagnostics = require("lib.diagnostics")
--#endif
--#ifndef DRIVERCENTRAL
local driverFilenames = require("lib.driver-filenames")
local githubUpdater = require("lib.github-updater")
--#endif

local Api = require("controlbyweb.api")
local earlier = require("controlbyweb.earlier")
local points = require("controlbyweb.points")

--- The persist key lib.values keeps its records under, where the earlier driver kept its readings.
local VALUES_PERSIST_KEY = "Values"

--- Namespace of the module's connections, keyed by point (relay1, digitalInput2), as the earlier
--- driver saved them.
local BINDING_NS = "controlbyweb"

--- How often the module is polled when it does not say, and the bounds on what it asks for.
local DEFAULT_POLL_MS = 5 * ONE_SECOND
local MIN_POLL_MS = ONE_SECOND
local MAX_POLL_MS = ONE_MINUTE

--- How often the model, serial number and firmware are read again.
local DIAGNOSTICS_MS = ONE_MINUTE

--- A relay's pulse time when Trigger gives none: the module's default, and a digital I/O's.
local DEFAULT_PULSE_MS = ONE_SECOND

--- How long after a pulse ends the state is read again, so the connection shows it off.
local PULSE_SETTLE_MS = 250

--- The longest pulse sent. A longer one would make no timer, leaving a digital I/O on.
local MAX_PULSE_MS = ONE_DAY

--- How many programming commands wait for the module's first state; older ones are dropped.
local MAX_QUEUED = 20

--- Variable values reach storage at most this often; a new variable is written at once.
local VALUES_WRITE_BEHIND_MS = ONE_MINUTE

--- How long the driver waits to try again after the module refuses the login or the secure
--- connection, which only a change on the module or to the properties fixes.
local FATAL_RETRY_MS = 2 * ONE_MINUTE

--- The persist key each digital I/O pulse's end is kept under, so a restart still turns it off.
local PULSES_PERSIST_KEY = "Pulses"

local POLL_TIMER = "Poll"

--- Temperature scale names by the letter a module gives after a reading.
local SCALE_NAMES = { C = "CELSIUS", F = "FAHRENHEIT", K = "KELVIN" }

--- Set once OnDriverLateInit has replayed the properties.
local gInitialized = false

--- The poll interval in use.
local gPollMs = DEFAULT_POLL_MS

--- When the diagnostics page was last read, in C4:GetTime milliseconds.
--- @type number?
local gDiagnosticsAt = nil

--- Each connected point last read, by connection key.
--- @type table<string, ControlByWebPoint>
local gPoints = {}

--- Every point in the module's last state, in tag order, for the programming commands' lists.
--- @type ControlByWebPoint[]
local gState = {}

--- Programming commands that came before the module's first state, oldest first.
--- @type fun()[]
local gQueued = {}

--- When each relay's pulse sent but not yet shown ends, in C4:GetTime milliseconds, by key.
--- @type table<string, number>
local gPulsing = {}

--- The names set on the module, by state tag, which a new point's connection takes.
--- @type table<string, string>
local gNames = {}

--- Connections told their point's state since the last Connect, by key.
--- @type table<string, boolean>
local gNotified = {}

--- The reading each sensor last logged as not a temperature, by key, so a run of them logs once.
--- @type table<string, string>
local gNotTemperature = {}

--- Whether the last request failed, so a run of failures logs once.
local gFailing = false

--- Whether polling waits FATAL_RETRY_MS after a refused login or secure connection.
local gRetrying = false

--- Connections kept for a bound device after the module stopped reporting their point, by key.
--- @type table<string, boolean>
local gKeptBound = {}

--- The state each relay or digital I/O was last sent, until the module answers it, by key.
--- @type table<string, { on: boolean, sent: integer }>
local gIntended = {}

--- Counts the relay and digital I/O commands sent, so only the latest answer clears gIntended.
local gSent = 0

--- The module's HTTP interface. It is given its state handlers once they are defined, below.
local api = Api:new()

--#ifndef DRIVERCENTRAL
--- Every ControlByWeb item on this controller, by device id. The lowest runs updates.
--- @return integer[]
local function getDriverIds()
  local drivers = C4:GetDevicesByC4iName(C4:GetDriverFileName()) or {}
  local ids = {}
  for id in pairs(drivers) do
    ids[#ids + 1] = tointeger(id)
  end
  table.sort(ids)
  return ids
end
--#endif

--- @param status string
local function setStatus(status)
  UpdateProperty("Driver Status", status)
end

-- ─── Connections ───────────────────────────────────────────────────────────

--- The scale of a temperature sensor's reading, or nil for a reading that is not a temperature: a
--- sensor port with nothing on it, or a humidity sensor.
--- @param point ControlByWebPoint
--- @return string? scale
local function temperatureScale(point)
  if point.class ~= "TEMPERATURE_VALUE" or point.number == nil then
    return nil
  end
  return SCALE_NAMES[TemperatureScaleLetter(point.unit or "") or ""]
end

--- Tells a connection its point's state.
--- @param point ControlByWebPoint
--- @param binding Binding
local function notify(point, binding)
  if point.class ~= "TEMPERATURE_VALUE" and point.class ~= "HUMIDITY_VALUE" then
    SendToProxy(binding.bindingId, point.text == "1" and "CLOSED" or "OPENED", {}, "NOTIFY")
    gNotified[point.key] = true
    return
  end
  local scale = point.class == "HUMIDITY_VALUE" and "PERCENT" or temperatureScale(point)
  if scale == nil then
    return
  end
  local params = SensorValueParams(point.number, scale)
  if not gNotified[point.key] then
    local first = TableDeepCopy(params)
    first.STATUS = "active"
    SendToProxy(binding.bindingId, "VALUE_INITIALIZE", first, "NOTIFY")
  end
  SendToProxy(binding.bindingId, "VALUE_CHANGED", params, "NOTIFY")
  gNotified[point.key] = true
end

--- Whether a command can go to the module now, logging why not.
--- @param name string The point's name, for the log.
--- @param what string The command, for the log.
--- @return boolean
local function canSend(name, what)
  if not api:isConfigured() then
    log:warn("%s: no IP Address is set; %s not sent", name, what)
    return false
  end
  --#ifdef DRIVERCENTRAL
  if not drivercentral:licensed() then
    log:warn("%s: no active license; %s not sent", name, what)
    return false
  end
  --#endif
  return true
end

--- @class ControlByWebPulse
--- @field endsAt number When the pulse ends, in C4:GetTime milliseconds.
--- @field ms number How long it was sent to last.

--- The digital I/O pulses still to be turned off, by key.
--- @return table<string, ControlByWebPulse>
local function savedPulses()
  return persist:get(PULSES_PERSIST_KEY, {})
end

--- Keeps a digital I/O's pulse, or forgets it with nil.
--- @param key string
--- @param pulse ControlByWebPulse?
local function savePulse(key, pulse)
  local pulses = savedPulses()
  if pulses[key] == nil and pulse == nil then
    return
  end
  pulses[key] = pulse
  persist:set(PULSES_PERSIST_KEY, next(pulses) ~= nil and pulses or nil)
end

--- Turns a digital I/O off, forgetting its pulse once the module answers, unless a later
--- Trigger saved another. A failed off is kept, so the next connect sends it again.
--- @param kind ControlByWebPointKind
--- @param index string
--- @param pulse ControlByWebPulse The pulse this off ends.
local function pulseOff(kind, index, pulse)
  local key = kind .. index
  api:set(kind, index, false):next(function()
    if Select(savedPulses(), key, "endsAt") == pulse.endsAt then
      savePulse(key, nil)
    end
  end, function(failure)
    if not failure.stale then
      log:warn("%s: turning it off after Trigger failed: %s", Select(gPoints, key, "connection") or key, failure.error)
    end
  end)
end

--- Turns a digital I/O off when its pulse ends, or now if it has. A clock that moved since the
--- pulse was sent never makes it last longer than it was sent for: one now before the pulse
--- could have started turns it off at once.
--- @param kind ControlByWebPointKind
--- @param index string
--- @param pulse ControlByWebPulse
local function armPulseOff(kind, index, pulse)
  local now = C4:GetTime()
  local left = pulse.endsAt - now
  if now < pulse.endsAt - pulse.ms then
    left = 0
  end
  left = math.min(left, pulse.ms, MAX_PULSE_MS)
  if left < 1 then
    pulseOff(kind, index, pulse)
    return
  end
  SetTimer("Pulse " .. kind .. index, left, function()
    pulseOff(kind, index, pulse)
  end)
end

--- Runs a relay or digital I/O command from its connection.
--- @param kind ControlByWebPointKind
--- @param index string
--- @param strCommand string
--- @param tParams table?
local function relayCommand(kind, index, strCommand, tParams)
  log:trace("relayCommand(%s, %s, %s, %s)", kind, index, strCommand, tParams)
  local key = kind .. index
  local name = Select(gPoints, key, "connection") or key
  if not canSend(name, strCommand) then
    return
  end
  local isRelay = kind == points.Kind.RELAY
  -- A command not yet answered decides what a toggle sends, so two in a row both count
  local on = Select(gIntended, key, "on")
  if on == nil then
    on = Select(gPoints, key, "text") == "1"
  end
  local request, pulseMs, intended
  if strCommand == "ON" or strCommand == "CLOSE" then
    intended = true
    request = api:set(kind, index, true)
  elseif strCommand == "OFF" or strCommand == "OPEN" then
    intended = false
    request = api:set(kind, index, false)
  elseif strCommand == "TOGGLE" then
    intended = not on
    request = isRelay and api:toggle(index, on) or api:set(kind, index, not on)
  elseif strCommand == "TRIGGER" then
    local ms = tonumber_locale(Select(tParams, "TIME"))
    ms = ms ~= nil and ms > 0 and ms or nil
    if ms ~= nil and ms > MAX_PULSE_MS then
      log:warn("%s: a pulse of %s ms is longer than a day; pulsing for a day", name, ms)
      ms = MAX_PULSE_MS
    end
    pulseMs = ms or DEFAULT_PULSE_MS
    gPulsing[key] = C4:GetTime() + pulseMs + PULSE_SETTLE_MS
    if isRelay then
      request = api:pulse(index, ms and ms / ONE_SECOND)
    else
      -- Digital I/O has no pulse of its own, so the driver turns it off again
      request = api:set(kind, index, true)
    end
  else
    log:debug("%s: %s is not a relay command", name, strCommand)
    return
  end

  gSent = gSent + 1
  local sent = gSent
  gIntended[key] = intended ~= nil and { on = intended, sent = sent } or nil
  local function answered()
    gPulsing[key] = nil
    if Select(gIntended, key, "sent") == sent then
      gIntended[key] = nil
    end
  end
  request:next(function()
    log:debug("%s sent to %s", strCommand, name)
    -- The state its answer showed has the relay on
    answered()
  end, function(failure)
    answered()
    if not failure.stale then
      log:warn("%s to %s failed: %s", strCommand, name, failure.error)
    end
  end)
  if pulseMs == nil then
    CancelTimer("Pulse " .. key)
    savePulse(key, nil)
  elseif isRelay then
    SetTimer("Pulse " .. key, pulseMs + PULSE_SETTLE_MS, function()
      api:poll()
    end)
  else
    local pulse = { endsAt = C4:GetTime() + pulseMs, ms = pulseMs }
    savePulse(key, pulse)
    armPulseOff(kind, index, pulse)
  end
end

--- Sets up a connection's handlers: commands for a relay or digital I/O, and its state for a
--- device bound to it.
--- @param key string
--- @param binding Binding
local function registerBinding(key, binding)
  local kind, index = key:match("^(%a+)(%d+)$")
  if binding.class == "RELAY" then
    RFP[binding.bindingId] = function(_, strCommand, tParams)
      relayCommand(kind, index, strCommand, tParams)
    end
  end
  OBC[binding.bindingId] = function(_, _, bIsBound)
    local point = gPoints[key]
    if bIsBound and point ~= nil then
      gNotified[key] = nil
      notify(point, binding)
    end
  end
end

-- ─── State ─────────────────────────────────────────────────────────────────

--- A point's value in its variable's type.
--- @param point ControlByWebPoint
--- @return string|number|boolean|nil
local function variableValue(point)
  if point.varType == "BOOL" then
    return point.text == "1"
  elseif point.varType == "NUMBER" then
    return point.number
  end
  return point.text
end

--- Shows the module's model, serial number and firmware.
--- @param info table<string, any>
local function showDiagnostics(info)
  local function text(tag)
    local value = Select(info, tag)
    return type(value) == "string" and value ~= "" and value or "N/A"
  end
  persist:defer(function()
    values:update("Serial Number", text("serialNumber"), "STRING")
    values:update("Model Number", text("modelNumber"), "STRING")
    values:update("Firmware Revision", text("firmwareRevision"), "STRING")
  end)
end

--- Reads the module's state, and its names and diagnostics when they are due. The names come
--- first, so a connection the state adds takes its name on the module.
local function poll()
  local now = C4:GetTime()
  if gDiagnosticsAt ~= nil and now - gDiagnosticsAt < DIAGNOSTICS_MS then
    api:poll()
    return
  end
  gDiagnosticsAt = now
  -- A failure here is the poll's to report
  api
    :readNames()
    :next(function(names)
      gNames = names
    end, function() end)
    :next(function()
      api:poll()
    end)
  api:readDiagnostics():next(showDiagnostics, function() end)
end

--- Polls the module every `ms`.
--- @param ms number
local function startPolling(ms)
  gPollMs = ms
  SetTimer(POLL_TIMER, ms, poll, true)
end

--- Shows a state the module answered with: its connections, its variables and what each bound
--- device is told. Connections for points the module no longer reports are removed, unless a
--- device is bound to them.
--- @param state ControlByWebState
local function onState(state)
  if gFailing then
    log:info("The module answers again")
  end
  gFailing = false
  if gRetrying then
    gRetrying = false
    startPolling(gPollMs)
  end
  setStatus("Connected")
  gState = state.points
  persist:defer(function()
    local abandoned = TableDeepCopy(bindings:getDynamicBindings(BINDING_NS))
    local shown = {}
    for _, point in ipairs(state.points) do
      local binding
      local saved = point.key ~= nil and bindings:getDynamicBinding(BINDING_NS, point.key) or nil
      local existed = saved ~= nil
      -- A humidity sensor, or one that has read nothing yet, keeps a Temperature connection only
      -- if a project already has one, so a humidity sensor's first missed reading adds none.
      local humiditySensor = point.humidity ~= nil or (point.humidityKey ~= nil and point.number == nil)
      if point.humidityKey ~= nil and temperatureScale(point) == nil then
        -- Kept while its sensor reads no temperature, so a reading it misses does not remove it
        abandoned[point.humidityKey] = nil
      end
      if point.key ~= nil and (existed or not humiditySensor) then
        -- A new connection takes the point's name on the module; one a project has keeps its own,
        -- as the bindings library renames a connection given another name
        local name = Select(saved, "displayName") or gNames[point.tag] or point.connection
        binding = bindings:getOrAddDynamicBinding(BINDING_NS, point.key, "PROXY", true, name, point.class)
        if binding == nil then
          log:error("No connection left for %s; the driver has run out of connection ids", point.connection)
        else
          abandoned[point.key] = nil
          shown[point.key] = point
          if not existed then
            registerBinding(point.key, binding)
          end
        end
      end
      if point.class == "TEMPERATURE_VALUE" and temperatureScale(point) == nil then
        -- Its variable and connection keep the last temperature
        if point.humidity ~= nil then
          gNotTemperature[point.key] = nil
        elseif gNotTemperature[point.key] ~= point.text then
          gNotTemperature[point.key] = point.text
          log:debug("%s reads %s, not a temperature", point.connection, point.text)
        end
      else
        if point.key ~= nil then
          gNotTemperature[point.key] = nil
        end
        local changed = values:update(point.variable, variableValue(point), point.varType)
        if binding ~= nil and (changed or not gNotified[point.key]) then
          notify(point, binding)
        end
      end
    end
    gPoints = shown
    local reported = {}
    for _, point in ipairs(state.points) do
      if point.key ~= nil then
        reported[point.key] = true
      end
    end
    for key in pairs(savedPulses()) do
      if not reported[key] then
        CancelTimer("Pulse " .. key)
        savePulse(key, nil)
      end
    end
    for key in pairs(gKeptBound) do
      if abandoned[key] == nil then
        gKeptBound[key] = nil
      end
    end
    for key, binding in pairs(abandoned) do
      gNotified[key] = nil
      if next(C4:GetBoundConsumerDevices(C4:GetDeviceID(), binding.bindingId) or {}) ~= nil then
        -- The installer bound it, so it stays for the point to come back
        if not gKeptBound[key] then
          gKeptBound[key] = true
          log:info(
            "Keeping connection %s; the module no longer reports it, but a device is bound to it",
            binding.displayName
          )
        end
      else
        log:info("Removing connection %s; the module no longer reports it", binding.displayName)
        bindings:deleteBinding(BINDING_NS, key)
      end
    end
    values:update("Last Poll Time", os.date(), "STRING")
  end)
  local queued = gQueued
  gQueued = {}
  for _, run in ipairs(queued) do
    run()
  end
end

--- A state read or command the module did not answer, or refused.
--- @param failure ControlByWebFailure
local function onFailure(failure)
  if not gFailing then
    log:warn("The module did not answer: %s", failure.error)
    -- A sensor's reading is no longer current; the next state initializes it again
    for key, point in pairs(gPoints) do
      local binding = bindings:getDynamicBinding(BINDING_NS, key)
      if
        gNotified[key]
        and binding ~= nil
        and (point.class == "TEMPERATURE_VALUE" or point.class == "HUMIDITY_VALUE")
      then
        SendToProxy(binding.bindingId, "VALUE_UNAVAILABLE", { STATUS = "offline" }, "NOTIFY")
        gNotified[key] = nil
      end
    end
  end
  gFailing = true
  if #gQueued > 0 then
    log:warn("%d programming command(s) dropped: the module has not answered", #gQueued)
    gQueued = {}
  end
  if failure.unauthorized or failure.secure then
    -- Polling again would only be refused again
    gRetrying = true
    SetTimer(POLL_TIMER, FATAL_RETRY_MS, function()
      -- The retry is a normal poll; only another refusal waits again
      gRetrying = false
      startPolling(gPollMs)
      poll()
    end)
    local reason = failure.unauthorized and "Wrong username or password" or "No secure connection to the module"
    setStatus(string.format("%s (retry in %d min)", reason, FATAL_RETRY_MS / ONE_MINUTE))
  elseif failure.empty then
    setStatus("The module reports no relays, inputs or sensors")
  else
    setStatus("Module not responding")
  end
end

api:setHandlers({ onState = onState, onFailure = onFailure })

-- ─── Connection ────────────────────────────────────────────────────────────

--- Connects to the module the properties name, or says what is missing.
local function connect()
  log:trace("connect()")
  CancelTimer(POLL_TIMER)
  for name in pairs(Timer) do
    if type(name) == "string" and name:find("^Pulse ") then
      CancelTimer(name)
    end
  end
  gPulsing = {}
  gIntended = {}
  gFailing = false
  gRetrying = false
  gDiagnosticsAt = nil
  gNotified = {}
  gNames = {}
  gState = {}
  api:configure(
    Properties["IP Address"],
    Properties["Username"],
    Properties["Password"],
    Properties["Use HTTPS"] == "On"
  )
  if not gInitialized then
    return
  end
  --#ifdef DRIVERCENTRAL
  if not drivercentral:licensed() then
    api:configure(nil)
    setStatus(drivercentral.UNLICENSED_STATUS)
    return
  end
  --#endif
  if not api:isConfigured() then
    setStatus("Set the IP Address to the module's address")
    return
  end
  setStatus("Connecting")
  for key, pulse in pairs(savedPulses()) do
    local kind, index = key:match("^(%a+)(%d+)$")
    local valid = kind ~= nil and type(Select(pulse, "endsAt")) == "number" and type(Select(pulse, "ms")) == "number"
    if not valid or C4:GetTime() - pulse.endsAt > ONE_DAY then
      -- Too old to be this module's pulse still
      savePulse(key, nil)
    else
      armPulseOff(kind, index, pulse)
    end
  end
  startPolling(DEFAULT_POLL_MS)
  poll()
  api:readRefresh():next(function(seconds)
    if seconds == nil then
      return
    end
    local ms = InRange(math.floor(seconds * ONE_SECOND), MIN_POLL_MS, MAX_POLL_MS)
    if ms ~= gPollMs then
      log:debug("Polling every %d ms, as the module asks", ms)
      startPolling(ms)
    end
  end, function()
    -- A module without state.json is polled at the default
  end)
end

--#ifdef DRIVERCENTRAL
--- DriverCentral's license gate: without a license the driver stops polling, and with one it
--- connects again.
--- @param licensed boolean
local function licenseChanged(licensed)
  if not licensed then
    log:warn("No active license; polling stopped")
  end
  connect()
end
--#endif

-- ─── Programming commands ──────────────────────────────────────────────────

--- The kinds each programming command's list offers.
local RELAY_KINDS = { [points.Kind.RELAY] = true, [points.Kind.DIGITAL_IO] = true }
local REGISTER_KINDS = { [points.Kind.REGISTER] = true }
local COUNTER_KINDS = { [points.Kind.COUNTER] = true }
local ANALOG_OUTPUT_KINDS = { [points.Kind.ANALOG_OUTPUT] = true }

--- A point's name in a command's list: the driver's name for it, then its name on the module.
--- @param point ControlByWebPoint
--- @return string base The driver's name, which a saved choice is matched by.
--- @return string label
local function choiceLabel(point)
  local base = point.connection or point.variable
  local name = gNames[point.tag]
  return base, name ~= nil and string.format("%s (%s)", base, name) or base
end

--- The points of `kinds` in the module's last state, as a command's list shows them.
--- @param kinds table<ControlByWebPointKind, boolean>
--- @return string[] labels
local function choices(kinds)
  local labels = {}
  for _, point in ipairs(gState) do
    if kinds[point.kind] then
      local _, label = choiceLabel(point)
      table.insert(labels, label)
    end
  end
  return labels
end

--- The point a command's choice names, matched by the driver's name so a name changed on the
--- module keeps the programming working. Logs and returns nil for one the module no longer reports.
--- @param kinds table<ControlByWebPointKind, boolean>
--- @param choice string?
--- @param command string For the log.
--- @return ControlByWebPoint?
local function chosen(kinds, choice, command)
  local wanted = tostring(choice or ""):match("^(.-) %(.*%)$") or tostring(choice or "")
  for _, point in ipairs(gState) do
    if kinds[point.kind] and choiceLabel(point) == wanted then
      return point
    end
  end
  log:warn("%s: the module reports no %s", command, choice or "point")
  return nil
end

--- Sets a register, counter or analog output from a programming command.
--- @param kinds table<ControlByWebPointKind, boolean>
--- @param choice string?
--- @param text string? The value, as programming gives it.
--- @param command string For the log.
local function writePoint(kinds, choice, text, command)
  local point = chosen(kinds, choice, command)
  if point == nil then
    return
  end
  local value = tonumber_locale(text)
  if value == nil then
    log:warn("%s: %s is not a number; not sent", command, text or "no value")
    return
  end
  if not canSend(point.variable, command) then
    return
  end
  api:write(point.tag, value):next(nil, function(failure)
    if not failure.stale then
      log:warn("%s to %s failed: %s", command, point.variable, failure.error)
    end
  end)
end

--- The pulse time a programming command gives, in the TIME a connection's Trigger takes. Seconds
--- that are not a positive number are ignored, with a warning.
--- @param text string? Seconds, or blank for the default pulse time.
--- @param command string For the log.
--- @return table params
local function pulseParams(text, command)
  if IsEmpty(text) then
    return {}
  end
  local seconds = tonumber_locale(text)
  if seconds == nil or seconds ~= seconds or seconds <= 0 then
    log:warn("%s: Seconds %s is not a positive number; using the default pulse time", command, text)
    return {}
  end
  return { TIME = seconds * ONE_SECOND }
end

--- Runs a programming command now, or once the module's first state is read, as its lists and
--- choices come from that state.
--- @param command string For the log.
--- @param run fun()
local function program(command, run)
  if not canSend(command, command) then
    return
  end
  if #gState > 0 then
    run()
    return
  end
  if #gQueued >= MAX_QUEUED then
    log:warn("%s: more than %d commands wait for the module; dropping the oldest", command, MAX_QUEUED)
    table.remove(gQueued, 1)
  end
  log:debug("%s waits for the module's first state", command)
  table.insert(gQueued, run)
end

function GCPL.Set_Relay(paramName)
  return paramName == "Relay" and choices(RELAY_KINDS) or {}
end

function EC.Set_Relay(tParams)
  log:trace("EC.Set_Relay(%s)", tParams)
  program("Set Relay", function()
    local point = chosen(RELAY_KINDS, Select(tParams, "Relay"), "Set Relay")
    if point ~= nil then
      relayCommand(point.kind, point.index, Select(tParams, "State") == "On" and "ON" or "OFF")
    end
  end)
end

function GCPL.Toggle_Relay(paramName)
  return paramName == "Relay" and choices(RELAY_KINDS) or {}
end

function EC.Toggle_Relay(tParams)
  log:trace("EC.Toggle_Relay(%s)", tParams)
  program("Toggle Relay", function()
    local point = chosen(RELAY_KINDS, Select(tParams, "Relay"), "Toggle Relay")
    if point ~= nil then
      relayCommand(point.kind, point.index, "TOGGLE")
    end
  end)
end

function GCPL.Pulse_Relay(paramName)
  return paramName == "Relay" and choices(RELAY_KINDS) or {}
end

function EC.Pulse_Relay(tParams)
  log:trace("EC.Pulse_Relay(%s)", tParams)
  program("Pulse Relay", function()
    local point = chosen(RELAY_KINDS, Select(tParams, "Relay"), "Pulse Relay")
    if point ~= nil then
      relayCommand(point.kind, point.index, "TRIGGER", pulseParams(Select(tParams, "Seconds"), "Pulse Relay"))
    end
  end)
end

function GCPL.Pulse_Relay_If_Off(paramName)
  return paramName == "Relay" and choices(RELAY_KINDS) or {}
end

--- Pulses only a relay the module last read as off, so a pulse already running is not restarted.
function EC.Pulse_Relay_If_Off(tParams)
  log:trace("EC.Pulse_Relay_If_Off(%s)", tParams)
  program("Pulse Relay If Off", function()
    local point = chosen(RELAY_KINDS, Select(tParams, "Relay"), "Pulse Relay If Off")
    if point == nil then
      return
    end
    local pulsing = gPulsing[point.key]
    if point.text == "1" or (pulsing ~= nil and C4:GetTime() < pulsing) then
      log:debug("Pulse Relay If Off: %s is on; not pulsed", point.connection)
      return
    end
    relayCommand(point.kind, point.index, "TRIGGER", pulseParams(Select(tParams, "Seconds"), "Pulse Relay If Off"))
  end)
end

function GCPL.Set_Register(paramName)
  return paramName == "Register" and choices(REGISTER_KINDS) or {}
end

function EC.Set_Register(tParams)
  log:trace("EC.Set_Register(%s)", tParams)
  program("Set Register", function()
    writePoint(REGISTER_KINDS, Select(tParams, "Register"), Select(tParams, "Value"), "Set Register")
  end)
end

function GCPL.Set_Counter(paramName)
  return paramName == "Counter" and choices(COUNTER_KINDS) or {}
end

function EC.Set_Counter(tParams)
  log:trace("EC.Set_Counter(%s)", tParams)
  program("Set Counter", function()
    writePoint(COUNTER_KINDS, Select(tParams, "Counter"), Select(tParams, "Value"), "Set Counter")
  end)
end

function GCPL.Set_Analog_Output(paramName)
  return paramName == "Output" and choices(ANALOG_OUTPUT_KINDS) or {}
end

function EC.Set_Analog_Output(tParams)
  log:trace("EC.Set_Analog_Output(%s)", tParams)
  program("Set Analog Output", function()
    writePoint(ANALOG_OUTPUT_KINDS, Select(tParams, "Output"), Select(tParams, "Value"), "Set Analog Output")
  end)
end

-- ─── Updates ───────────────────────────────────────────────────────────────

--#ifndef DRIVERCENTRAL
--- Updates the driver from the GitHub repository.
--- @param forceUpdate? boolean Update even if already up to date.
function UpdateDrivers(forceUpdate)
  log:trace("UpdateDrivers(%s)", forceUpdate)
  githubUpdater
    :updateAll(DRIVER_GITHUB_REPO, driverFilenames, Properties["Update Channel"] == "Prerelease", forceUpdate)
    :next(function(updatedDrivers)
      if updatedDrivers and #updatedDrivers > 0 then
        log:info("Updated driver(s): %s", table.concat(updatedDrivers, ","))
      end
    end, function(err)
      log:warn("Driver update failed: %s", err)
    end)
end

function EC.Update_Drivers()
  log:trace("EC.Update_Drivers()")
  log:print("Updating drivers")
  UpdateDrivers(true)
end
--#endif

-- ─── Lifecycle ─────────────────────────────────────────────────────────────

function OnDriverInit()
  --#ifdef DRIVERCENTRAL
  drivercentral:startClient()
  --#else
  C4:AllowExecute(true)
  --#endif
  gInitialized = false
  log:setLogName(C4:GetDeviceData(C4:GetDeviceID(), "name"))
  log:setLogLevel(Properties["Log Level"])
  log:setLogMode(Properties["Log Mode"])
  log:trace("OnDriverInit()")

  local ids = {}
  for id, variable in pairs(C4:GetDeviceVariables(C4:GetDeviceID()) or {}) do
    ids[variable.name] = tonumber(id)
  end
  local converted = earlier.values(persist:get(VALUES_PERSIST_KEY), ids)
  if converted ~= nil then
    log:info("Converting the earlier ControlByWeb driver's saved readings")
    persist:set(VALUES_PERSIST_KEY, converted)
  end
  -- Early, so the devices bound to the connections and programming on the variables work before
  -- the first poll. Connections first, so a failure restoring the values leaves them their handlers.
  bindings:restoreBindings()
  for key, binding in pairs(bindings:getDynamicBindings(BINDING_NS)) do
    registerBinding(key, binding)
  end
  values:setWriteBehind(VALUES_WRITE_BEHIND_MS)
  values:restoreValues()
  -- There from the first load, so programming can use them before the module answers
  for _, name in ipairs(points.INFO_VARIABLES) do
    if values:getValue(name) == nil then
      values:update(name, "n/a", "STRING")
    end
  end
end

function OnDriverLateInit()
  log:trace("OnDriverLateInit()")
  if not CheckMinimumVersion("Driver Status") then
    return
  end

  -- The router runs each handler in its own xpcall and reports its error, so the rest still run.
  for p, _ in pairs(Properties) do
    OnPropertyChanged(p)
  end

  --#ifndef DRIVERCENTRAL
  -- Only the lowest ControlByWeb item checks, at most every 30 min, and only when Automatic
  -- Updates is On. The DriverCentral build leaves updates to DriverCentral.
  SetTimer("UpdateCheck", 30 * ONE_MINUTE, function()
    local isLeader = Select(getDriverIds(), 1) == C4:GetDeviceID()
    if isLeader and toboolean(Properties["Automatic Updates"]) then
      log:info("Checking for driver update (leader instance)")
      UpdateDrivers()
    end
  end, true)
  --#endif

  gInitialized = true
  connect()
  --#ifdef DRIVERCENTRAL
  drivercentral:startGate(licenseChanged)
  --#endif
end

--#ifdef DRIVERCENTRAL
OnDriverLateInit = diagnostics:wrapLateInit(OnDriverLateInit)
--#endif

function OnDriverDestroyed()
  log:trace("OnDriverDestroyed()")
  values:flush()
  KillAllTimers()
end

-- ─── Property handlers (OPC dispatch) ──────────────────────────────────────

function OPC.Driver_Status(propertyValue)
  log:trace("OPC.Driver_Status(%s)", propertyValue)
  if not gInitialized then
    UpdateProperty("Driver Status", "Initializing", false)
  end
end

function OPC.Driver_Version(propertyValue)
  log:trace("OPC.Driver_Version(%s)", propertyValue)
  C4:UpdateProperty("Driver Version", C4:GetDriverConfigInfo("version"))
end

function OPC.Log_Level(propertyValue)
  log:trace("OPC.Log_Level(%s)", propertyValue)
  log:setLogLevel(propertyValue)
end

function OPC.Log_Mode(propertyValue)
  log:trace("OPC.Log_Mode(%s)", propertyValue)
  log:setLogMode(propertyValue)
  CancelTimer("LogMode")
  if not log:isEnabled() then
    return
  end
  log:warn("Log mode '%s' will expire in 3 hours", propertyValue)
  SetTimer("LogMode", 3 * ONE_HOUR, function()
    log:warn("Setting log mode to 'Off' (timer expired)")
    UpdateProperty("Log Mode", "Off", true)
  end)
end

function OPC.IP_Address(propertyValue)
  log:trace("OPC.IP_Address(%s)", propertyValue)
  if gInitialized then
    -- Another module's outputs are not this driver's to turn off
    persist:set(PULSES_PERSIST_KEY, nil)
  end
  connect()
end

function OPC.Use_HTTPS(propertyValue)
  log:trace("OPC.Use_HTTPS(%s)", propertyValue)
  connect()
end

function OPC.Username(propertyValue)
  log:trace("OPC.Username(%s)", propertyValue)
  connect()
end

OPC.suppressDebug["Password"] = true

--- Not logged: the value is the password.
function OPC.Password()
  log:trace("OPC.Password()")
  connect()
end

function OPC.Automatic_Updates(propertyValue)
  log:trace("OPC.Automatic_Updates(%s)", propertyValue)
  if gInitialized then
    updateSettings:share("Automatic Updates", propertyValue)
  end
end

--#ifndef DRIVERCENTRAL
function OPC.Update_Channel(propertyValue)
  log:trace("OPC.Update_Channel(%s)", propertyValue)
  if gInitialized then
    updateSettings:share("Update Channel", propertyValue)
  end
end
--#endif

--- An update setting changed on another item.
function EC.SET_UPDATE_SETTING(params)
  log:trace("EC.SET_UPDATE_SETTING(%s)", params)
  updateSettings:take(params)
end

--#ifdef DRIVERCENTRAL
--- Not logged: the value is the code.
function OPC.Support_Code(propertyValue)
  supportCode:enter(propertyValue)
end

--- Turns Cloud Monitoring on or off.
--- @param propertyValue string
function OPC.Cloud_Monitoring(propertyValue)
  log:trace("OPC.Cloud_Monitoring(%s)", propertyValue)
  diagnostics:setEnabled(propertyValue == "Enabled")
end

--- Prints a diagnostics report, and sends it while Cloud Monitoring is on.
function EC.DiagnosticsSnapshot()
  log:trace("EC.DiagnosticsSnapshot()")
  diagnostics:dumpSnapshot()
end
--#endif
