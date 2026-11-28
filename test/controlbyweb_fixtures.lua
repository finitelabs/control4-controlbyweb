--- A fake ControlByWeb module and the driver's load and reload, for the ControlByWeb suites.
---
--- The module answers from test/fixtures/controlbyweb/<profile>/, which
--- test/gen_controlbyweb_fixtures.py writes from the mock (test/mock-controlbyweb), so the
--- module's behavior has one model. It serves HTTP through an object shaped like lib.http, keeps
--- every request it was sent, and takes relay and digital I/O commands as the mock does. A page
--- the profile has no file for answers with the module's web page, as a real module does.
---
--- Usage:
---   local CBW = require("controlbyweb_fixtures")
---   local module = CBW.Module.new("x410-e")
---   CBW.load({ ["IP Address"] = "192.0.2.10" })

require("c4_shim")
require("drivers-common-public.global.handlers")

local F = require("c4_fixtures")
local T = require("testlib")
local deferred = require("deferred")
local JSON = require("JSON")

local M = {}

local HERE = debug.getinfo(1, "S").source:match("^@(.*)/") or "."
M.FIXTURES = HERE .. "/fixtures/controlbyweb"
M.DRIVER = HERE .. "/../drivers/controlbyweb/driver.lua"
M.XML = HERE .. "/../drivers/controlbyweb/driver.xml"

