--- What the earlier ControlByWeb driver saved, in the form this driver keeps. The driver converts
--- it at its first load over that driver, before lib.values restores its variables.

local points = require("controlbyweb.points")

require("drivers-common-public.global.lib")
require("lib.utils")

--- A variable's value as the earlier driver saved it, as text and with a reading's unit, in the
--- type lib.values keeps.
--- @param text any
--- @param varType VariableType
--- @return string|number|boolean|nil value
local function typed(text, varType)
  if varType == "BOOL" then
    return toboolean(text)
  elseif varType == "NUMBER" then
    return (points.reading(tostring(text)))
  end
  return tostring(text)
end

local M = {}

--- The earlier driver kept each variable's last value as text by name; lib.values keeps a record
--- per name with the variable's type. Each such value becomes a record, in the order of the ids
--- its variable has now, as a restart on an OS without variable renames adds them in that order
--- and so gives each its id again. A value with no variable follows: the module's own variables
--- first, then the rest by name. Only a table with an index is a record already. A name this
--- driver does not use is dropped.
--- @param saved any What lib.values' key holds.
--- @param ids table<string, integer>? Each variable's id on the controller now, by name.
--- @return table<string, Value>? values The records, or nil when there is nothing to convert.
function M.values(saved, ids)
  if type(saved) ~= "table" then
    return nil
  end
  local legacy, index = {}, 0
  for name, entry in pairs(saved) do
    if type(entry) == "table" and type(entry.index) == "number" then
      index = math.max(index, entry.index)
    else
      table.insert(legacy, name)
    end
  end
  if #legacy == 0 then
    return nil
  end
  local rank = {}
  for i, name in ipairs(points.INFO_VARIABLES) do
    rank[name] = i
  end
  ids = ids or {}
  table.sort(legacy, function(a, b)
    local ia, ib = ids[a] or math.huge, ids[b] or math.huge
    if ia ~= ib then
      return ia < ib
    end
    local ra, rb = rank[a] or math.huge, rank[b] or math.huge
    if ra ~= rb then
      return ra < rb
    end
    return a < b
  end)
  for _, name in ipairs(legacy) do
    local varType = points.variableType(name)
    if varType == nil then
      saved[name] = nil
    else
      index = index + 1
      -- The earlier driver saved an empty element as the table it parses to
      local text = type(saved[name]) == "table" and "" or saved[name]
      saved[name] = { index = index, varType = varType, value = typed(text, varType) }
    end
  end
  return saved
end

return M
