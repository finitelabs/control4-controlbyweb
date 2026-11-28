--- The ControlByWeb driver installed over the earlier ControlByWeb driver in place: the
--- connections keep their ids and the devices bound to them, the variables keep their ids and
--- values, and relay commands and variables work before the module first answers, after the
--- update and after a Director restart.
---
--- Run from the driver root:
---   make test
--- or:
---   ./test/run_test.sh test_controlbyweb_dropin.lua

local T = require("testlib")
local CBW = require("controlbyweb_fixtures")

local PROPS = { ["IP Address"] = "192.0.2.10", Username = "admin", Password = "webrelay" }

--- The connections the earlier driver saved, at ids other than this driver would give them.
local SAVED_BINDINGS = {
  relay1 = { "Relay 1", "RELAY", 5030 },
  relay2 = { "Relay 2", "RELAY", 5031 },
  digitalInput4 = { "Input 4", "CONTACT_SENSOR", 5032 },
  oneWireSensor1 = { "Temperature 1", "TEMPERATURE_VALUE", 5033 },
}

--- The readings the earlier driver saved, as text by variable name, and its variables' types.
local SAVED_VALUES = {
  { "Relay 1 State", "1", "BOOL" },
  { "Relay 2 State", "0", "BOOL" },
  { "Input 4 State", "1", "BOOL" },
  { "Sensor 1 Temp", "70.2", "NUMBER" },
  { "Voltage Input", "1.9 V", "NUMBER" },
  { "Last Poll Time", "Fri Nov 27 09:00:00 2026", "STRING" },
  { "Serial Number", "00:0C:C8:A1:00:01", "STRING" },
  { "Model Number", "X-410-E", "STRING" },
  { "Firmware Revision", "3.06", "STRING" },
}

--- A bound device's id and binding.
local PEER_DEVICE, PEER_BINDING = 300, 1

--- Each variable's id by name, as Director lists them.
--- @return table<string, integer>
local function variableIds()
  local ids = {}
  for id, variable in pairs(C4:GetDeviceVariables(C4:GetDeviceID())) do
    if variable.hidden ~= "True" then
      ids[variable.name] = tonumber(id)
    end
  end
  return ids
end

--- An item as the earlier driver left it: its saved connections and readings, its variables in the
--- order its polls added them, and a device bound to relay 1.
--- @param extra table<string, table>? More saved connections, in SAVED_BINDINGS' form.
--- @return table<string, integer> ids Each variable's id.
local function installEarlierDriver(extra)
  CBW.fresh()
  local saved = { controlbyweb = {} }
  local all = {}
  for key, binding in pairs(SAVED_BINDINGS) do
    all[key] = binding
  end
  for key, binding in pairs(extra or {}) do
    all[key] = binding
  end
  for key, binding in pairs(all) do
    saved.controlbyweb[key] = {
      key = key,
      bindingId = binding[3],
      type = "PROXY",
      provider = true,
      displayName = binding[1],
      class = binding[2],
    }
    C4:AddDynamicBinding(binding[3], "PROXY", true, binding[1], binding[2], false, false)
  end
  CBW.saveAsEarlierDriver("ConnectionBindings", saved)
  local values = {}
  for _, entry in ipairs(SAVED_VALUES) do
    values[entry[1]] = entry[2]
    C4:AddVariable(entry[1], entry[2], entry[3], true, false)
  end
  CBW.saveAsEarlierDriver("Values", values)
  C4:Bind(C4:GetDeviceID(), SAVED_BINDINGS.relay1[3], PEER_DEVICE, PEER_BINDING, "RELAY")
  return variableIds()
end

--- Whether the device bound to relay 1 still is.
--- @return boolean
local function peerBound()
  for _, connection in ipairs(ShimConnections()) do
    if connection.providerBinding == SAVED_BINDINGS.relay1[3] and connection.consumer == PEER_DEVICE then
      return true
    end
  end
  return false
end

--- The connections Director shows, by name, with their ids.
--- @return table<string, integer>
local function connections()
  local map = {}
  for id, binding in pairs(ShimDynamicBindings()) do
    map[binding.name] = id
  end
  return map
end

--- Each variable's id under the earlier driver.
--- @type table<string, integer>
local earlierIds

