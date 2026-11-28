-- Reads a ControlByWeb state page into the points the driver shows. A module reports each input
-- and output as one tag: relay1, digitalInput2 and oneWireSensor1 on the 400 Series, relay1state
-- and input1state on the older numbered models, with sensor1temp or sensor1 for a temperature, and
-- relaystate and inputstate on the original WebRelay. Every point keeps the connection key, variable
-- name and type the earlier ControlByWeb driver gave it, since projects refer to them. A sensor
-- that reads humidity ("41.5 %" on the 400 Series, "H41.2" on the WebRelay-10) is also a humidity
-- point of its own.

require("drivers-common-public.global.lib")
require("lib.utils")

local M = {}

--- @enum ControlByWebDialect
M.Dialect = {
  --- 400 Series and the current WebRelays: relay1, digitalInput1, relay1=1.
  SERIES_400 = "400",
  --- Older numbered models such as the XW-210-I: relay1state, input1state, relay1State=1.
  NUMBERED = "numbered",
  --- The original WebRelay, with one relay: relaystate, inputstate, relayState=1.
  ORIGINAL = "original",
}

--- @enum ControlByWebPointKind
M.Kind = {
  RELAY = "relay",
  INPUT = "digitalInput",
  SENSOR = "oneWireSensor",
  DIGITAL_IO = "digitalIO",
  ON_TIME = "onTime",
  TOTAL_ON_TIME = "totalOnTime",
  COUNTER = "count",
  FREQUENCY = "frequency",
  ANALOG_INPUT = "analogInput",
  ANALOG_OUTPUT = "analogOutput",
  REGISTER = "register",
  VOLTAGE = "vin",
  CLOCK = "utcTime",
  FREQUENCY_INPUT = "frequencyInput",
  HUMIDITY = "humiditySensor",
  SENSOR_ALARM = "sensorAlarm",
  HIGH_TIME = "hightime",
  EXTERNAL_VARIABLE = "extvar",
  REBOOT_STATE = "rebootstate",
  TOTAL_REBOOTS = "totalreboots",
}

--- @class ControlByWebKindInfo
--- @field variable string The variable name, with %s for the point's number.
--- @field varType VariableType The variable type.
--- @field class string? The connection class, for a point with a connection.
--- @field connection string? The connection name, with %s for the point's number.

--- @type table<ControlByWebPointKind, ControlByWebKindInfo>
local KINDS = {
  [M.Kind.RELAY] = { variable = "Relay %s State", varType = "BOOL", class = "RELAY", connection = "Relay %s" },
  [M.Kind.INPUT] = { variable = "Input %s State", varType = "BOOL", class = "CONTACT_SENSOR", connection = "Input %s" },
  [M.Kind.SENSOR] = {
    variable = "Sensor %s Temp",
    varType = "NUMBER",
    class = "TEMPERATURE_VALUE",
    connection = "Temperature %s",
  },
  [M.Kind.DIGITAL_IO] = {
    variable = "Digital I/O %s State",
    varType = "BOOL",
    class = "RELAY",
    connection = "Digital I/O %s",
  },
  [M.Kind.ON_TIME] = { variable = "On Time %s", varType = "NUMBER" },
  [M.Kind.TOTAL_ON_TIME] = { variable = "Total On Time %s", varType = "NUMBER" },
  [M.Kind.COUNTER] = { variable = "Counter %s", varType = "NUMBER" },
  [M.Kind.FREQUENCY] = { variable = "Frequency %s", varType = "NUMBER" },
  [M.Kind.ANALOG_INPUT] = { variable = "Analog Input %s", varType = "NUMBER" },
  [M.Kind.ANALOG_OUTPUT] = { variable = "Analog Output %s", varType = "NUMBER" },
  [M.Kind.REGISTER] = { variable = "Register %s", varType = "STRING" },
  [M.Kind.VOLTAGE] = { variable = "Voltage Input", varType = "NUMBER" },
  [M.Kind.CLOCK] = { variable = "Onboard Timestamp", varType = "NUMBER" },
  [M.Kind.FREQUENCY_INPUT] = { variable = "Frequency Input", varType = "NUMBER" },
  [M.Kind.HUMIDITY] = {
    variable = "Humidity %s",
    varType = "NUMBER",
    class = "HUMIDITY_VALUE",
    connection = "Humidity %s",
  },
  [M.Kind.SENSOR_ALARM] = { variable = "Sensor %s Alarm", varType = "BOOL" },
  [M.Kind.HIGH_TIME] = { variable = "Input %s High Time", varType = "NUMBER" },
  [M.Kind.EXTERNAL_VARIABLE] = { variable = "External Variable %s", varType = "NUMBER" },
  [M.Kind.REBOOT_STATE] = { variable = "Reboot State", varType = "NUMBER" },
  [M.Kind.TOTAL_REBOOTS] = { variable = "Total Reboots", varType = "NUMBER" },
}

