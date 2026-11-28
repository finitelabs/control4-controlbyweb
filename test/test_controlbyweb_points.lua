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

T.section("The points each profile reports")
do
  --- Each point as kind, number, reading and unit, in the order the driver shows them.
  --- @param profile string
  --- @return string dialect
  --- @return string[] points
  local function summary(profile)
    local state = stateOf(profile)
    local list = {}
    for _, point in ipairs(state.points) do
      table.insert(
        list,
        string.format("%s%s=%s%s", point.kind, point.index, point.text, point.unit and (" " .. point.unit) or "")
      )
    end
    return state.dialect, list
  end
  local sensors = {}
  for i = 3, 8 do
    table.insert(sensors, "oneWireSensor" .. i .. "=x.x")
  end
  for profile, expected in pairs({
    ["webrelay-10"] = {
      "numbered",
      {
        "count1=0",
        "count2=0",
        "extvar0=0.00",
        "extvar1=0.00",
        "extvar2=0.00",
        "extvar3=0.00",
        "extvar4=0.00",
        "hightime1=0.000",
        "hightime2=0.000",
        "digitalInput1=0",
        "digitalInput2=0",
        "relay10=0",
        "relay1=0",
        "relay2=0",
        "relay3=0",
        "relay4=0",
        "relay5=0",
        "relay6=0",
        "relay7=0",
        "relay8=0",
        "relay9=0",
        "oneWireSensor1=69.8 F",
        "oneWireSensor2=H41.2",
        "humiditySensor2=H41.2 %",
        sensors[1],
        sensors[2],
        sensors[3],
        sensors[4],
        sensors[5],
        sensors[6],
        "utcTime=1795800000",
      },
    },
    ["webrelay-400"] = { "400", { "digitalInput1=0", "relay1=0", "utcTime=1795800000", "vin=24.1 V V" } },
    ["webrelay-original"] = {
      "original",
      { "digitalInput1=0", "rebootstate=0", "relay1=0", "totalreboots=0" },
    },
    ["x400-expansion"] = {
      "400",
      {
        "digitalInput1=0",
        "digitalInput2=0",
        "digitalInput3=0",
        "digitalInput4=0",
        "digitalInput5=0",
        "digitalInput6=0",
        "digitalInput7=0",
        "digitalInput8=0",
        "oneWireSensor1=72.5 F F",
        "register1=0",
        "register2=0",
        "relay1=0",
        "relay2=0",
        "relay3=0",
        "relay4=0",
        "relay5=0",
        "relay6=0",
        "relay7=0",
        "relay8=0",
        "utcTime=1795800000",
        "vin=24.1 V V",
      },
    },
    ["x401"] = {
      "400",
      {
        "count1=0.00",
        "digitalInput1=0",
        "digitalInput2=0",
        "frequency1=0.00",
        "onTime1=0.00",
        "oneWireSensor1=68.0 F F",
        "oneWireSensor2=x.x",
        "register1=0",
        "relay1=0",
        "relay2=0",
        "totalOnTime1=0.00",
        "utcTime=1795800000",
        "vin=24.1 V V",
      },
    },
    ["x405"] = {
      "400",
      {
        "oneWireSensor1=68.4 F F",
        "oneWireSensor2=41.5 % %",
        "humiditySensor2=41.5 % %",
        "oneWireSensor3=20.2 C C",
        "oneWireSensor4=x.x",
        "utcTime=1795800000",
        "vin=24.1 V V",
      },
    },
    ["x410-e"] = {
      "400",
      {
        "digitalInput1=0",
        "digitalInput2=0",
        "digitalInput3=0",
        "digitalInput4=1",
        "oneWireSensor1=71.6 F F",
        "register1=0",
        "relay1=0",
        "relay2=0",
        "relay3=0",
        "relay4=0",
        "utcTime=1795800000",
        "vin=1.9 V V",
      },
    },
    ["x412"] = {
      "400",
      {
        "analogInput1=4.96",
        "analogInput2=4.96",
        "analogInput3=4.97",
        "analogInput4=0.00",
        "relay1=0",
        "relay2=0",
        "relay3=0",
        "relay4=0",
        "utcTime=1795800000",
        "vin=24.1 V V",
      },
    },
    ["x418"] = {
      "400",
      {
        "analogInput1=0.00",
        "analogInput2=1.25",
        "analogInput3=2.50",
        "analogInput4=3.75",
        "analogInput5=5.00",
        "analogInput6=6.25",
        "analogInput7=7.50",
        "analogInput8=10.00",
        "utcTime=1795800000",
        "vin=24.1 V V",
      },
    },
    ["x420"] = {
      "400",
      {
        "digitalIO1=0",
        "digitalIO2=0",
        "digitalIO3=1",
        "digitalIO4=0",
        "frequencyInput=0.00",
        "utcTime=1795800000",
        "vin=24.1 V V",
      },
    },
    ["xw-210-i"] = {
      "numbered",
      {
        "count1=23",
        "digitalInput1=0",
        "register1=0.00",
        "register2=0.00",
        "register3=0.00",
        "register4=0.00",
        "relay1=0",
        "sensorAlarm1=0",
        "sensorAlarm2=0",
        "sensorAlarm3=0",
        "sensorAlarm4=0",
        "oneWireSensor1=70.1 F",
        "oneWireSensor2=x.x",
        "oneWireSensor3=x.x",
        "oneWireSensor4=x.x",
        "utcTime=1795800000",
        "vin=9.577",
      },
    },
  }) do
    local dialect, list = summary(profile)
    T.eq(profile .. ": its dialect", dialect, expected[1])
    T.eq(profile .. ": its points", list, expected[2])
  end