T.section("The update in place, with the module not answering yet")
do
  earlierIds = installEarlierDriver()
  local ids = earlierIds
  T.truthy("the earlier driver's relay 1 is bound", peerBound())
  local module = CBW.Module.new("x410-e")
  module.down = true
  CBW.reload("update")
  CBW.load(PROPS)

  local shown = connections()
  for _, binding in pairs(SAVED_BINDINGS) do
    T.eq(binding[1] .. " keeps its id", shown[binding[1]], binding[3])
  end
  T.truthy("the device bound to relay 1 stays bound", peerBound())

  local after = variableIds()
  for _, entry in ipairs(SAVED_VALUES) do
    T.eq(entry[1] .. " keeps its id", after[entry[1]], ids[entry[1]])
  end
  T.eq("the variables keep their values", {
    Variables["Relay 1 State"],
    Variables["Input 4 State"],
    Variables["Sensor 1 Temp"],
    Variables["Voltage Input"],
    Variables["Model Number"],
  }, { "1", "1", "70.2", "1.9", "X-410-E" })

  module.requests = {}
  ReceivedFromProxy(SAVED_BINDINGS.relay1[3], "OFF", {})
  T.eq("relay 1 takes a command before the module first answers", module:commands(), { "relay1State=0" })
end

T.section("A Director restart before the module first answers")
do
  local module = CBW.current
  CBW.reload("restart")
  CBW.load(PROPS)
  T.eq("the module still does not answer", module.down, true)
  local after = variableIds()
  for _, entry in ipairs(SAVED_VALUES) do
    T.eq(entry[1] .. " comes back at its id", after[entry[1]], earlierIds[entry[1]])
  end
  -- Relay 1 is still on: the Off sent while the module did not answer never reached it
  T.eq("with the earlier driver's values", {
    Variables["Relay 1 State"],
    Variables["Input 4 State"],
    Variables["Sensor 1 Temp"],
    Variables["Voltage Input"],
    Variables["Serial Number"],
  }, { "1", "1", "70.2", "1.9", "00:0C:C8:A1:00:01" })
end