--- Tag names that mean the same point as another kind.
--- @type table<string, ControlByWebPointKind>
local ALIASES = { input = M.Kind.INPUT, time = M.Kind.CLOCK, an = M.Kind.ANALOG_INPUT }

--- The original WebRelay's tags, each its model's only point of that kind.
--- @type table<string, ControlByWebPointKind>
local ORIGINAL_TAGS = { relaystate = M.Kind.RELAY, inputstate = M.Kind.INPUT }

--- Kinds a module reports with no number.
--- @type table<ControlByWebPointKind, boolean>
local SINGLE = {
  [M.Kind.VOLTAGE] = true,
  [M.Kind.CLOCK] = true,
  [M.Kind.FREQUENCY_INPUT] = true,
  [M.Kind.REBOOT_STATE] = true,
  [M.Kind.TOTAL_REBOOTS] = true,
}

--- Variables the driver keeps about the module itself, each mirrored by the property of its name.
--- @type string[]
M.INFO_VARIABLES = { "Last Poll Time", "Serial Number", "Model Number", "Firmware Revision" }

--- The type of a variable the driver names, or nil for a name it does not use.
--- @param name string
--- @return VariableType? varType
function M.variableType(name)
  for _, info in ipairs(M.INFO_VARIABLES) do
    if name == info then
      return "STRING"
    end
  end
  for kind, info in pairs(KINDS) do
    local pattern = "^" .. info.variable:gsub("[%%%-%.%(%)%[%]%*%+%?%^%$/]", "%%%0") .. "$"
    if SINGLE[kind] then
      if name == info.variable then
        return info.varType
      end
    elseif name:match((pattern:gsub("%%%%s", "%%d+"))) then
      return info.varType
    end
  end
  return nil
end

--- @class ControlByWebPoint
--- @field tag string The tag the module reports it under.
--- @field kind ControlByWebPointKind What the point is.
--- @field index string The point's number as text, or "" for a point with no number.
--- @field text string The reading as the module sent it, unit included.
--- @field number number? The reading's number, without its unit.
--- @field unit string? The unit after the number, such as "F" or "V".
--- @field variable string The variable name.
--- @field varType VariableType The variable type.
--- @field key string? The connection key, for a point with a connection.
--- @field class string? The connection class.
--- @field connection string? The connection name.
--- @field humidity number? A sensor's humidity, for a sensor that reads one.
--- @field humidityKey string? The connection key of a sensor's humidity point, for every sensor.

--- @class ControlByWebState
--- @field dialect ControlByWebDialect Which form the module's tags and commands take.
--- @field points ControlByWebPoint[] Every point the driver shows, in tag order.

--- The number at the start of a reading and the unit after it ("71.6 F", "1.9 V", "0").
--- @param text string
--- @return number? number
--- @return string? unit
function M.reading(text)
  local number, unit = tostring(text):match("^%s*([-+]?[%d.]+)%s*(%S*)%s*$")
  return tonumber_expect_period(number), not IsEmpty(unit) and unit or nil
end

--- The name and number a tag reports a point under, in any model's form.
--- @param tag string
--- @return string? name
--- @return string? index
local function nameAndIndex(tag)
  if ORIGINAL_TAGS[tag] ~= nil then
    return ORIGINAL_TAGS[tag], "1"
  end
  local index = tag:match("^sensor(%d+)temp$") or tag:match("^sensor(%d+)$")
  if index ~= nil then
    return M.Kind.SENSOR, index
  end
  index = tag:match("^s(%d+)Alrm$")
  if index ~= nil then
    return M.Kind.SENSOR_ALARM, index
  end
  local name, numbered = tag:match("^(%a+)(%d+)state$")
  if name ~= nil then
    return name, numbered
  end
  return tag:match("^(%a+)(%d*)$")
end

