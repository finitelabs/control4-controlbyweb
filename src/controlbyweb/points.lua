-- Reads a ControlByWeb state page into the points the driver shows. A module reports each input
-- and output as one tag: relay1, digitalInput2 and oneWireSensor1 on the 400 Series, relay1state
-- and input1state on the older numbered models. Every point keeps the connection key, variable
-- name and type the earlier ControlByWeb driver gave it, since projects refer to them.

require("drivers-common-public.global.lib")
require("lib.utils")

local M = {}

--- @enum ControlByWebDialect
M.Dialect = {
  --- 400 Series and the current WebRelays: relay1, digitalInput1, relay1=1.
  SERIES_400 = "400",
  --- Older numbered models such as the XW-210-I: relay1state, input1state, relay1State=1.
  NUMBERED = "numbered",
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
  REGISTER = "register",
  VOLTAGE = "vin",
  CLOCK = "utcTime",
  FREQUENCY_INPUT = "frequencyInput",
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
  [M.Kind.REGISTER] = { variable = "Register %s", varType = "STRING" },
  [M.Kind.VOLTAGE] = { variable = "Voltage Input", varType = "NUMBER" },
  [M.Kind.CLOCK] = { variable = "Onboard Timestamp", varType = "NUMBER" },
  [M.Kind.FREQUENCY_INPUT] = { variable = "Frequency Input", varType = "NUMBER" },
}

--- Tag names that mean the same point as another kind.
--- @type table<string, ControlByWebPointKind>
local ALIASES = { input = M.Kind.INPUT, time = M.Kind.CLOCK }

--- Kinds a module reports with no number.
--- @type table<ControlByWebPointKind, boolean>
local SINGLE = { [M.Kind.VOLTAGE] = true, [M.Kind.CLOCK] = true, [M.Kind.FREQUENCY_INPUT] = true }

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

--- The point a tag names, or nil for a tag the driver does not show.
--- @param tag string
--- @param text string
--- @return ControlByWebPoint? point
function M.point(tag, text)
  local name, index = tag:gsub("(.+%d+)state$", "%1"):match("^([a-zA-Z]+)(%d*)$")
  if name == nil then
    return nil
  end
  local kind = ALIASES[name] or name
  local info = KINDS[kind]
  if info == nil or (SINGLE[kind] == true) ~= (index == "") then
    return nil
  end
  local number, unit = M.reading(text)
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
  }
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
    if tag:match("%dstate$") then
      dialect = M.Dialect.NUMBERED
    end
  end
  -- Sorted so connections and variables come in the same order on every load
  table.sort(tags, function(a, b)
    return a.tag < b.tag
  end)
  local points = {}
  for _, entry in ipairs(tags) do
    local point = M.point(entry.tag, entry.text)
    if point ~= nil then
      table.insert(points, point)
    end
  end
  return { dialect = dialect, points = points }
end

return M
