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
local L = require("c4_local")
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
--- @field requests { url: string, scheme: string, path: string, query: table<string, string>, order: string[], headers: table?, options: table? }[]
--- @field password string? When set, the login the module asks for, as "user:password".
--- @field down boolean When true, the module does not answer.
--- @field headerless boolean When true, state.xml answers without HTTP headers, which the controller refuses, and
--- stateFull.xml answers with them.
--- @field garbled boolean When true, state.xml answers with no HTTP headers, on a module without stateFull.xml.
--- @field httpOff boolean When true, the module answers HTTPS only, as one with HTTP turned off does.
--- @field tlsBroken boolean When true, the module's HTTPS handshake fails.
--- @field timeoutError string? When set, the module times out with this as lib.http's error text.
--- @field held table[]? While a list, answers wait in it until `release`.
local Module = {}
Module.__index = Module
M.Module = Module

--- The module that answers now.
--- @type FakeModule?
M.current = nil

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
    headerless = JSON:decode(assert(read(dir .. "/profile.json"))).headerless == true,
    garbled = false,
    down = false,
    httpOff = false,
    tlsBroken = false,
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
--- @param options table? The request's options, as the controller is given them.
--- @return boolean ok
--- @return table response
function Module:answer(url, headers, options)
  local scheme, path, queryText = url:match("^(https?)://[^/]+(/[^?]*)%??(.*)$")
  local query, order = {}, {}
  for key, value in (queryText or ""):gmatch("([^&=]+)=([^&]*)") do
    query[key] = value
    table.insert(order, key)
  end
  table.insert(
    self.requests,
    { url = url, scheme = scheme, path = path, query = query, order = order, headers = headers, options = options }
  )
  if self.timeoutError ~= nil then
    return false, { error = self.timeoutError, code = 0 }
  end
  if self.down or (scheme == "http" and self.httpOff) then
    return false, { error = "HTTP GET request failed; Couldn't connect to server", code = 0 }
  end
  if scheme == "https" then
    local trusting = Select(options, "ssl_verify_peer") == false and Select(options, "ssl_verify_host") == false
    if self.tlsBroken then
      return false, { error = "HTTP GET request failed; SSL connect error", code = 0 }
    elseif not trusting then
      -- Its certificate is its own, which a verifying client refuses
      return false, { error = "HTTP GET request failed; SSL peer certificate or SSH remote key was not OK", code = 0 }
    end
  end
  if self.password ~= nil then
    local expected = "Basic " .. C4:Base64Encode(self.password)
    if Select(headers, "Authorization") ~= expected then
      return false, { error = "HTTP GET request failed with status code 401", code = 401, body = "401 Unauthorized" }
    end
  end
  if path == "/state.xml" then
    self:apply(order, query)
    if self.headerless or self.garbled then
      return false,
        {
          error = "HTTP GET request failed; Error 1: Unsupported protocol: Received HTTP/0.9 when not allowed",
          code = 0,
        }
    end
    return true, { code = 200, headers = {}, body = self:stateXml() }
  end
  if path == "/stateFull.xml" and self.headerless then
    return true, { code = 200, headers = {}, body = self:stateXml() }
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
  get = function(_, url, headers, options)
    local module = assert(M.current, "no fake module")
    local ok, response = module:answer(url, headers, options)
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
M.told = L.told

--- Forgets every message sent so far.
M.clearTold = L.clearTold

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
  for _, key in ipairs({ "Values", "ConnectionBindings", "Pulses" }) do
    C4:PersistDeleteValue(key)
  end
  L.clearTold()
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

return M
