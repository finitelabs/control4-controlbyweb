--- The ControlByWeb state parser and the conversion of the earlier driver's saved readings:
--- every profile's state page read into points, the connection keys, names and variable types
--- the earlier driver used, and its saved readings converted to lib.values records.
---
--- Run from the driver root:
---   make test
--- or:
---   ./test/run_test.sh test_controlbyweb_points.lua

require("c4_shim")
require("lib.utils")

local T = require("testlib")
local CBW = require("controlbyweb_fixtures")
local points = require("controlbyweb.points")
local earlier = require("controlbyweb.earlier")

--- A profile's state page as the driver reads it.
--- @param profile string
--- @return ControlByWebState
local function stateOf(profile)
  return points.parse(ParseXml(CBW.Module.new(profile):stateXml()).datavalues)
end

--- @param state ControlByWebState
--- @return table<string, ControlByWebPoint>
local function byVariable(state)
  local map = {}
  for _, point in ipairs(state.points) do
    map[point.variable] = point
  end
  return map
end

T.section("A 400 Series module's points")
do
  local state = stateOf("x410-e")
  T.eq("its dialect", state.dialect, points.Dialect.SERIES_400)
  local p = byVariable(state)
  T.eq("relay 1's connection", { p["Relay 1 State"].key, p["Relay 1 State"].connection, p["Relay 1 State"].class }, {
    "relay1",
    "Relay 1",
    "RELAY",
  })
  T.eq("input 4's connection", { p["Input 4 State"].key, p["Input 4 State"].connection, p["Input 4 State"].class }, {
    "digitalInput4",
    "Input 4",
    "CONTACT_SENSOR",
  })
  T.eq(
    "sensor 1's connection",
    { p["Sensor 1 Temp"].key, p["Sensor 1 Temp"].connection, p["Sensor 1 Temp"].class },
    { "oneWireSensor1", "Temperature 1", "TEMPERATURE_VALUE" }
  )
  T.eq("sensor 1 reads its number and unit", { p["Sensor 1 Temp"].number, p["Sensor 1 Temp"].unit }, { 71.6, "F" })
  T.eq("the supply voltage reads without its unit", p["Voltage Input"].number, 1.9)
  T.eq("the register is text", p["Register 1"].varType, "STRING")
  T.eq("the clock is the onboard timestamp", p["Onboard Timestamp"].number, 1795800000)
  T.eq("the serial number and time zone are no point", { p["serialNumber"], p["timezoneOffset"] }, {})
  local order = {}
  for _, point in ipairs(state.points) do
    table.insert(order, point.tag)
  end
  local sorted = { unpack(order) }
  table.sort(sorted)
  T.eq("points come in tag order, the same on every load", order, sorted)
end

T.section("A 400 Series module with digital I/O")
do
  local p = byVariable(stateOf("x420"))
  local io1 = p["Digital I/O 1 State"]
  T.truthy("digital I/O 1 is a point", io1)
  T.eq("its connection is a relay", io1 and { io1.key, io1.connection, io1.class }, {
    "digitalIO1",
    "Digital I/O 1",
    "RELAY",
  })
end

T.section("A numbered module's points")
do
  local state = stateOf("xw-210-i")
  T.eq("its dialect", state.dialect, points.Dialect.NUMBERED)
  local p = byVariable(state)
  T.eq("relay1state is relay 1", { p["Relay 1 State"].key, p["Relay 1 State"].connection }, { "relay1", "Relay 1" })
  T.eq(
    "input1state is input 1, keyed as the earlier driver keyed it",
    { p["Input 1 State"].key, p["Input 1 State"].class },
    { "digitalInput1", "CONTACT_SENSOR" }
  )
  T.eq("count1 is counter 1", p["Counter 1"].number, 23)
  T.eq("time is the onboard timestamp", p["Onboard Timestamp"].number, 1795800000)
  T.eq("vin is the supply voltage", p["Voltage Input"].number, 9.577)
end

T.section("Every profile reads without an error")
do
  for _, profile in ipairs({
    "webrelay-10",
    "webrelay-400",
    "webrelay-original",
    "x400-expansion",
    "x401",
    "x405",
    "x410-e",
    "x412",
    "x418",
    "x420",
    "xw-210-i",
  }) do
    local ok, state = pcall(stateOf, profile)
    T.truthy(profile, ok and type(state.points) == "table", state)
  end
end