--- @param path string
--- @return string?
local function read(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local text = f:read("*a")
  f:close()
  return text
end

M.WEB_PAGE = "<!DOCTYPE html><html><head><title>ControlByWeb</title></head><body></body></html>"

-- ─── The module ────────────────────────────────────────────────────────────

--- @class FakeModule
--- @field profile string
--- @field tags string[] The state page's tags in page order.
--- @field values table<string, string> Each tag's text.
--- @field pages table<string, string> Pages other than the state page, by path.
--- @field requests { url: string, path: string, query: table<string, string>, order: string[], headers: table? }[]
--- @field password string? When set, the login the module asks for, as "user:password".
--- @field down boolean When true, the module does not answer.
--- @field held table[]? While a list, answers wait in it until `release`.
local Module = {}
Module.__index = Module
M.Module = Module

--- The module that answers now.
--- @type FakeModule?
M.current = nil

--- The kind of each Advanced Network setup field the fake serves: a radio button, a choice, or
--- text by default.
local SETUP_KINDS = {
  gen1_remoteServicesEnabled = "r",
  gen1_rmtSrvVersion = "s",
  gen1_rmtSrvUseClientCert = "s",
  gen1_modbusMode = "s",
}

--- The Advanced Network setup a module comes with: Remote Services off and set for ControlByWeb's
--- cloud, as a new 400 Series module is. Its SNMP password stands for the fields a write resends.
--- @return table<string, string>
function M.setupForm()
  return {
    gen1_remoteServicesEnabled = "0",
    gen1_rmtSrvVersion = "2",
    gen1_rmtSrvUseClientCert = "1",
    gen1_rmtSrvHostName = "devices.controlbyweb.cloud",
    gen1_rmtSrvPort = "8000",
    gen1_rmtSrvInterval = "30",
    gen1_rmtSrvConnString = "",
    gen1_snmpV3AgentAuthPass = "snmp pass&word",
    gen1_mtu = "1500",
    gen1_modbusMode = "0",
  }
end

--- adv-network.json as a module serves it: each field under its page marker.
--- @return table<string, string[]>
function Module:setupValues()
  local values = {}
  for name, value in pairs(self.form) do
    local kind = SETUP_KINDS[name] or "t"
    if kind == "t" then
      values["t " .. name] = { value, "80" }
    else
      local mark = kind == "r" and "checked" or "selected"
      values[kind .. " " .. name .. " " .. value] = { mark }
      local other = value == "1" and "0" or "1"
      values[kind .. " " .. name .. " " .. other] = { "" }
    end
  end
  return values
end

--- Takes a submit of the setup form, as adv-network.srv does: each field sent is set. `refuseSubmit`
--- answers it with an error.
--- @param url string
--- @param body string
--- @param headers table?
--- @return integer code
function Module:submit(url, body, headers)
  local path = url:match("^http://[^/]+(/[^?]*)")
  local fields = {}
  for key, value in tostring(body):gmatch("([^&=]+)=([^&]*)") do
    local function decode(text)
      return (
        text:gsub("%+", " "):gsub("%%(%x%x)", function(hex)
          return string.char(tonumber(hex, 16))
        end)
      )
    end
    fields[decode(key)] = decode(value)
  end
  table.insert(self.submits, { path = path, fields = fields, headers = headers })
  if self.password ~= nil and Select(headers, "Authorization") ~= "Basic " .. C4:Base64Encode(self.password) then
    return 401
  end
  if self.refuseSubmit or path ~= "/adv-network.srv" then
    return 500
  end
  for name, value in pairs(fields) do
    self.form[name] = value
  end
  return 200
end

--- @param profile string
--- @param options { names: boolean? }? With names, the module serves its customState page, so its
--- points carry the names set on it.
--- @return FakeModule
function Module.new(profile, options)
  local dir = M.FIXTURES .. "/" .. profile
  local state = assert(read(dir .. "/state.xml"), "no fixture for " .. profile)
  local self = setmetatable({
    profile = profile,
    tags = {},
    values = {},
    pages = {},
    requests = {},
    down = false,
    form = M.setupForm(),
    submits = {},
  }, Module)
  for tag, text in state:gmatch("<([%w]+)>([^<]*)</%1>") do
    table.insert(self.tags, tag)
    self.values[tag] = text
  end
  for _, page in ipairs({ "state.json", "diagnostics.xml" }) do
    self.pages["/" .. page] = read(dir .. "/" .. page)
  end
  if options and options.names then
    self.pages["/customState.xml"] = read(dir .. "/customState.xml")
  end
  M.current = self
  return self
end

--- The state page as the module serves it.
--- @return string
function Module:stateXml()
  local lines = { '<?xml version="1.0" encoding="utf-8" ?>', "<datavalues>" }
  for _, tag in ipairs(self.tags) do
    table.insert(lines, string.format("<%s>%s</%s>", tag, self.values[tag], tag))
  end
  table.insert(lines, "</datavalues>")
  return table.concat(lines, "\n")
end

--- Removes a tag from the state page, as a module set up without that point.
--- @param tag string
function Module:drop(tag)
  for i, t in ipairs(self.tags) do
    if t == tag then
      table.remove(self.tags, i)
    end
  end
  self.values[tag] = nil
end

--- The requests to a path, in order.
--- @param path string
--- @return table[]
function Module:requestsTo(path)
  local list = {}
  for _, request in ipairs(self.requests) do
    if request.path == path then
      table.insert(list, request)
    end
  end
  return list
end

--- The commands sent, each as its query text, in order.
--- @return string[]
function Module:commands()
  local list = {}
  for _, request in ipairs(self.requests) do
    local query = request.url:match("%?(.*)$")
    if query and query ~= "showUnits=1" then
      table.insert(list, (query:gsub("^showUnits=1&", "")))
    end
  end
  return list
end

--- Runs a command's parameters in order, as the mock does: relayNState, relayN or the original
--- WebRelay's relayState, digitalION, pulseTimeN, and registerN, countN and analogOutputN.
--- @param order string[]
--- @param query table<string, string>
function Module:apply(order, query)
  for _, key in ipairs(order) do
    local raw = query[key]
    local index = key:match("^relay(%d+)State$") or key:match("^relay(%d+)$")
    local tag = index and (self.values["relay" .. index] and "relay" .. index or "relay" .. index .. "state")
    if key == "relayState" then
      tag = "relaystate"
    end
    if tag and self.values[tag] then
      if raw == "0" or raw == "1" then
        self.values[tag] = raw
      elseif raw == "2" then
        self.values[tag] = "1"
      elseif raw == "5" then
        self.values[tag] = self.values[tag] == "1" and "0" or "1"
      end
    elseif key:match("^digitalIO%d+$") and self.values[key] and (raw == "0" or raw == "1") then
      self.values[key] = raw
    elseif
      (key:match("^register%d+$") or key:match("^count%d+$") or key:match("^analogOutput%d+$"))
      and self.values[key]
      and tonumber(raw)
    then
      self.values[key] = raw
    end
  end
end

--- Answers a GET.
--- @param url string
--- @param headers table?
--- @return boolean ok
--- @return table response
function Module:answer(url, headers)
  local path, queryText = url:match("^http://[^/]+(/[^?]*)%??(.*)$")
  local query, order = {}, {}
  for key, value in (queryText or ""):gmatch("([^&=]+)=([^&]*)") do
    query[key] = value
    table.insert(order, key)
  end
  table.insert(self.requests, { url = url, path = path, query = query, order = order, headers = headers })
  if self.down then
    return false, { error = "HTTP GET request failed; Couldn't connect to server", code = 0 }
  end
  if self.password ~= nil then
    local expected = "Basic " .. C4:Base64Encode(self.password)
    if Select(headers, "Authorization") ~= expected then
      return false, { error = "HTTP GET request failed with status code 401", code = 401, body = "401 Unauthorized" }
    end
  end
  if path == "/state.xml" then
    self:apply(order, query)
    return true, { code = 200, headers = {}, body = self:stateXml() }
  end
  if path == "/adv-network.json" and not self.noSetup then
    local values = self:setupValues()
    return true, { code = 200, headers = {}, body = self.setupAsText and JSON:encode(values) or values }
  end
  return true, { code = 200, headers = {}, body = self.pages[path] or M.WEB_PAGE }
end

--- Holds every answer from now until `release`, as a slow module or network does.
function Module:hold()
  self.held = {}
end

--- Sends the held answers, in the order given by `order` (indexes into the held list), or as held.
--- @param order integer[]?
function Module:release(order)
  local held = self.held or {}
  self.held = nil
  if order == nil then
    order = {}
    for i = 1, #held do
      order[i] = i
    end
  end
  for _, i in ipairs(order) do
    local answer = held[i]
    if answer.ok then
      answer.d:resolve(answer.response)
    else
      answer.d:reject(answer.response)
    end
  end
end

--- Stands in for lib.http: GETs go to the module that answers now.
M.http = {
  get = function(_, url, headers)
    local module = assert(M.current, "no fake module")
    local ok, response = module:answer(url, headers)
    local d = deferred.new()
    if module.held ~= nil then
      table.insert(module.held, { ok = ok, response = response, d = d })
    elseif ok then
      d:resolve(response)
    else
      d:reject(response)
    end
    return d
  end,
}

-- ─── Director ──────────────────────────────────────────────────────────────

--- Messages sent to each proxy binding, in order, as { command, params }.
--- @type table<integer, table[]>
M.told = {}

function C4:SendToProxy(idBinding, strCommand, tParams)
  M.told[idBinding] = M.told[idBinding] or {}
  table.insert(M.told[idBinding], { command = strCommand, params = tParams })
end

-- Director writes a property's new value back; the shim's UpdateProperty does not.
function C4:UpdateProperty(name, value)
  Properties[name] = value
end

function C4:GetDevicesByC4iName()
  return {}
end

--- The controller's TCP server, as the driver uses it for Remote Services: the ports it listens
--- on, what it sent to each client handle, and the handles it closed. `onCreate`, when set, runs
--- as a server is created, as a client that links at once would.
M.server = { ports = {}, sent = {}, closed = {}, onCreate = nil }

--- Forgets what the server did.
function M.server.reset()
  M.server.ports, M.server.sent, M.server.closed, M.server.onCreate = {}, {}, {}, nil
end

--- What the server sent a handle, joined.
--- @param handle integer
--- @return string
function M.server.sentTo(handle)
  return table.concat(M.server.sent[handle] or {})
end

function C4:CreateServer(port)
  table.insert(M.server.ports, port)
  if M.server.onCreate ~= nil then
    M.server.onCreate(port)
  end
end

function C4:DestroyServer(port)
  table.insert(M.server.ports, "destroyed " .. tostring(port))
end

function C4:ServerSend(handle, data)
  M.server.sent[handle] = M.server.sent[handle] or {}
  table.insert(M.server.sent[handle], data)
end

function C4:ServerCloseClient(handle)
  M.server.closed[handle] = true
end

--- The controller's own address.
M.CONTROLLER_ADDRESS = "192.0.2.1"

function C4:GetControllerNetworkAddress()
  return M.CONTROLLER_ADDRESS
end

--- Whether each property was last shown (true) or hidden (false) in Composer.
--- @type table<string, boolean>
M.shown = {}

function C4:SetPropertyAttribs(name, attribs)
  M.shown[name] = attribs == 0
end

local xml = assert(read(M.XML))
F.answerConfig(xml)

package.preload["cloud-client-byte"] = function()
  return {}
end

--- The dispatch tables drivers-common-public's handlers create, plus GCPL from lib.utils.
local DISPATCH = { "EC", "GCPL", "OBC", "OCS", "ODE", "OPC", "OSE", "OVC", "OWVC", "RFN", "RFP", "TC", "UIR" }

--- The commands last told to each binding, by command name, newest last.
--- @param bindingId integer
--- @return string[]
function M.commandsTold(bindingId)
  local list = {}
  for _, message in ipairs(M.told[bindingId] or {}) do
    table.insert(list, message.command)
  end
  return list
end

--- The virtual clock the driver's timers run on.
M.clock = F.virtualClock()

--- Loads the driver's OSS build in a fresh Lua state and runs its init, with every property at
--- its driver.xml default, then `props`, as Composer gives them.
--- @param props table<string, string>?
function M.load(props)
  T.unload("^lib%.", "^controlbyweb%.")
  package.loaded["lib.http"] = M.http
  for _, name in ipairs(DISPATCH) do
    local handlers = _G[name]
    if type(handlers) == "table" then
      for key in pairs(handlers) do
        handlers[key] = nil
      end
      if name ~= "GCPL" then
        handlers.suppressDebug = {}
      end
    end
  end
  PropertyConfig, PropertyLists = nil, nil
  for name in pairs(Properties) do
    Properties[name] = nil
  end
  F.seedProperties(xml)
  for name, value in pairs(props or {}) do
    Properties[name] = value
  end
  F.dofileBuild(M.DRIVER, "oss")
  -- The setup form's submit, which the driver sends through urlDo
  function urlDo(method, url, data, headers, callback)
    local module = assert(M.current, "no fake module")
    assert(method == "POST", "urlDo is for the setup form's submit")
    callback(nil, module:submit(url, data, headers), {}, "")
  end
  OnDriverInit()
  ShimLateInit()
end

--- Director between two loads: an update keeps the variables, a restart drops them. The dynamic
--- bindings are gone until the next load adds them again.
--- @param how "update"|"restart"
function M.reload(how)
  if type(OnDriverDestroyed) == "function" then
    OnDriverDestroyed()
  end
  local dynamic = ShimDynamicBindings()
  for id in pairs(dynamic) do
    dynamic[id] = nil
  end
  if how == "update" then
    ShimUpdateDriver()
  else
    ShimRestartDirector()
  end
end

--- A new item: no saved data, variables, connections or timers from an earlier test.
function M.fresh()
  M.reload("restart")
  for _, key in ipairs({ "Values", "ConnectionBindings", "RemoteServicesTurnedOn" }) do
    C4:PersistDeleteValue(key)
  end
  M.told = {}
end

--- The id of the connection Director shows under `name`, or nil.
--- @param name string
--- @return integer?
function M.bindingId(name)
  for id, binding in pairs(ShimDynamicBindings()) do
    if binding.name == name then
      return id
    end
  end
  return nil
end

--- Saves a value as the earlier driver's persist did: JSON, base64.
--- @param key string
--- @param value table
function M.saveAsEarlierDriver(key, value)
  C4:PersistSetValue(key, C4:Base64Encode(JSON:encode(value)))
end

return M
