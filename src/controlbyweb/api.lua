-- Talks to one ControlByWeb module over its HTTP or HTTPS interface. Every read and command is a GET of
-- state.xml, which answers with the module's state, so a command's answer is shown as a poll's
-- is. The original WebRelay and the WebRelay-Quad answer state.xml without HTTP headers, which the
-- controller refuses, so their state is read from stateFull.xml. The username and password go in
-- an Authorization header, never in the address.

local JSON = require("JSON")

local dom = require("xml.xmlhandler.dom")
local http = require("lib.http")
local log = require("lib.logging")
local points = require("controlbyweb.points")
local xml2lua = require("xml.xml2lua")

require("drivers-common-public.global.lib")
require("drivers-common-public.global.url")
require("lib.utils")

--- Seconds a request may take. A module on the local network answers in well under one.
local TIMEOUT_S = 5

--- The state page with each reading's unit, as the 400 Series and numbered models both serve it.
local STATE_PATH = "/state.xml?showUnits=1"

--- The state page with HTTP headers, on the models that answer state.xml without them.
local FULL_STATE_PATH = "/stateFull.xml"

--- @class ControlByWebFailure
--- @field error string What went wrong, for the log.
--- @field unauthorized boolean? The module refused the username and password.
--- @field stale boolean? The answer came for the module as it was set before the last configure.
--- @field headerless boolean? The module took the request and answered without HTTP headers.
--- @field secure boolean? The secure connection to the module could not be made.
--- @field empty boolean? The module answered with a state page that has no point the driver shows.

--- @class ControlByWebHandlers
--- @field onState fun(state: ControlByWebState) A state the module answered with.
--- @field onFailure fun(failure: ControlByWebFailure) A state read or command the module did not answer.

--- @class ControlByWebApi
--- @field _host string? The module's address.
--- @field _https boolean Whether requests go over HTTPS.
--- @field _authorization string? The Authorization header, when a username or password is set.
--- @field _handlers ControlByWebHandlers?
--- @field _generation integer Counts configures, so an answer for an earlier one is dropped.
--- @field _polling boolean Whether a poll waits for its answer.
--- @field _sent integer Counts state reads and commands sent.
--- @field _shown integer The count of the latest one whose answer was shown.
--- @field _headerless boolean Whether the module answers state.xml without HTTP headers.
--- @field _dialect ControlByWebDialect? The dialect of the last state shown, which commands are sent in.
local Api = {}
Api.__index = Api

--- Creates an API for a module that is not set yet.
--- @return ControlByWebApi api
function Api:new()
  return setmetatable(
    { _generation = 0, _polling = false, _sent = 0, _shown = 0, _https = false, _headerless = false },
    self
  )
end

--- Sets what receives the states the module answers with and the requests it does not answer.
--- @param handlers ControlByWebHandlers The state and failure handlers.
function Api:setHandlers(handlers)
  self._handlers = handlers
end

--- Sets the module's address, login and scheme, and drops every answer still to come. A blank
--- address leaves the module unset.
--- @param host string? The module's address.
--- @param username string? The module's username.
--- @param password string? The module's password.
--- @param https boolean? Whether to reach the module over HTTPS.
function Api:configure(host, username, password, https)
  host = tostring(host or ""):gsub("^%s+", ""):gsub("%s+$", "")
  self._host = host ~= "" and host or nil
  self._https = https == true
  if IsEmpty(username) and IsEmpty(password) then
    self._authorization = nil
  else
    self._authorization = "Basic " .. C4:Base64Encode((username or "") .. ":" .. (password or ""))
  end
  self._generation = self._generation + 1
  self._polling = false
  self._headerless = false
  self._dialect = nil
end

--- Whether the module's address is set.
--- @return boolean configured True once the module's address is set.
function Api:isConfigured()
  return self._host ~= nil
end

--- GETs a path from the module. An answer for an earlier configure rejects as stale.
--- @param path string The page's path, with its query.
--- @return Deferred<string, ControlByWebFailure> body
function Api:_get(path)
  if not self:isConfigured() then
    return reject({ error = "no IP Address is set" })
  end
  local generation = self._generation
  local headers = self._authorization and { Authorization = self._authorization } or nil
  local options = { timeout = TIMEOUT_S }
  if self._https then
    -- A module serves its own self-signed certificate, which no authority can vouch for
    options.ssl_verify_host = false
    options.ssl_verify_peer = false
  end
  local url = (self._https and "https://" or "http://") .. self._host .. path
  return http:get(url, headers, options):next(function(response)
    if generation ~= self._generation then
      return reject({ error = "the module was set again", stale = true })
    end
    return response.body
  end, function(failure)
    local text = Select(failure, "error") or tostring(failure)
    -- Only the controller's reason, after lib.http's "failed;": the text before it holds the address
    local reason = text:match(" failed[^;]*;(.*)$") or ""
    return reject({
      error = text,
      unauthorized = Select(failure, "code") == 401,
      headerless = reason:find("Unsupported protocol", 1, true) ~= nil or nil,
      secure = self._https and (reason:find("SSL", 1, true) or reason:find("TLS", 1, true)) ~= nil or nil,
      stale = generation ~= self._generation or nil,
    })
  end)
