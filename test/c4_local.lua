--- Environment seams the ControlByWeb suites need beyond the shim.
---
--- Usage:
---   local L = require("c4_local")
---   L.told[bindingId] -- each message sent to that proxy binding, in order

require("c4_shim")

local M = {}

--- Messages sent to each proxy binding, in order, as { command, params }.
--- @type table<integer, table[]>
M.told = {}

local shimSendToProxy = C4.SendToProxy

--- Records each message after the shim's checks, which mirror the controller's.
function C4:SendToProxy(idBinding, strCommand, tParams, ...)
  shimSendToProxy(self, idBinding, strCommand, tParams, ...)
  M.told[idBinding] = M.told[idBinding] or {}
  table.insert(M.told[idBinding], { command = strCommand, params = tParams })
end

-- Director writes a property's new value back; the shim's UpdateProperty does not.
function C4:UpdateProperty(name, value)
  Properties[name] = value
end

--- Forgets every message recorded so far.
function M.clearTold()
  for id in pairs(M.told) do
    M.told[id] = nil
  end
end

return M