--- The point a tag names, or nil for a tag the driver does not show.
--- @param tag string
--- @param text string
--- @param units string? The unit the page gives its temperatures in, for a reading without one.
--- @return ControlByWebPoint? point
function M.point(tag, text, units)
  local name, index = nameAndIndex(tag)
  if name == nil then
    return nil
  end
  local kind = ALIASES[name] or name
  local info = KINDS[kind]
  if info == nil or (SINGLE[kind] == true) ~= (index == "") then
    return nil
  end
  local number, unit = M.reading(text)
  local humidity
  if kind == M.Kind.SENSOR then
    if unit == "%" then
      humidity = number
    elseif number == nil then
      humidity = tonumber_expect_period(tostring(text):match("^%s*H([-+]?[%d.]+)%s*$"))
    end
    if humidity == nil and number ~= nil and unit == nil and not IsEmpty(units) then
      unit = units
    end
  end
  return {
    tag = tag,
    kind = kind,
    index = index,
    text = text,
    number = number,
    unit = unit,
    variable = info.variable:format(index),
    varType = info.varType,
    key = info.class and (kind .. index) or nil,
    class = info.class,
    connection = info.connection and info.connection:format(index) or nil,
    humidity = humidity,
    humidityKey = kind == M.Kind.SENSOR and (M.Kind.HUMIDITY .. index) or nil,
  }
end

--- A sensor's humidity as a point of its own.
--- @param sensor ControlByWebPoint A sensor point that reads humidity.
--- @return ControlByWebPoint point
local function humidityPoint(sensor)
  local info = KINDS[M.Kind.HUMIDITY]
  return {
    tag = sensor.tag,
    kind = M.Kind.HUMIDITY,
    index = sensor.index,
    text = sensor.text,
    number = sensor.humidity,
    unit = "%",
    variable = info.variable:format(sensor.index),
    varType = info.varType,
    key = sensor.humidityKey,
    class = info.class,
    connection = info.connection:format(sensor.index),
  }
end

--- The name the module's web page shows for a point named on it: waterSensor reads Water Sensor.
--- @param custom string The tag customState gives the point.
--- @return string name
function M.displayName(custom)
  local spaced = custom:gsub("(%l)(%u)", "%1 %2"):gsub("(%a)(%d)", "%1 %2"):gsub("(%d)(%a)", "%1 %2")
  return (spaced:gsub("^%l", string.upper))
end

--- The names set on the module, by state tag, from its state and customState pages: customState
--- lists the same points in the same order, under a point's own name when it has one.
--- @param stateTags string[] The state page's tags in page order.
--- @param customTags string[] The customState page's tags in page order.
--- @return table<string, string> names Empty when a position holds different points.
function M.names(stateTags, customTags)
  local names = {}
  if #stateTags ~= #customTags then
    return names
  end
  local isStateTag = {}
  for _, tag in ipairs(stateTags) do
    isStateTag[tag] = true
  end
  for i, tag in ipairs(stateTags) do
    local custom = customTags[i]
    if custom ~= tag then
      -- A tag the state page has elsewhere means the pages list different points here
      if isStateTag[custom] or not custom:match("^%a[%w]*$") then
        return {}
      end
      names[tag] = M.displayName(custom)
    end
  end
  return names
end

--- Reads a state page's tags into points.
--- @param datavalues table<string, any> The page's tags, as ParseXml gives them under datavalues.
--- @return ControlByWebState state
function M.parse(datavalues)
  local tags = {}
  local dialect = M.Dialect.SERIES_400
  for tag, text in pairs(datavalues or {}) do
    if type(text) == "table" then
      text = "" -- an empty element parses as a table
    end
    table.insert(tags, { tag = tag, text = tostring(text) })
  end
  for _, entry in ipairs(tags) do
    if ORIGINAL_TAGS[entry.tag] ~= nil then
      dialect = M.Dialect.ORIGINAL
      break
    elseif entry.tag:match("%dstate$") then
      dialect = M.Dialect.NUMBERED
    end
  end
  -- Sorted so connections and variables come in the same order on every load
  table.sort(tags, function(a, b)
    return a.tag < b.tag
  end)
  local units = datavalues and type(datavalues.units) == "string" and datavalues.units or nil
  local points = {}
  for _, entry in ipairs(tags) do
    local point = M.point(entry.tag, entry.text, units)
    if point ~= nil then
      table.insert(points, point)
      if point.humidity ~= nil then
        table.insert(points, humidityPoint(point))
      end
    end
  end
  return { dialect = dialect, points = points }
end

return M
