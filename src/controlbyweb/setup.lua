-- Turns a 400 Series module's Remote Services on or off through its Advanced Network setup page.
-- ControlByWeb does not publish this page as an API: it is the form the module's own setup pages
-- submit, so the driver tries it once and otherwise asks the integrator to set it on the module.
-- The page's values come from adv-network.json, and a submit to adv-network.srv sets every field
-- on it, so a write resends each field as served and changes only the Remote Services ones.

local JSON = require("JSON")

local http = require("lib.http")
local deferred = require("deferred")

require("drivers-common-public.global.lib")
require("drivers-common-public.global.url")
require("lib.utils")

local M = {}

--- Seconds a setup request may take.
local TIMEOUT = 10

local VALUES_PATH = "/adv-network.json"
local SUBMIT_PATH = "/adv-network.srv"

local ENABLED = "gen1_remoteServicesEnabled"
local VERSION = "gen1_rmtSrvVersion"
local CLIENT_CERT = "gen1_rmtSrvUseClientCert"
local HOST = "gen1_rmtSrvHostName"
local PORT = "gen1_rmtSrvPort"
local INTERVAL = "gen1_rmtSrvInterval"

--- The form's inputs the page disables, which a submit leaves out.
local DISABLED = { gen1_modbusMode = true }

--- The Remote Services settings on a module.
--- @class RemoteServicesSettings
--- @field enabled boolean
--- @field host string The Server Name/IP Address.
--- @field port integer? The Server Port.

--- The setup form's fields, by name, as the page fills them.
--- @alias SetupForm table<string, string>

--- The form's fields from adv-network.json. Its keys are the page's markers: "t <name>" holds a
--- text field's value first, "r <name> <value>" a radio button and "s <name> <value>" a choice,
--- either "checked" or "selected" when it is the one set.
--- @param values table<string, any>
--- @return SetupForm? form Nil for a page that is not the form.
function M.form(values)
  if type(values) ~= "table" then
    return nil
  end
  local form = {}
  for marker, entry in pairs(values) do
    local kind, name, value = tostring(marker):match("^(%a) (%S+) ?(.*)$")
    local first = type(entry) == "table" and entry[1] or nil
    if kind == "t" and value == "" and first ~= nil then
      form[name] = tostring(first)
    elseif (kind == "r" and first == "checked") or (kind == "s" and first == "selected") then
      form[name] = value
    end
  end
  if form[ENABLED] == nil or form[HOST] == nil or form[PORT] == nil then
    return nil
  end
  return form
end

--- @param form SetupForm
--- @return RemoteServicesSettings
function M.settings(form)
  return { enabled = form[ENABLED] == "1", host = form[HOST], port = tointeger(form[PORT]) }
end

--- A form-encoded value, as a browser submits it.
--- @param text string
--- @return string
local function encode(text)
  return (
    tostring(text)
      :gsub("[^%w%-%._~ ]", function(c)
        return string.format("%%%02X", string.byte(c))
      end)
      :gsub(" ", "+")
  )
end

--- The form as a submit sends it, in name order.
--- @param form SetupForm
--- @return string body
function M.body(form)
  local names = {}
  for name in pairs(form) do
    if not DISABLED[name] then
      table.insert(names, name)
    end
  end
  table.sort(names)
  local pairsText = {}
  for _, name in ipairs(names) do
    table.insert(pairsText, encode(name) .. "=" .. encode(form[name]))
  end
  return table.concat(pairsText, "&")
end

--- The form with Remote Services on and linking to `server` and `port` every minute. A plain link
--- needs version 1 without a client certificate: version 2 is ControlByWeb's encrypted cloud link.
--- @param form SetupForm
--- @param server string
--- @param port integer
--- @return SetupForm
function M.turnedOn(form, server, port)
  local changed = CopyTable(form)
  changed[ENABLED] = "1"
  changed[VERSION] = "1"
  changed[CLIENT_CERT] = "0"
  changed[HOST] = server
  changed[PORT] = tostring(port)
  changed[INTERVAL] = "1"
  return changed
end

--- The fields a turn on changes, which a restore sets back.
local CHANGED = { ENABLED, VERSION, CLIENT_CERT, HOST, PORT, INTERVAL }

--- The Remote Services fields a turn on changes, as the module serves them now.
--- @param form SetupForm
--- @return table<string, string> saved
function M.saved(form)
  local saved = {}
  for _, name in ipairs(CHANGED) do
    saved[name] = form[name]
  end
  return saved
end

--- The form with the Remote Services fields set back to `saved`.
--- @param form SetupForm
--- @param saved table<string, string>
--- @return SetupForm
function M.restored(form, saved)
  local changed = CopyTable(form)
  for _, name in ipairs(CHANGED) do
    if saved[name] ~= nil then
      changed[name] = saved[name]
    end
  end
  return changed
end

--- A module's setup pages, at its address with its login.
--- @class ModuleSetup
--- @field _host string
--- @field _authorization string?
local Setup = {}
Setup.__index = Setup

--- @param host string
--- @param username string?
--- @param password string?
--- @return ModuleSetup
function M.new(host, username, password)
  local authorization = nil
  if not IsEmpty(username) or not IsEmpty(password) then
    authorization = "Basic " .. C4:Base64Encode((username or "") .. ":" .. (password or ""))
  end
  return setmetatable({ _host = host, _authorization = authorization }, Setup)
end

--- @return table<string, string>
function Setup:_headers()
  return self._authorization and { Authorization = self._authorization } or {}
end

--- Reads the form as the module fills it.
--- @return Deferred<SetupForm, string> form
function Setup:read()
  return http
    :get("http://" .. self._host .. VALUES_PATH, self:_headers(), { timeout = TIMEOUT })
    :next(function(response)
      local body = response.body
      if type(body) == "string" then
        local ok, decoded = pcall(JSON.decode, JSON, body)
        body = ok and decoded or nil
      end
      local form = M.form(body)
      if form == nil then
        return reject("the module has no Advanced Network setup page")
      end
      return form
    end, function(failure)
      return reject(Select(failure, "error") or tostring(failure))
    end)
end

--- Submits the form.
--- @param form SetupForm
--- @return Deferred<nil, string> done
function Setup:write(form)
  local d = deferred.new()
  local headers = self:_headers()
  headers["Content-Type"] = "application/x-www-form-urlencoded"
  -- Not lib.http: its trace line prints the body, which holds the module's SNMP passwords and
  -- communities under names its redaction does not know.
  urlDo("POST", "http://" .. self._host .. SUBMIT_PATH, M.body(form), headers, function(strError, code)
    if strError == nil and tointeger(code) ~= nil and code >= 200 and code < 300 then
      d:resolve(nil)
    else
      d:reject(strError or string.format("the module answered %s", tostring(code)))
    end
  end, nil, { timeout = TIMEOUT })
  return d
end

return M