end

--- The datavalues of an XML page, or nil for a page that is not one: a module answers a page it
--- does not have with its web page.
--- @param body string The page as the module served it.
--- @return table<string, any>? datavalues
local function datavalues(body)
  local ok, parsed = pcall(ParseXml, body)
  local values = ok and Select(parsed, "datavalues") or nil
  return type(values) == "table" and values or nil
end

--- GETs the state page, with a command's query when given. A module that answers it without HTTP
--- headers has taken the command, so only its state is read again, never the command sent again.
--- @param query string? A command's query, without the leading &.
--- @return Deferred<string, ControlByWebFailure> body
function Api:_statePage(query)
  local function fullState()
    return self:_get(FULL_STATE_PATH):next(function(body)
      -- Kept only while the page is there: a module without it answers with its web page
      self._headerless = datavalues(body) ~= nil
      return body
    end)
  end
  if self._headerless and query == nil then
    return fullState()
  end
  return self:_get(STATE_PATH .. (query and ("&" .. query) or "")):next(nil, function(failure)
    if failure.stale or not failure.headerless then
      return reject(failure)
    end
    return fullState()
  end)
end

--- Reads the state page, with a command's query when given, and hands what the module answers to
--- the handlers. An answer to a request sent before one already shown is not shown: a poll
--- answered after a command would show the state from before it.
--- @param query string? A command's query, without the leading &.
--- @return Deferred<ControlByWebState, ControlByWebFailure> state
function Api:_state(query)
  self._sent = self._sent + 1
  local sent = self._sent
  return self
    :_statePage(query)
    :next(function(body)
      local values = datavalues(body)
      if values == nil then
        return reject({ error = "the module did not answer with its state" })
      end
      local state = points.parse(values)
      if #state.points == 0 then
        -- Read as a failed poll, never as every point removed
        return reject({ error = "the module reported no points", empty = true })
      end
      if sent > self._shown then
        self._shown = sent
        self._dialect = state.dialect
        if self._handlers ~= nil then
          -- An error in the driver is not the module's failure, so it is not handed to onFailure
          local ok, err = pcall(self._handlers.onState, state)
          if not ok then
            log:error("Showing the module's state failed: %s", err)
          end
        end
      end
      return state
    end)
    :next(nil, function(failure)
      if type(failure) ~= "table" then
        failure = { error = tostring(failure) }
      end
      if not failure.stale and self._handlers ~= nil then
        self._handlers.onFailure(failure)
      end
      return reject(failure)
    end)
end

--- A page's element names in page order, or nil for a page that is not a state page.
--- @param body string The page as the module served it.
--- @return string[]? tags
local function tagOrder(body)
  if IsEmpty(body) then
    return nil
  end
  local handler = dom:new()
  local parser = xml2lua.parser(handler)
  if not pcall(parser.parse, parser, body) then
    return nil
  end
  local root = handler.root
  if Select(root, "_name") ~= "datavalues" then
    return nil
  end
  local tags = {}
  for _, child in ipairs(root._children) do
    if child._type == "ELEMENT" then
      table.insert(tags, child._name)
    end
  end
  return tags
end

--- Reads the names set on the module, by state tag. Resolves an empty table for a module that
--- names nothing or has no customState page.
--- @return Deferred<table<string, string>, ControlByWebFailure> names
function Api:readNames()
  return self:_get("/customState.xml"):next(function(custom)
    local customTags = tagOrder(custom)
    if customTags == nil then
      return {}
    end
    return self:_get("/state.xml"):next(function(state)
      return points.names(tagOrder(state) or {}, customTags)
    end)
  end)
end

--- Reads the module's state, unless a read is still waiting for its answer.
function Api:poll()
  if self._polling or not self:isConfigured() then
    return
  end
  local generation = self._generation
  self._polling = true
  local function done()
    if generation == self._generation then
      self._polling = false
    end
  end
  self:_state():next(done, done)
end