end

T.section("Temperatures and the original WebRelay's tags")
do
  local p = byVariable(stateOf("webrelay-10"))
  T.eq(
    "sensor1temp is temperature 1, in the page's unit",
    { p["Sensor 1 Temp"].key, p["Sensor 1 Temp"].connection, p["Sensor 1 Temp"].number, p["Sensor 1 Temp"].unit },
    { "oneWireSensor1", "Temperature 1", 69.8, "F" }
  )
  p = byVariable(stateOf("xw-210-i"))
  T.eq(
    "sensor1 is temperature 1, in the page's unit",
    { p["Sensor 1 Temp"].key, p["Sensor 1 Temp"].connection, p["Sensor 1 Temp"].number, p["Sensor 1 Temp"].unit },
    { "oneWireSensor1", "Temperature 1", 70.1, "F" }
  )
  T.eq("a reading's own unit wins over the page's", points.point("sensor1", "41.5 %", "F").unit, "%")
  T.eq("the page's unit is not given to a port with nothing on it", points.point("sensor2", "x.x", "F").unit, nil)
  p = byVariable(stateOf("webrelay-original"))
  T.eq(
    "relaystate is relay 1",
    { p["Relay 1 State"].key, p["Relay 1 State"].connection, p["Relay 1 State"].class },
    { "relay1", "Relay 1", "RELAY" }
  )
  T.eq(
    "inputstate is input 1",
    { p["Input 1 State"].key, p["Input 1 State"].connection, p["Input 1 State"].class },
    { "digitalInput1", "Input 1", "CONTACT_SENSOR" }
  )
end

T.section("Humidity sensors")
do
  local p = byVariable(stateOf("x405"))
  local humidity = p["Humidity 2"]
  T.eq(
    "a 400 Series sensor reading % is humidity 2",
    humidity and { humidity.key, humidity.connection, humidity.class, humidity.number, humidity.varType },
    { "humiditySensor2", "Humidity 2", "HUMIDITY_VALUE", 41.5, "NUMBER" }
  )
  T.eq("its sensor stays sensor 2, read as no temperature", { p["Sensor 2 Temp"].key, p["Sensor 2 Temp"].unit }, {
    "oneWireSensor2",
    "%",
  })
  T.eq("a temperature sensor is no humidity", { p["Humidity 1"], p["Humidity 3"], p["Sensor 1 Temp"].humidity }, {})
  T.eq("every sensor names its humidity connection", p["Sensor 4 Temp"].humidityKey, "humiditySensor4")
  p = byVariable(stateOf("webrelay-10"))
  humidity = p["Humidity 2"]
  T.eq(
    "a WebRelay-10 sensor reading H41.2 is humidity 2",
    humidity and { humidity.key, humidity.connection, humidity.number },
    { "humiditySensor2", "Humidity 2", 41.2 }
  )
  T.eq("the page's unit is not given to a humidity", p["Sensor 2 Temp"].unit, nil)
  T.eq("a port with nothing on it is no humidity", points.point("sensor3temp", "x.x", "F").humidity, nil)