T.section("Readings")
do
  T.eq("a temperature with its unit", { points.reading("71.6 F") }, { 71.6, "F" })
  T.eq("a negative temperature", { points.reading("-4.5 C") }, { -4.5, "C" })
  T.eq("a sensor port with nothing on it", { points.reading("x.x") }, {})
  T.eq("a plain number", { points.reading("0.00") }, { 0 })
  T.eq("an empty reading", { points.reading("") }, {})
end

T.section("Variable types by name")
do
  for name, varType in pairs({
    ["Relay 1 State"] = "BOOL",
    ["Input 12 State"] = "BOOL",
    ["Digital I/O 3 State"] = "BOOL",
    ["Sensor 2 Temp"] = "NUMBER",
    ["On Time 1"] = "NUMBER",
    ["Total On Time 1"] = "NUMBER",
    ["Counter 4"] = "NUMBER",
    ["Frequency 1"] = "NUMBER",
    ["Analog Input 2"] = "NUMBER",
    ["Register 3"] = "STRING",
    ["Voltage Input"] = "NUMBER",
    ["Onboard Timestamp"] = "NUMBER",
    ["Frequency Input"] = "NUMBER",
    ["Last Poll Time"] = "STRING",
    ["Serial Number"] = "STRING",
    ["Model Number"] = "STRING",
    ["Firmware Revision"] = "STRING",
  }) do
    T.eq(name, points.variableType(name), varType)
  end
  T.eq("a relay with no number", points.variableType("Relay State"), nil)
  T.eq("a name the driver does not use", points.variableType("Humidity 1"), nil)
end

T.section("The earlier driver's saved readings")
do
  local migrated = earlier.values({
    ["Last Poll Time"] = "Fri Nov 27 09:00:00 2026",
    ["Serial Number"] = "00:0C:C8:A1:00:01",
    ["Model Number"] = "X-410-E",
    ["Firmware Revision"] = "3.06",
    ["Relay 1 State"] = "1",
    ["Input 4 State"] = "0",
    ["Sensor 1 Temp"] = "71.6",
    ["Register 1"] = "0",
    ["Voltage Input"] = "1.9 V",
    ["Onboard Timestamp"] = "1795800000",
    ["Mystery"] = "x",
  })
  T.eq("a relay's state", migrated["Relay 1 State"].value, true)
  T.eq("an input's state", migrated["Input 4 State"].value, false)
  T.eq("a temperature", migrated["Sensor 1 Temp"].value, 71.6)
  T.eq("a register stays text", migrated["Register 1"].value, "0")
  T.eq("a reading saved with its unit", migrated["Voltage Input"].value, 1.9)
  T.eq("each takes its type", {
    migrated["Relay 1 State"].varType,
    migrated["Sensor 1 Temp"].varType,
    migrated["Register 1"].varType,
  }, { "BOOL", "NUMBER", "STRING" })
  T.eq("the module's own variables come first", {
    migrated["Last Poll Time"].index,
    migrated["Serial Number"].index,
    migrated["Model Number"].index,
    migrated["Firmware Revision"].index,
  }, { 1, 2, 3, 4 })
  T.eq("the rest follow by name", {
    migrated["Input 4 State"].index,
    migrated["Onboard Timestamp"].index,
    migrated["Register 1"].index,
    migrated["Relay 1 State"].index,
    migrated["Sensor 1 Temp"].index,
    migrated["Voltage Input"].index,
  }, { 5, 6, 7, 8, 9, 10 })
  T.eq("a name the driver does not use is dropped", migrated["Mystery"], nil)

  T.eq("records leave nothing to convert", earlier.values(TableDeepCopy(migrated)), nil)
  T.eq("nor does nothing saved", earlier.values(nil), nil)
end

T.section("An earlier reading saved from an empty element")
do
  -- The earlier driver saved what the page parsed to, and an empty element parses as a table
  local migrated = earlier.values({
    ["Register 1"] = {},
    ["Relay 1 State"] = "1",
  })
  T.eq("is converted as empty text", migrated and migrated["Register 1"], {
    index = 1,
    varType = "STRING",
    value = "",
  })
  T.eq("beside the others", migrated and migrated["Relay 1 State"].index, 2)
  T.eq("an entry alone like it is converted too", earlier.values({ ["Register 1"] = {} }), {
    ["Register 1"] = { index = 1, varType = "STRING", value = "" },
  })
  T.eq("a record keeps its place", earlier.values({ A = { index = 4 }, ["Counter 1"] = "3" })["Counter 1"].index, 5)
end

T.finish()