--- Reads how often the module asks to be polled, from state.json on the 400 Series. Resolves nil
--- for a module that does not say.
--- @return Deferred<number?, ControlByWebFailure> seconds
function Api:readRefresh()
  return self:_get("/state.json"):next(function(body)
    local ok, decoded = pcall(JSON.decode, JSON, body)
    local seconds = ok and tonumber_expect_period(Select(decoded, "minRecRefresh")) or nil
    return seconds ~= nil and seconds > 0 and seconds or nil
  end)
end

--- Reads the module's model, serial number and firmware from diagnostics.xml. Resolves an empty
--- table for a module without the page.
--- @return Deferred<table<string, any>, ControlByWebFailure> diagnostics
function Api:readDiagnostics()
  return self:_get("/diagnostics.xml"):next(function(body)
    return datavalues(body) or {}
  end)
end

--- A number as a query value: plain decimal with at most three places, URL-encoded. Nil for one
--- that is not finite.
--- @param value number The number to send.
--- @return string? text
local function queryNumber(value)
  if value ~= value or value == math.huge or value == -math.huge then
    return nil
  end
  local text = string.format("%.3f", value):gsub("0+$", ""):gsub("%.$", "")
  if text == "-0" then
    text = "0"
  end
  return URLEncode(text)
end

--- The query that sets a relay or digital I/O, in the form the module's dialect documents: relayN on
--- the 400 Series, relayNState on the numbered models and before the module first answers, as both
--- take it, and relayState on the original WebRelay. Digital I/O takes digitalION.
--- @param kind ControlByWebPointKind A relay or digital I/O.
--- @param index string The point's number on the module.
--- @param value string The value the module takes: 0, 1, 2 to pulse or 5 to toggle.
--- @param dialect ControlByWebDialect? The dialect of the module's last state.
--- @return string query
local function command(kind, index, value, dialect)
  if kind == points.Kind.DIGITAL_IO then
    return string.format("digitalIO%s=%s", index, value)
  elseif dialect == points.Dialect.SERIES_400 then
    return string.format("relay%s=%s", index, value)
  elseif dialect == points.Dialect.ORIGINAL then
    return string.format("relayState=%s", value)
  end
  return string.format("relay%sState=%s", index, value)
end

--- Turns a relay or digital I/O on or off.
--- @param kind ControlByWebPointKind A relay or digital I/O.
--- @param index string The point's number on the module.
--- @param on boolean Whether to turn it on.
--- @return Deferred<ControlByWebState, ControlByWebFailure> state The module's state after it.
function Api:set(kind, index, on)
  log:debug("Setting %s%s %s", kind, index, on and "on" or "off")
  return self:_state(command(kind, index, on and "1" or "0", self._dialect))
end

--- Toggles a relay. The 400 Series toggles it itself; an older model is sent the opposite of
--- the state last read.
--- @param index string The relay's number on the module.
--- @param on boolean The relay's state last read.
--- @return Deferred<ControlByWebState, ControlByWebFailure> state The module's state after it.
function Api:toggle(index, on)
  log:debug("Toggling relay%s", index)
  local value = self._dialect == points.Dialect.SERIES_400 and "5" or (on and "0" or "1")
  return self:_state(command(points.Kind.RELAY, index, value, self._dialect))
end

--- Pulses a relay: on, then off after `seconds`, or after the module's own pulse time without
--- one. The 400 Series applies a pulse time to the pulse that follows it, so it goes ahead of the
--- command; the older models document it after the command.
--- @param index string The relay's number on the module.
--- @param seconds number? How long the pulse lasts.
--- @return Deferred<ControlByWebState, ControlByWebFailure> state The module's state after it.
function Api:pulse(index, seconds)
  log:debug("Pulsing relay%s for %s", index, seconds or "the module's pulse time")
  local query = command(points.Kind.RELAY, index, "2", self._dialect)
  if seconds ~= nil and seconds > 0 then
    local time = self._dialect == points.Dialect.ORIGINAL and "pulseTime" or ("pulseTime" .. index)
    time = string.format("%s=%s", time, queryNumber(seconds) or "")
    local older = self._dialect == points.Dialect.NUMBERED or self._dialect == points.Dialect.ORIGINAL
    query = older and (query .. "&" .. time) or (time .. "&" .. query)
  end
  return self:_state(query)
end

--- Sets a register, counter or analog output to a number: registerN, countN and analogOutputN,
--- as the 400 Series and the numbered models take them.
--- @param tag string The point's tag, such as register1.
--- @param value number The number to set it to.
--- @return Deferred<ControlByWebState, ControlByWebFailure> state The module's state after it.
function Api:write(tag, value)
  log:debug("Setting %s to %s", tag, value)
  local text = queryNumber(value)
  if text == nil then
    return reject({ error = string.format("%s is not a number the module takes", tostring(value)) })
  end
  return self:_state(string.format("%s=%s", tag, text))
end

return Api