end

T.section("The older models' other readings")
do
  local p = byVariable(stateOf("xw-210-i"))
  T.eq(
    "s1Alrm is sensor 1's alarm",
    { p["Sensor 1 Alarm"].varType, p["Sensor 1 Alarm"].text, p["Sensor 1 Alarm"].key },
    { "BOOL", "0", nil }
  )
  T.truthy("and each sensor has one", p["Sensor 4 Alarm"])
  p = byVariable(stateOf("webrelay-10"))
  T.eq("hightime1 is input 1's high time", { p["Input 1 High Time"].varType, p["Input 1 High Time"].number }, {
    "NUMBER",
    0,
  })
  T.eq(
    "extvar0 is external variable 0",
    { p["External Variable 0"].varType, p["External Variable 0"].number },
    { "NUMBER", 0 }
  )
  T.truthy("and extvar4 is external variable 4", p["External Variable 4"])
  p = byVariable(stateOf("webrelay-original"))
  T.eq("rebootstate is the reboot state", { p["Reboot State"].varType, p["Reboot State"].number }, { "NUMBER", 0 })
  T.eq("totalreboots is the reboot count", { p["Total Reboots"].varType, p["Total Reboots"].number }, { "NUMBER", 0 })
  T.eq("a numbered alarm tag with no number is no point", points.point("sAlrm", "0"), nil)
end

T.section("Analog inputs in every form")
do
  local analog = points.point("an2state", "3.21")
  T.eq(
    "an older model's an2state is analog input 2",
    analog and { analog.kind, analog.variable, analog.number },
    { points.Kind.ANALOG_INPUT, "Analog Input 2", 3.21 }
  )
  local p = byVariable(stateOf("x418"))
  T.eq("a 400 Series analogInput8 is analog input 8", p["Analog Input 8"].number, 10)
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
    ["Humidity 1"] = "NUMBER",
    ["Sensor 2 Alarm"] = "BOOL",
    ["Input 1 High Time"] = "NUMBER",
    ["External Variable 0"] = "NUMBER",
    ["Reboot State"] = "NUMBER",
    ["Total Reboots"] = "NUMBER",
    ["Last Poll Time"] = "STRING",
    ["Serial Number"] = "STRING",
    ["Model Number"] = "STRING",
    ["Firmware Revision"] = "STRING",
  }) do
    T.eq(name, points.variableType(name), varType)
  end
  T.eq("a relay with no number", points.variableType("Relay State"), nil)
  T.eq("a name the driver does not use", points.variableType("Dew Point 1"), nil)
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

T.section("The earlier driver's saved readings with their variables' ids")
do
  local migrated = earlier.values({
    ["Last Poll Time"] = "Fri Nov 27 09:00:00 2026",
    ["Relay 1 State"] = "1",
    ["Input 4 State"] = "0",
    ["Register 1"] = "0",
  }, { ["Relay 1 State"] = 1001, ["Input 4 State"] = 1002, ["Last Poll Time"] = 1003 })
  T.eq("go in the order of the ids, then the rest", {
    migrated["Relay 1 State"].index,
    migrated["Input 4 State"].index,
    migrated["Last Poll Time"].index,
    migrated["Register 1"].index,
  }, { 1, 2, 3, 4 })
end

T.section("The names set on the module")
do
  T.eq(
    "a named point, its tag starting with a capital or not",
    points.names({ "relay1", "relay2", "vin" }, { "GarageDoor", "poolLights2", "vin" }),
    { relay1 = "Garage Door", relay2 = "Pool Lights 2" }
  )
  T.eq(
    "pages listing different points at a position give no names",
    points.names({ "relay1", "relay2", "vin" }, { "relay2", "gateOpener", "vin" }),
    {}
  )
  T.eq("pages of different lengths give none", points.names({ "relay1" }, { "gateOpener", "vin" }), {})
end

T.finish()