T.section("The module answers after the update")
do
  local module = CBW.current
  module.down = false
  local before = connections()
  CBW.clock.run(5000)
  T.eq("it connects", Properties["Driver Status"], "Connected")
  local shown = connections()
  for _, binding in pairs(SAVED_BINDINGS) do
    T.eq(binding[1] .. " still has its id", shown[binding[1]], binding[3])
  end
  T.truthy("relay 3 gets a connection", shown["Relay 3"])
  local taken = {}
  for _, binding in pairs(SAVED_BINDINGS) do
    taken[binding[3]] = true
  end
  T.falsy("at an id no saved connection has", taken[shown["Relay 3"]])
  T.eq("the saved ones were all there before", before["Relay 1"], SAVED_BINDINGS.relay1[3])
  T.eq("relay 1 shows the module's state", Variables["Relay 1 State"], "0")
  T.eq(
    "the device bound to relay 1 is told it",
    CBW.commandsTold(SAVED_BINDINGS.relay1[3])[#CBW.commandsTold(SAVED_BINDINGS.relay1[3])],
    "OPENED"
  )
  T.truthy("the device bound to relay 1 stays bound", peerBound())
end

T.section("A Director restart after the update")
do
  local ids = variableIds()
  local module = CBW.current
  module.down = true
  CBW.reload("restart")
  CBW.load(PROPS)
  local after = variableIds()
  for _, entry in ipairs(SAVED_VALUES) do
    T.eq(entry[1] .. " comes back at its id", after[entry[1]], ids[entry[1]])
  end
  T.eq("relay 3's variable comes back at its id", after["Relay 3 State"], ids["Relay 3 State"])
  T.eq("with its last value", Variables["Sensor 1 Temp"], "71.6")
  local shown = connections()
  for _, binding in pairs(SAVED_BINDINGS) do
    T.eq(binding[1] .. " comes back at its id", shown[binding[1]], binding[3])
  end
  module.requests = {}
  ReceivedFromProxy(SAVED_BINDINGS.relay2[3], "ON", {})
  T.eq("relay 2 takes a command before the module first answers", module:commands(), { "relay2State=1" })
end

T.section("The update in place on OS 3")
do
  ShimVariableRename(false)
  installEarlierDriver()
  local module = CBW.Module.new("x410-e")
  module.down = true
  CBW.reload("update")
  CBW.load(PROPS)
  T.eq("the variables keep their values", { Variables["Relay 1 State"], Variables["Sensor 1 Temp"] }, { "1", "70.2" })
  module.down = false
  CBW.clock.run(5000)
  T.eq("and follow the module", Variables["Relay 1 State"], "0")
  ShimVariableRename(true)
end

T.section("A Director restart after the update on OS 3")
do
  ShimVariableRename(false)
  local ids = installEarlierDriver()
  local module = CBW.Module.new("x410-e")
  module.down = true
  CBW.reload("update")
  CBW.load(PROPS)
  CBW.reload("restart")
  CBW.load(PROPS)
  local after = variableIds()
  for _, entry in ipairs(SAVED_VALUES) do
    T.eq(entry[1] .. " comes back at its earlier id", after[entry[1]], ids[entry[1]])
  end
  ShimVariableRename(true)
end

T.section("An earlier reading saved from an empty element")
do
  installEarlierDriver()
  local saved = {}
  for _, entry in ipairs(SAVED_VALUES) do
    saved[entry[1]] = entry[2]
  end
  saved["Register 1"] = {}
  CBW.saveAsEarlierDriver("Values", saved)
  local module = CBW.Module.new("x410-e")
  module.down = true
  CBW.reload("update")
  local ok, err = pcall(CBW.load, PROPS)
  T.truthy("the driver loads", ok, err)
  T.eq("its variables keep their values", Variables["Relay 1 State"], "1")
  module.requests = {}
  ReceivedFromProxy(SAVED_BINDINGS.relay1[3], "OFF", {})
  T.eq("relay 1 takes a command", module:commands(), { "relay1State=0" })
end

T.section("Values that fail to restore")
do
  installEarlierDriver()
  local module = CBW.Module.new("x410-e")
  module.down = true
  CBW.reload("update")
  local source = debug.getinfo(1, "S").source:match("^@(.*)/") or "."
  package.preload["lib.values"] = function()
    local values = dofile(source .. "/../src/lib/values.lua")
    function values:restoreValues()
      error("a record that does not restore")
    end
    return values
  end
  T.falsy("the init fails", pcall(CBW.load, PROPS))
  -- Director runs the late init after a failed init
  pcall(ShimLateInit)
  package.preload["lib.values"] = nil
  module.requests = {}
  ReceivedFromProxy(SAVED_BINDINGS.relay1[3], "OFF", {})
  T.eq("relay 1 still takes a command", module:commands(), { "relay1State=0" })
end

T.section("A humidity sensor in a project the earlier driver left")
do
  local saved = { oneWireSensor2 = { "Temperature 2", "TEMPERATURE_VALUE", 5034 } }
  local ids = installEarlierDriver(saved)
  local module = CBW.Module.new("x410-e")
  table.insert(module.tags, "oneWireSensor2")
  module.values.oneWireSensor2 = "45.0 %"
  CBW.reload("update")
  CBW.load(PROPS)
  local shown = connections()
  for _, binding in pairs(SAVED_BINDINGS) do
    T.eq(binding[1] .. " keeps its id", shown[binding[1]], binding[3])
  end
  T.eq("the sensor's earlier Temperature 2 keeps its id", shown["Temperature 2"], 5034)
  T.truthy("humidity 2 gets a connection", shown["Humidity 2"])
  local taken = { [5034] = true }
  for _, binding in pairs(SAVED_BINDINGS) do
    taken[binding[3]] = true
  end
  T.falsy("at an id no saved connection has", taken[shown["Humidity 2"]])
  T.eq("and a variable", Variables["Humidity 2"], "45")
  local after = variableIds()
  for _, entry in ipairs(SAVED_VALUES) do
    T.eq(entry[1] .. " keeps its variable id", after[entry[1]], ids[entry[1]])
  end
  CBW.reload("restart")
  CBW.load(PROPS)
  T.eq("a restart keeps humidity 2 at its id", connections()["Humidity 2"], shown["Humidity 2"])
end

T.section("The update in place, with the module serving the names set on it")
do
  installEarlierDriver()
  CBW.Module.new("x410-e", { names = true })
  CBW.reload("update")
  CBW.load(PROPS)
  local shown = connections()
  for _, binding in pairs(SAVED_BINDINGS) do
    T.eq(binding[1] .. " keeps its name and id", shown[binding[1]], binding[3])
  end
  T.eq("and none takes the module's name", { shown["Door Contact"], shown["Attic Temp"] }, {})
end

T.finish()
