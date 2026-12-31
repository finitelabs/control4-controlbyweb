--- The ControlByWeb driver against a fake module: the connections, variables and what each bound
--- device is told on a first load, the poll rate, the login header, relay and digital I/O
--- commands with their pulse timing, a refused login, a module that stops answering, and a point
--- the module stops reporting.
---
--- Run from the driver root:
---   make test
--- or:
---   ./test/run_test.sh test_controlbyweb_driver.lua

local T = require("testlib")
local CBW = require("controlbyweb_fixtures")

local IP = { ["IP Address"] = "192.0.2.10" }

--- How many lines in `output` hold `text`.
--- @param output string
--- @param text string
--- @return integer
local function linesWith(output, text)
  local _, count = output:gsub(text:gsub("%p", "%%%0"), "")
  return count
end

local PRINT = { ["IP Address"] = "192.0.2.10", ["Log Level"] = "4 - Debug", ["Log Mode"] = "Print" }

--- The last message told to a connection.
--- @param name string
--- @return table?
local function lastTold(name)
  local list = CBW.told[CBW.bindingId(name)] or {}
  return list[#list]
end

--- Sends a relay command to a connection, as a bound driver does.
--- @param name string
--- @param command string
--- @param params table?
local function send(name, command, params)
  ReceivedFromProxy(CBW.bindingId(name), command, params or {})
end

T.section("A first load on a 400 Series module")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  CBW.load(IP)
  T.eq("it connects", Properties["Driver Status"], "Connected")
  local names = {}
  for _, binding in pairs(ShimDynamicBindings()) do
    names[binding.name] = binding.class
  end
  T.eq("a connection for each relay, input and sensor", names, {
    ["Relay 1"] = "RELAY",
    ["Relay 2"] = "RELAY",
    ["Relay 3"] = "RELAY",
    ["Relay 4"] = "RELAY",
    ["Input 1"] = "CONTACT_SENSOR",
    ["Input 2"] = "CONTACT_SENSOR",
    ["Input 3"] = "CONTACT_SENSOR",
    ["Input 4"] = "CONTACT_SENSOR",
    ["Temperature 1"] = "TEMPERATURE_VALUE",
  })
  T.eq("a relay that is off is told so", CBW.commandsTold(CBW.bindingId("Relay 1")), { "OPENED" })
  T.eq("an input that is on is told so", CBW.commandsTold(CBW.bindingId("Input 4")), { "CLOSED" })
  T.eq(
    "the sensor is told it is active, then its temperature",
    CBW.commandsTold(CBW.bindingId("Temperature 1")),
    { "VALUE_INITIALIZE", "VALUE_CHANGED" }
  )
  local first = CBW.told[CBW.bindingId("Temperature 1")][1].params
  T.eq("its first message", { first.STATUS, first.FAHRENHEIT, first.CELSIUS }, { "active", 71.6, 22 })
  T.eq("the variables", {
    Variables["Relay 1 State"],
    Variables["Input 4 State"],
    Variables["Sensor 1 Temp"],
    Variables["Voltage Input"],
    Variables["Register 1"],
    Variables["Onboard Timestamp"],
  }, { "0", "1", "71.6", "1.9", "0", "1795800000" })
  T.eq(
    "the module's own properties",
    { Properties["Model Number"], Properties["Serial Number"], Properties["Firmware Revision"] },
    { "X-410-E", "00:0C:C8:A1:00:01", "3.06" }
  )
  T.eq("the onboard timestamp property", Properties["Onboard Timestamp"], "1795800000")
  T.neq("the last poll time", Properties["Last Poll Time"], "n/a")

  local request = module:requestsTo("/state.xml")[1]
  T.eq("the names set on the module are read first", module.requests[1].path, "/customState.xml")
  T.eq(
    "the login goes in a header",
    Select(request, "headers", "Authorization"),
    "Basic " .. C4:Base64Encode("admin:webrelay")
  )
  T.excludes("and never in the address", request.url, "@")
  T.eq("the state is read with units", request.url, "http://192.0.2.10/state.xml?showUnits=1")

  local before = #module:requestsTo("/state.xml")
  CBW.clock.run(9000)
  T.eq("it polls every 3 s, as the module asks", #module:requestsTo("/state.xml") - before, 3)
  T.eq("an unchanged state tells nothing again", CBW.commandsTold(CBW.bindingId("Relay 1")), { "OPENED" })
  T.eq("the diagnostics are read once a minute", #module:requestsTo("/diagnostics.xml"), 1)

  module.values.digitalInput1 = "1"
  CBW.clock.run(3000)
  T.eq("an input that closes is told", lastTold("Input 1").command, "CLOSED")
  T.eq("and its variable follows", Variables["Input 1 State"], "1")
  CBW.clock.run(60000)
  T.eq("the diagnostics are read again after a minute", #module:requestsTo("/diagnostics.xml"), 2)
end

T.section("A numbered module")
do
  CBW.fresh()
  local module = CBW.Module.new("xw-210-i")
  CBW.load(IP)
  T.eq("it connects", Properties["Driver Status"], "Connected")
  T.truthy("relay 1 has a connection", CBW.bindingId("Relay 1"))
  T.truthy("input 1 has a connection", CBW.bindingId("Input 1"))
  T.eq("its counter is a variable", Variables["Counter 1"], "23")
  T.eq("a model without a diagnostics page", Properties["Model Number"], "N/A")
  local before = #module:requestsTo("/state.xml")
  CBW.clock.run(10000)
  T.eq("it polls every 5 s, as the module does not say", #module:requestsTo("/state.xml") - before, 2)
end

T.section("Relay commands on a 400 Series module")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  CBW.load(IP)
  module.requests = {}

  send("Relay 1", "ON")
  T.eq("On", module:commands(), { "relay1=1" })
  T.eq("the relay's state is told from the module's answer", lastTold("Relay 1").command, "CLOSED")
  T.eq("and its variable", Variables["Relay 1 State"], "1")

  module.requests = {}
  send("Relay 1", "OFF")
  send("Relay 1", "CLOSE")
  send("Relay 1", "OPEN")
  T.eq("Off, Close and Open", module:commands(), { "relay1=0", "relay1=1", "relay1=0" })

  module.requests = {}
  send("Relay 2", "TOGGLE")
  T.eq("Toggle is the module's own", module:commands(), { "relay2=5" })
  T.eq("and turns it on", Variables["Relay 2 State"], "1")

  module.requests = {}
  send("Relay 3", "TRIGGER", { TIME = "1500" })
  T.eq("Trigger sends its time ahead of the pulse", module:commands(), { "pulseTime3=1.5&relay3=2" })
  T.eq("the request carries the two in that order", module.requests[1].order, { "showUnits", "pulseTime3", "relay3" })
  module.values.relay3 = "0"
  local reads = #module:requestsTo("/state.xml")
  CBW.clock.run(1800)
  T.truthy("the state is read again once the pulse ends", #module:requestsTo("/state.xml") > reads)
  T.eq("and shows it off", lastTold("Relay 3").command, "OPENED")

  module.requests = {}
  send("Relay 4", "TRIGGER", {})
  T.eq("Trigger without a time uses the module's own", module:commands(), { "relay4=2" })

  module.requests = {}
  send("Relay 4", "SET_LEVEL", { LEVEL = "50" })
  T.eq("a command a relay does not take sends nothing", module:commands(), {})
end

T.section("A poll answered after a command")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  CBW.load(IP)
  module:hold()
  CBW.clock.run(3000)
  send("Relay 1", "ON")
  T.eq("the poll and the command both wait", #module.held, 2)
  module:release({ 2, 1 })
  T.eq("the command's answer is shown", lastTold("Relay 1").command, "CLOSED")
  T.eq("and the poll's older answer is not", Variables["Relay 1 State"], "1")
end

T.section("Relay commands on a numbered module")
do
  CBW.fresh()
  local module = CBW.Module.new("xw-210-i")
  CBW.load(IP)
  module.requests = {}
  send("Relay 1", "TOGGLE")
  T.eq("an off relay is turned on", module:commands(), { "relay1State=1" })
  module.requests = {}
  send("Relay 1", "TOGGLE")
  T.eq("an on relay is turned off", module:commands(), { "relay1State=0" })
  module.requests = {}
  send("Relay 1", "ON")
  T.eq("On", module:commands(), { "relay1State=1" })
  module.requests = {}
  send("Relay 1", "TRIGGER", { TIME = "500" })
  T.eq("Trigger sends its time after the pulse", module:commands(), { "relay1State=2&pulseTime1=0.5" })
end

T.section("Two toggles before the module answers")
do
  CBW.fresh()
  local module = CBW.Module.new("xw-210-i")
  CBW.load(IP)
  module.requests = {}
  module:hold()
  send("Relay 1", "TOGGLE")
  send("Relay 1", "TOGGLE")
  T.eq("the second toggles what the first sent", module:commands(), { "relay1State=1", "relay1State=0" })
  module:release()
  T.eq("and the relay ends as it started", Variables["Relay 1 State"], "0")
  module.requests = {}
  send("Relay 1", "TOGGLE")
  T.eq("a toggle after the answers goes by the module's state", module:commands(), { "relay1State=1" })
end

T.section("A WebRelay-10 temperature sensor")
do
  CBW.fresh()
  CBW.Module.new("webrelay-10")
  CBW.load(IP)
  T.truthy("sensor 1 has a connection", CBW.bindingId("Temperature 1"))
  T.eq("its variable", Variables["Sensor 1 Temp"], "69.8")
  local told = lastTold("Temperature 1")
  T.eq(
    "it is told its temperature in the page's unit",
    { told.command, told.params.VALUE, told.params.SCALE },
    { "VALUE_CHANGED", 69.8, "FAHRENHEIT" }
  )
end

T.section("An XW-210-I temperature sensor")
do
  CBW.fresh()
  CBW.Module.new("xw-210-i")
  CBW.load(IP)
  T.eq("its variable", Variables["Sensor 1 Temp"], "70.1")
  local told = lastTold("Temperature 1")
  T.eq(
    "it is told its temperature in the page's unit",
    { told.command, told.params.VALUE, told.params.SCALE },
    { "VALUE_CHANGED", 70.1, "FAHRENHEIT" }
  )
end

T.section("Relay commands on the original WebRelay")
do
  CBW.fresh()
  local module = CBW.Module.new("webrelay-original")
  CBW.load(IP)
  T.eq("it connects", Properties["Driver Status"], "Connected")
  T.truthy("input 1 has a connection", CBW.bindingId("Input 1"))
  module.requests = {}
  send("Relay 1", "ON")
  T.eq("On", module:commands(), { "relayState=1" })
  T.eq("and its variable follows", Variables["Relay 1 State"], "1")
  module.requests = {}
  send("Relay 1", "TOGGLE")
  T.eq("an on relay is turned off", module:commands(), { "relayState=0" })
  module.requests = {}
  send("Relay 1", "TRIGGER", { TIME = "500" })
  T.eq("Trigger sends its time after the pulse", module:commands(), { "relayState=2&pulseTime=0.5" })
end

T.section("A WebRelay-Quad, which answers state.xml without HTTP headers")
do
  CBW.fresh()
  local module = CBW.Module.new("webrelay-quad")
  CBW.load(IP)
  T.eq("it connects", Properties["Driver Status"], "Connected")
  T.truthy("each relay has a connection", CBW.bindingId("Relay 1") and CBW.bindingId("Relay 4"))
  module.requests = {}
  module.values.relay2state = "1"
  CBW.clock.run(5000)
  T.eq("a poll shows a change", Variables["Relay 2 State"], "1")
  T.eq("read from the page with headers", { #module:requestsTo("/stateFull.xml"), #module:requestsTo("/state.xml") }, {
    1,
    0,
  })
  for _, case in ipairs({
    { "ON", nil, "relay3State=1", "1" },
    { "TOGGLE", nil, "relay3State=0", "0" },
    { "TRIGGER", { TIME = "500" }, "relay3State=2&pulseTime3=0.5", "1" },
    { "OFF", nil, "relay3State=0", "0" },
  }) do
    module.requests = {}
    send("Relay 3", case[1], case[2])
    T.eq(case[1] .. " is sent once", module:commands(), { case[3] })
    T.eq("and its variable follows", Variables["Relay 3 State"], case[4])
  end
end

T.section("A WebRelay-Quad swapped for another model at the same address")
for _, profile in ipairs({ "x410-e", "xw-210-i" }) do
  CBW.fresh()
  CBW.Module.new("webrelay-quad")
  CBW.load(IP)
  local module = CBW.Module.new(profile)
  CBW.clock.run(10000)
  T.eq(profile .. " connects by the second poll", Properties["Driver Status"], "Connected")
  T.eq("and is read from state.xml", #module:requestsTo("/stateFull.xml"), 1)
end

T.section("A module that garbles one answer")
do
  CBW.fresh()
  local module = CBW.Module.new("xw-210-i")
  CBW.load(IP)
  module.garbled = true
  CBW.clock.run(5000)
  T.eq("is a module not responding", Properties["Driver Status"], "Module not responding")
  module.garbled = false
  CBW.clock.run(5000)
  T.eq("until its next answer", Properties["Driver Status"], "Connected")
end

T.section("Digital I/O commands")
do
  CBW.fresh()
  local module = CBW.Module.new("x420")
  CBW.load(IP)
  module.requests = {}
  send("Digital I/O 1", "ON")
  T.eq("On", module:commands(), { "digitalIO1=1" })
  module.requests = {}
  send("Digital I/O 1", "TRIGGER", { TIME = "500" })
  T.eq("Trigger turns it on", module:commands(), { "digitalIO1=1" })
  CBW.clock.run(499)
  T.eq("and keeps it on for its time", module:commands(), { "digitalIO1=1" })
  CBW.clock.run(1)
  T.eq("then turns it off", module:commands(), { "digitalIO1=1", "digitalIO1=0" })
  T.eq("which its connection is told", lastTold("Digital I/O 1").command, "OPENED")

  module.requests = {}
  send("Digital I/O 1", "TRIGGER", { TIME = "500" })
  send("Digital I/O 1", "ON")
  CBW.clock.run(1000)
  T.eq("an On during a Trigger keeps it on", module:commands(), { "digitalIO1=1", "digitalIO1=1" })
end

T.section("A digital I/O Trigger across a Director restart")
do
  CBW.fresh()
  local module = CBW.Module.new("x420")
  CBW.load(IP)
  send("Digital I/O 1", "TRIGGER", { TIME = "5000" })
  CBW.clock.run(1000)
  CBW.reload("restart")
  CBW.load(IP)
  module.requests = {}
  CBW.clock.run(3999)
  T.eq("keeps it on for the rest of its time", module:commands(), {})
  CBW.clock.run(1)
  T.eq("then turns it off", module:commands(), { "digitalIO1=0" })

  send("Digital I/O 1", "TRIGGER", { TIME = "5000" })
  CBW.reload("restart")
  CBW.clock.run(10000)
  module.requests = {}
  CBW.load(IP)
  T.eq("one that ended during the restart is turned off at the start", module:commands()[1], "digitalIO1=0")
  module.requests = {}
  CBW.reload("restart")
  CBW.load(IP)
  T.eq("and only once", module:commands(), {})

  module.down = true
  send("Digital I/O 1", "TRIGGER", { TIME = "500" })
  CBW.clock.run(1000)
  module.down = false
  module.requests = {}
  OnPropertyChanged("Use HTTPS")
  T.eq("an off the module did not answer is sent again at the next connect", module:commands()[1], "digitalIO1=0")
end

--- Moves the driver's clock by `ms` from the timers' clock, as a controller's clock set again does.
--- @param ms number
local function shiftClock(ms)
  ShimSetClock(function()
    return CBW.clock.now() + ms
  end)
end

--- Whether a command turned digital I/O 1 off.
--- @param module FakeModule
--- @return boolean
local function turnedOff(module)
  for _, command in ipairs(module:commands()) do
    if command == "digitalIO1=0" then
      return true
    end
  end
  return false
end

T.section("A digital I/O Trigger and a clock set again during a restart")
do
  CBW.fresh()
  local module = CBW.Module.new("x420")
  CBW.load(IP)
  send("Digital I/O 1", "TRIGGER", { TIME = "5000" })
  CBW.reload("restart")
  shiftClock(-10 * ONE_MINUTE)
  module.requests = {}
  CBW.load(IP)
  T.eq("a clock set back turns it off at once", module:commands()[1], "digitalIO1=0")

  shiftClock(0)
  send("Digital I/O 1", "TRIGGER", { TIME = "5000" })
  CBW.reload("restart")
  shiftClock(10 * ONE_MINUTE)
  module.requests = {}
  CBW.load(IP)
  T.eq("a clock set forward turns it off at once", module:commands()[1], "digitalIO1=0")

  shiftClock(0)
  send("Digital I/O 1", "TRIGGER", { TIME = "5000" })
  CBW.reload("restart")
  shiftClock(ONE_DAY + ONE_MINUTE)
  module.requests = {}
  CBW.load(IP)
  CBW.clock.run(10000)
  T.falsy("one a day past its end is forgotten", turnedOff(module))
  shiftClock(0)
end

T.section("Values that fail to restore at a Director restart")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  CBW.load(IP)
  module.down = true
  CBW.reload("restart")
  local source = debug.getinfo(1, "S").source:match("^@(.*)/") or "."
  package.preload["lib.values"] = function()
    local values = dofile(source .. "/../src/lib/values.lua")
    function values:restoreValues()
      error("a record that does not restore")
    end
    return values
  end
  T.falsy("the init fails", pcall(CBW.load, IP))
  -- Director runs the late init after a failed init
  pcall(ShimLateInit)
  package.preload["lib.values"] = nil
  module.requests = {}
  ReceivedFromProxy(CBW.bindingId("Relay 1"), "OFF", {})
  T.eq("relay 1 still takes a command", module:commands(), { "relay1State=0" })
end

T.section("A second Trigger before the first one's off is answered")
do
  CBW.fresh()
  local module = CBW.Module.new("x420")
  CBW.load(IP)
  send("Digital I/O 1", "TRIGGER", { TIME = "1000" })
  module:hold()
  CBW.clock.run(1000)
  send("Digital I/O 1", "TRIGGER", { TIME = "60000" })
  module:release()
  CBW.reload("restart")
  CBW.load(IP)
  module.requests = {}
  CBW.clock.run(60000)
  T.truthy("the second one still ends after a restart", turnedOff(module))
end

T.section("Saved pulses that are no longer this module's")
do
  CBW.fresh()
  local module = CBW.Module.new("x420")
  CBW.load(IP)
  send("Digital I/O 1", "TRIGGER", { TIME = "60000" })
  UpdateProperty("IP Address", "192.0.2.11", true)
  module.requests = {}
  CBW.clock.run(61000)
  T.falsy("a new IP Address forgets them", turnedOff(module))

  CBW.fresh()
  module = CBW.Module.new("x420")
  CBW.load(IP)
  send("Digital I/O 1", "TRIGGER", { TIME = "60000" })
  CBW.reload("restart")
  module:drop("digitalIO1")
  module.requests = {}
  CBW.load(IP)
  CBW.clock.run(61000)
  T.falsy("one whose point the module no longer reports is forgotten", turnedOff(module))
end

T.section("A setting changed while a pulse is on its way")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  CBW.load(IP)
  module:hold()
  ExecuteCommand("Pulse Relay If Off", { Relay = "Relay 4" })
  -- The answer is lost, and the module is set again
  module.held = nil
  module.values.relay4 = "0"
  OnPropertyChanged("IP Address")
  module.requests = {}
  ExecuteCommand("Pulse Relay If Off", { Relay = "Relay 4" })
  T.eq("the next Pulse Relay If Off pulses", module:commands(), { "relay4=2" })
end

T.section("The module's own variables")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  module.down = true
  CBW.load(IP)
  T.eq("are there before the module answers", {
    Variables["Last Poll Time"],
    Variables["Serial Number"],
    Variables["Model Number"],
    Variables["Firmware Revision"],
  }, { "N/A", "N/A", "N/A", "N/A" })
end

T.section("A refused login")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  module.password = "admin:secret"
  CBW.load(IP)
  T.eq(
    "it says so, and when it tries again",
    Properties["Driver Status"],
    "Wrong username or password (retry in 2 min)"
  )
  T.eq("and adds nothing", next(ShimDynamicBindings()), nil)
  module.requests = {}
  CBW.clock.run(2 * ONE_MINUTE - 1)
  T.eq("it stops polling", #module:requestsTo("/state.xml"), 0)
  CBW.clock.run(1)
  T.eq("until it tries again", #module:requestsTo("/state.xml"), 1)
  UpdateProperty("Password", "secret", true)
  T.eq("the right password connects", Properties["Driver Status"], "Connected")
  local reads = #module:requestsTo("/state.xml")
  CBW.clock.run(10000)
  T.truthy("and polls again", #module:requestsTo("/state.xml") - reads >= 2)

  CBW.fresh()
  module = CBW.Module.new("x410-e")
  module.password = "admin:secret"
  CBW.load(IP)
  module.password = "admin:webrelay"
  CBW.clock.run(2 * ONE_MINUTE)
  T.eq("a login the module takes again connects at the retry", Properties["Driver Status"], "Connected")
  reads = #module:requestsTo("/state.xml")
  CBW.clock.run(10000)
  T.truthy("and polls again", #module:requestsTo("/state.xml") - reads >= 2)

  CBW.fresh()
  module = CBW.Module.new("x410-e")
  module.password = "admin:secret"
  CBW.load(IP)
  module.password = nil
  module.timeoutError = "HTTP GET request failed; Operation timed out"
  CBW.clock.run(2 * ONE_MINUTE)
  T.eq("a retry the module does not answer", Properties["Driver Status"], "Module not responding")
  module.timeoutError = nil
  CBW.clock.run(10000)
  T.eq("goes back to polling", Properties["Driver Status"], "Connected")
end

T.section("A password change with debug printing on")
do
  CBW.fresh()
  CBW.Module.new("x410-e")
  CBW.load(IP)
  DEBUGPRINT = true
  local _, _, output = T.capture(function()
    UpdateProperty("Password", "not-printed-7731", true)
  end)
  DEBUGPRINT = false
  T.falsy("does not print the password", output:find("not-printed-7731", 1, true))
end

T.section("A module without a login")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  CBW.load({ ["IP Address"] = "192.0.2.10", Username = "", Password = "" })
  T.eq("it connects", Properties["Driver Status"], "Connected")
  T.eq("with no login header", Select(module.requests[1], "headers", "Authorization"), nil)
end

T.section("Use HTTPS")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  CBW.load(IP)
  T.eq("is Off by default, so the module is read over HTTP", module.requests[1].scheme, "http")

  module.httpOff = true
  module.requests = {}
  UpdateProperty("Use HTTPS", "On", true)
  CBW.clock.run(3000)
  T.eq("On reads the module over HTTPS", Properties["Driver Status"], "Connected")
  local schemes = {}
  for _, request in ipairs(module.requests) do
    schemes[request.scheme] = true
  end
  T.eq("for every request", schemes, { https = true })
  T.eq(
    "accepting the module's own certificate",
    { module.requests[1].options.ssl_verify_peer, module.requests[1].options.ssl_verify_host },
    { false, false }
  )

  module.requests = {}
  send("Relay 1", "ON")
  T.eq("a command goes over HTTPS too", module.requests[#module.requests].scheme, "https")

  UpdateProperty("Use HTTPS", "Off", true)
  T.eq("Off again reads over HTTP", module.requests[#module.requests].scheme, "http")
  T.eq("which a module with HTTP off doesn't answer", Properties["Driver Status"], "Module not responding")
end

T.section("A secure connection the module doesn't complete")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  module.tlsBroken = true
  local _, _, output = T.capture(function()
    CBW.load({ ["IP Address"] = "192.0.2.10", ["Use HTTPS"] = "On", ["Log Mode"] = "Print" })
    CBW.clock.run(9000)
  end)
  T.eq("says so", Properties["Driver Status"], "No secure connection to the module (retry in 2 min)")
  local _, count = output:gsub("did not answer", "")
  T.eq("and logs it once", count, 1)
  module.tlsBroken = false
  CBW.clock.run(2 * ONE_MINUTE)
  T.eq("connects once the module completes it", Properties["Driver Status"], "Connected")
end

T.section("A timeout from a host whose name holds SSL")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  module.timeoutError = "HTTP GET request to https://CBW-SSL.local/state.xml failed; Operation timed out"
  CBW.load({ ["IP Address"] = "CBW-SSL.local", ["Use HTTPS"] = "On" })
  T.eq("is a module not responding", Properties["Driver Status"], "Module not responding")
end

T.section("An SSL error over HTTP")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  module.timeoutError = "HTTP GET request failed; SSL connect error"
  CBW.load(IP)
  T.eq("is a module not responding", Properties["Driver Status"], "Module not responding")
end

T.section("A module that stops answering")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  CBW.load(IP)
  local relay = CBW.bindingId("Relay 1")
  module.down = true
  CBW.clock.run(3000)
  T.eq("it says so", Properties["Driver Status"], "Module not responding")
  T.eq("its connections stay", CBW.bindingId("Relay 1"), relay)
  module.down = false
  CBW.clock.run(3000)
  T.eq("it connects again", Properties["Driver Status"], "Connected")
end

T.section("No IP Address")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  CBW.load()
  T.eq("it says what to set", Properties["Driver Status"], "Set the IP Address to the module's address")
  CBW.clock.run(10000)
  T.eq("and reads nothing", #module.requests, 0)
  UpdateProperty("IP Address", "192.0.2.10", true)
  T.eq("an address connects", Properties["Driver Status"], "Connected")
end

T.section("A point the module stops reporting")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  CBW.load(IP)
  local relay4 = CBW.bindingId("Relay 4")
  T.truthy("relay 4 has a connection", relay4)
  module:drop("relay4")
  CBW.clock.run(3000)
  T.eq("its connection is removed", CBW.bindingId("Relay 4"), nil)
  T.eq("and its command handler", RFP[relay4], nil)
  T.truthy("the others stay", CBW.bindingId("Relay 3"))
end

T.section("A point the module stops reporting, with a device bound to it")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  CBW.load(PRINT)
  local relay3 = CBW.bindingId("Relay 3")
  C4:Bind(C4:GetDeviceID(), relay3, 300, 1, "RELAY")
  module:drop("relay3")
  local _, _, output = T.capture(function()
    CBW.clock.run(15000)
  end)
  T.eq("its connection is kept", CBW.bindingId("Relay 3"), relay3)
  T.truthy("and its command handler", RFP[relay3])
  T.eq("which is logged once", linesWith(output, "Keeping connection Relay 3"), 1)

  table.insert(module.tags, "relay3")
  module.values.relay3 = "1"
  CBW.clearTold()
  CBW.clock.run(5000)
  T.eq("the point coming back tells the device its state", CBW.commandsTold(relay3), { "CLOSED" })

  C4:Unbind(300, 1)
  module:drop("relay3")
  CBW.clock.run(5000)
  T.eq("once nothing is bound, the next state removes it", CBW.bindingId("Relay 3"), nil)
end

T.section("A state page with no points")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  CBW.load(IP)
  local relay1 = CBW.bindingId("Relay 1")
  for _, tag in ipairs({ unpack(module.tags) }) do
    module:drop(tag)
  end
  CBW.clock.run(3000)
  T.eq("keeps every connection", CBW.bindingId("Relay 1"), relay1)
  T.truthy("and its command handler", RFP[relay1])
  T.eq("and says so", Properties["Driver Status"], "The module reports no relays, inputs or sensors")
end

T.section("A sensor reading that is not a temperature")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  CBW.load(IP)
  local sensor = CBW.bindingId("Temperature 1")
  local told = #CBW.commandsTold(sensor)
  for _, text in ipairs({ "x.x", "45.0 %" }) do
    module.values.oneWireSensor1 = text
    CBW.clock.run(3000)
    T.eq(text .. " leaves the sensor's variable as it was", Variables["Sensor 1 Temp"], "71.6")
    T.eq(text .. " tells its connection nothing", #CBW.commandsTold(sensor), told)
    T.eq(text .. " keeps its connection", CBW.bindingId("Temperature 1"), sensor)
  end
  module.values.oneWireSensor1 = "72.5 F"
  CBW.clock.run(3000)
  T.eq("a temperature again is shown", Variables["Sensor 1 Temp"], "72.5")
end

T.section("A sensor that keeps reading no temperature")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  CBW.load({ ["IP Address"] = "192.0.2.10", ["Log Level"] = "4 - Debug", ["Log Mode"] = "Print" })
  --- How many lines in `output` say a reading is not a temperature.
  local function noted(output)
    local _, count = output:gsub("not a temperature", "")
    return count
  end
  module.values.oneWireSensor1 = "x.x"
  local _, _, output = T.capture(function()
    CBW.clock.run(9000)
  end)
  T.eq("is logged once over three polls", noted(output), 1)
  module.values.oneWireSensor1 = "45.0 %"
  _, _, output = T.capture(function()
    CBW.clock.run(9000)
  end)
  T.eq("a humidity is not logged as one", noted(output), 0)
  module.values.oneWireSensor1 = "x.x"
  _, _, output = T.capture(function()
    CBW.clock.run(9000)
  end)
  T.eq("and once more when its reading changes", noted(output), 1)
end

T.section("A 400 Series humidity sensor")
do
  CBW.fresh()
  local module = CBW.Module.new("x405")
  CBW.load(IP)
  local names = {}
  for _, binding in pairs(ShimDynamicBindings()) do
    names[binding.name] = binding.class
  end
  T.eq("a humidity connection, no temperature one for it, and none for an empty port", names, {
    ["Temperature 1"] = "TEMPERATURE_VALUE",
    ["Humidity 2"] = "HUMIDITY_VALUE",
    ["Temperature 3"] = "TEMPERATURE_VALUE",
  })
  local humidity = CBW.bindingId("Humidity 2")
  T.eq(
    "it is told it is active, then its humidity",
    CBW.commandsTold(humidity),
    { "VALUE_INITIALIZE", "VALUE_CHANGED" }
  )
  local told = lastTold("Humidity 2").params
  T.eq("as a percent", { told.VALUE, told.SCALE, told.CELSIUS, told.FAHRENHEIT }, { 41.5, "PERCENT" })
  T.truthy("with when it was read", told.TIMESTAMP)
  T.eq("its variable", Variables["Humidity 2"], "41.5")
  T.eq("the sensor has no temperature variable", Variables["Sensor 2 Temp"], nil)

  module.values.oneWireSensor2 = "43.0 %"
  CBW.clock.run(3000)
  T.eq("a new humidity is told", { lastTold("Humidity 2").command, lastTold("Humidity 2").params.VALUE }, {
    "VALUE_CHANGED",
    43,
  })
  T.eq("and its variable follows", Variables["Humidity 2"], "43")
  local count = #CBW.commandsTold(humidity)
  module.values.oneWireSensor2 = "x.x"
  CBW.clock.run(3000)
  T.eq("a reading it misses keeps its connection", CBW.bindingId("Humidity 2"), humidity)
  T.eq("tells it nothing", #CBW.commandsTold(humidity), count)
  T.eq("leaves its variable", Variables["Humidity 2"], "43")
  T.eq("and adds no temperature connection", CBW.bindingId("Temperature 2"), nil)
  module:drop("oneWireSensor2")
  CBW.clock.run(3000)
  T.eq("a sensor the module stops reporting loses its humidity connection", CBW.bindingId("Humidity 2"), nil)
end

T.section("A WebRelay-10 humidity sensor")
do
  CBW.fresh()
  CBW.Module.new("webrelay-10")
  CBW.load(IP)
  T.eq("H41.2 is humidity 2", Variables["Humidity 2"], "41.2")
  T.eq("told as a percent", { lastTold("Humidity 2").params.VALUE, lastTold("Humidity 2").params.SCALE }, {
    41.2,
    "PERCENT",
  })
  T.eq("and no temperature connection for it", CBW.bindingId("Temperature 2"), nil)
  T.eq("its input high times and external variables", {
    Variables["Input 1 High Time"],
    Variables["Input 2 High Time"],
    Variables["External Variable 0"],
    Variables["External Variable 4"],
  }, { "0", "0", "0", "0" })
end

T.section("The XW-210-I's sensor alarms")
do
  CBW.fresh()
  local module = CBW.Module.new("xw-210-i")
  CBW.load(IP)
  T.eq("each sensor's alarm is a variable", { Variables["Sensor 1 Alarm"], Variables["Sensor 4 Alarm"] }, { "0", "0" })
  module.values.s1Alrm = "1"
  CBW.clock.run(5000)
  T.eq("and follows the module", Variables["Sensor 1 Alarm"], "1")
end

T.section("The original WebRelay's reboot readings")
do
  CBW.fresh()
  local module = CBW.Module.new("webrelay-original")
  CBW.load(IP)
  T.eq("the reboot state and count are variables", { Variables["Reboot State"], Variables["Total Reboots"] }, {
    "0",
    "0",
  })
  module.values.totalreboots = "3"
  CBW.clock.run(5000)
  T.eq("and follow the module", Variables["Total Reboots"], "3")
end

T.section("A sensor while the module does not answer")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  CBW.load(IP)
  local sensor = CBW.bindingId("Temperature 1")
  local relay = CBW.bindingId("Relay 1")
  CBW.clearTold()
  module.down = true
  CBW.clock.run(15000)
  T.eq("is told its reading is unavailable, once", CBW.commandsTold(sensor), { "VALUE_UNAVAILABLE" })
  T.eq("as offline", CBW.told[sensor][1].params, { STATUS = "offline" })
  T.eq("a relay is told nothing", CBW.commandsTold(relay), {})
  module.down = false
  CBW.clock.run(5000)
  T.eq(
    "once it answers, the sensor is told it is active again",
    CBW.commandsTold(sensor),
    { "VALUE_UNAVAILABLE", "VALUE_INITIALIZE", "VALUE_CHANGED" }
  )
end

T.section("A new IP Address that does not answer, then the working one again")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  CBW.load(IP)
  local ids = { CBW.bindingId("Input 1"), CBW.bindingId("Relay 1"), CBW.bindingId("Temperature 1") }
  CBW.clock.run(10000)
  CBW.clearTold()
  module.down = true
  UpdateProperty("IP Address", "192.0.2.1", true)
  CBW.clock.run(15000)
  T.eq("the sensor is told its reading is unavailable", CBW.commandsTold(ids[3]), { "VALUE_UNAVAILABLE" })
  T.eq("an input and a relay are told nothing", { CBW.commandsTold(ids[1]), CBW.commandsTold(ids[2]) }, { {}, {} })
  CBW.clearTold()
  module.down = false
  UpdateProperty("IP Address", "192.0.2.10", true)
  T.eq("once it answers, each is told its state once", {
    CBW.commandsTold(ids[1]),
    CBW.commandsTold(ids[2]),
    CBW.commandsTold(ids[3]),
  }, { { "OPENED" }, { "OPENED" }, { "VALUE_INITIALIZE", "VALUE_CHANGED" } })
  CBW.clearTold()
  CBW.clock.run(20000)
  T.eq("and then nothing while nothing changes", {
    CBW.commandsTold(ids[1]),
    CBW.commandsTold(ids[2]),
    CBW.commandsTold(ids[3]),
  }, { {}, {}, {} })
  module.values.digitalInput1 = "1"
  CBW.clock.run(5000)
  T.eq("and a change when one does", CBW.commandsTold(ids[1]), { "CLOSED" })
end

T.section("An error showing the module's state")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  CBW.load(PRINT)
  local values = package.loaded["lib.values"]
  values.update = function()
    error("a variable that does not update")
  end
  local _, _, output = T.capture(function()
    CBW.clock.run(5000)
  end)
  values.update = nil
  T.truthy("is logged as the driver's", output:find("Showing the module's state failed", 1, true))
  T.eq("not as the module not answering", linesWith(output, "did not answer"), 0)
  T.eq("which still shows connected", Properties["Driver Status"], "Connected")
  module.values.relay1 = "1"
  CBW.clock.run(5000)
  T.eq("and the next state is shown", Variables["Relay 1 State"], "1")
end

T.section("A device bound to a connection")
do
  CBW.fresh()
  CBW.Module.new("x410-e")
  CBW.load(IP)
  local input = CBW.bindingId("Input 4")
  OnBindingChanged(input, "CONTACT_SENSOR", true, 300, 1)
  T.eq("is told the point's state", CBW.commandsTold(input), { "CLOSED", "CLOSED" })
end

T.section("A humidity sensor that reads nothing at first")
do
  CBW.fresh()
  local module = CBW.Module.new("x405")
  module.values.oneWireSensor2 = "x.x"
  CBW.load(IP)
  T.eq("gets no temperature connection", CBW.bindingId("Temperature 2"), nil)
  module.values.oneWireSensor2 = "41.5 %"
  CBW.clock.run(3000)
  T.truthy("gets its humidity connection", CBW.bindingId("Humidity 2"))
  T.eq("and still no temperature one", CBW.bindingId("Temperature 2"), nil)
end

T.section("A humidity probe swapped for a temperature probe")
do
  CBW.fresh()
  local module = CBW.Module.new("x405")
  CBW.load(IP)
  T.truthy("has a humidity connection", CBW.bindingId("Humidity 2"))
  module.values.oneWireSensor2 = "70.1 F"
  CBW.clock.run(3000)
  T.eq("loses it once the port reads a temperature", CBW.bindingId("Humidity 2"), nil)
  T.truthy("and gets a temperature connection", CBW.bindingId("Temperature 2"))
end

T.section("Connections take the names set on the module")
do
  CBW.fresh()
  CBW.Module.new("x410-e", { names = true })
  CBW.load(IP)
  T.truthy("a named input", CBW.bindingId("Door Contact"))
  T.truthy("a named sensor", CBW.bindingId("Attic Temp"))
  T.truthy("an unnamed input keeps the driver's name", CBW.bindingId("Input 1"))
  T.eq("and the named ones have no other", { CBW.bindingId("Input 4"), CBW.bindingId("Temperature 1") }, {})
end

T.section("A project's connections keep their names when the module has names")
do
  CBW.fresh()
  CBW.Module.new("x410-e")
  CBW.load(IP)
  local input = CBW.bindingId("Input 4")
  CBW.reload("update")
  CBW.Module.new("x410-e", { names = true })
  CBW.load(IP)
  T.eq("Input 4 keeps its name and id", CBW.bindingId("Input 4"), input)
  T.eq("and gets no second connection", CBW.bindingId("Door Contact"), nil)

  CBW.fresh()
  local named = CBW.Module.new("x410-e", { names = true })
  CBW.load(IP)
  local contact = CBW.bindingId("Door Contact")
  named.pages["/customState.xml"] = nil
  CBW.clock.run(ONE_MINUTE + 3000)
  T.eq(
    "a connection named on the module keeps that name when the names can't be read",
    CBW.bindingId("Door Contact"),
    contact
  )
end

T.section("A names page with a comment")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e", { names = true })
  module.pages["/customState.xml"] =
    module.pages["/customState.xml"]:gsub("<datavalues>", "<datavalues>\n<!-- <legacyInput>0</legacyInput> -->", 1)
  CBW.load(IP)
  T.truthy("still names the connections", CBW.bindingId("Door Contact"))
end

T.section("A module whose pages disagree gives no names")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e", { names = true })
  module:drop("register1")
  CBW.load(IP)
  T.truthy("its points keep the driver's names", CBW.bindingId("Input 4"))
end

T.section("The programming commands' lists")
do
  CBW.fresh()
  CBW.Module.new("x401", { names = true })
  CBW.load(IP)
  local relays = GetCommandParamList("Set Relay", "Relay")
  T.eq("relays and digital I/O, with their names on the module", relays[1], "Relay 1 (Gate Opener)")
  T.eq("every relay command lists the same", GetCommandParamList("Pulse Relay If Off", "Relay"), relays)
  T.eq("a register", GetCommandParamList("Set Register", "Register"), { "Register 1" })
  T.eq("another parameter has no list", GetCommandParamList("Set Relay", "State"), {})

  CBW.fresh()
  CBW.Module.new("x417", { names = true })
  CBW.load(IP)
  T.eq(
    "analog outputs",
    GetCommandParamList("Set Analog Output", "Output"),
    { "Analog Output 1", "Analog Output 2 (Damper Position)" }
  )
  T.eq("a counter", GetCommandParamList("Set Counter", "Counter"), { "Counter 1" })
end

--- The commands the module was sent since `from`.
--- @param module FakeModule
--- @param from integer
--- @return string[]
local function sentSince(module, from)
  local all = module:commands()
  local list = {}
  for i = from + 1, #all do
    table.insert(list, all[i])
  end
  return list
end

T.section("Relay programming commands")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  CBW.load(IP)
  local from = #module:commands()
  ExecuteCommand("Set Relay", { Relay = "Relay 2", State = "On" })
  T.eq("Set Relay turns it on", module.values.relay2, "1")
  ExecuteCommand("Set Relay", { Relay = "Relay 2", State = "Off" })
  ExecuteCommand("Toggle Relay", { Relay = "Relay 3" })
  T.eq("Toggle Relay toggles it on the module", module.values.relay3, "1")
  ExecuteCommand("Pulse Relay", { Relay = "Relay 1", Seconds = "2.5" })
  T.eq("each as the 400 Series takes it, the pulse time ahead", sentSince(module, from), {
    "relay2=1",
    "relay2=0",
    "relay3=5",
    "pulseTime1=2.5&relay1=2",
  })
  from = #module:commands()
  ExecuteCommand("Pulse Relay If Off", { Relay = "Relay 1", Seconds = "2" })
  T.eq("Pulse Relay If Off leaves a relay that is on", sentSince(module, from), {})
  ExecuteCommand("Pulse Relay If Off", { Relay = "Relay 4", Seconds = "" })
  T.eq("and pulses one that is off, for the module's own time without one", sentSince(module, from), { "relay4=2" })
  CBW.clock.run(3000)
  from = #module:commands()
  ExecuteCommand("Set Relay", { Relay = "Relay 9", State = "On" })
  T.eq("a relay the module does not report is sent nothing", sentSince(module, from), {})
end

T.section("Register, counter and analog output programming commands")
do
  CBW.fresh()
  local module = CBW.Module.new("x417", { names = true })
  CBW.load(IP)
  local from = #module:commands()
  ExecuteCommand("Set Register", { Register = "Register 1", Value = "42" })
  T.eq("Set Register sets it", Variables["Register 1"], "42")
  ExecuteCommand("Set Counter", { Counter = "Counter 1", Value = "7" })
  T.eq("Set Counter sets it", Variables["Counter 1"], "7")
  ExecuteCommand("Set Analog Output", { Output = "Analog Output 2 (Damper Position)", Value = "3.5" })
  T.eq("Set Analog Output sets it", Variables["Analog Output 2"], "3.5")
  ExecuteCommand("Set Analog Output", { Output = "Analog Output 1 (A Name Since Changed)", Value = "1" })
  T.eq("each by its tag, a choice saved under an older name still matched", sentSince(module, from), {
    "register1=42",
    "count1=7",
    "analogOutput2=3.5",
    "analogOutput1=1",
  })
  from = #module:commands()
  ExecuteCommand("Set Register", { Register = "Register 1", Value = "lots" })
  T.eq("a value that is not a number is not sent", sentSince(module, from), {})
end

T.section("A programming command with no module set")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  CBW.load(PRINT)
  UpdateProperty("IP Address", "")
  OnPropertyChanged("IP Address")
  local from = #module:commands()
  local _, _, output = T.capture(function()
    ExecuteCommand("Set Relay", { Relay = "Relay 1", State = "On" })
  end)
  T.eq("says why", linesWith(output, "no IP Address is set"), 1)
  UpdateProperty("IP Address", IP["IP Address"])
  OnPropertyChanged("IP Address")
  CBW.clock.run(6000)
  T.eq("and is not sent once the module is set", sentSince(module, from), {})
end

T.section("Pulse Relay If Off twice while the first pulse is on its way")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  CBW.load(IP)
  local from = #module:commands()
  module:hold()
  ExecuteCommand("Pulse Relay If Off", { Relay = "Relay 4" })
  ExecuteCommand("Pulse Relay If Off", { Relay = "Relay 4" })
  module:release()
  T.eq("pulses once", sentSince(module, from), { "relay4=2" })
end

T.section("Programming commands before the module's first state")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  module:hold()
  CBW.load(IP)
  ExecuteCommand("Set Relay", { Relay = "Relay 2", State = "On" })
  for _ = 1, 21 do
    ExecuteCommand("Toggle Relay", { Relay = "Relay 3" })
  end
  T.eq("wait for it", module:commands(), {})
  module:release()
  local sent = module:commands()
  T.eq("then run, the oldest dropped past twenty", #sent, 20)
  T.eq("in order", { sent[1], sent[20] }, { "relay3=5", "relay3=5" })

  CBW.fresh()
  module = CBW.Module.new("x410-e")
  module.down = true
  CBW.load(PRINT)
  ExecuteCommand("Set Relay", { Relay = "Relay 2", State = "On" })
  local _, _, output = T.capture(function()
    CBW.clock.run(15000)
  end)
  T.eq("are dropped, once, when the module does not answer", linesWith(output, "dropped"), 1)
  module.down = false
  CBW.clock.run(6000)
  T.eq("and never sent", module:commands(), {})
end

T.section("Pulse times programming gives")
do
  CBW.fresh()
  local module = CBW.Module.new("x410-e")
  CBW.load(PRINT)
  local from = #module:commands()
  local _, _, output = T.capture(function()
    ExecuteCommand("Pulse Relay", { Relay = "Relay 1", Seconds = "5s" })
    CBW.clock.run(3000)
    ExecuteCommand("Pulse Relay", { Relay = "Relay 2", Seconds = "-3" })
    CBW.clock.run(3000)
    ExecuteCommand("Pulse Relay", { Relay = "Relay 3", Seconds = "3000000" })
  end)
  T.eq("are ignored when not a positive number, with a warning", linesWith(output, "not a positive number"), 2)
  T.eq("and a day at most", linesWith(output, "longer than a day"), 1)
  T.eq("as sent", sentSince(module, from), { "relay1=2", "relay2=2", "pulseTime3=86400&relay3=2" })
end

T.section("Values programming gives")
do
  CBW.fresh()
  local module = CBW.Module.new("x417")
  CBW.load(IP)
  local from = #module:commands()
  ExecuteCommand("Set Register", { Register = "Register 1", Value = "1e20" })
  ExecuteCommand("Set Analog Output", { Output = "Analog Output 1", Value = "1.23456" })
  ExecuteCommand("Set Counter", { Counter = "Counter 1", Value = "1e999" })
  T.eq("go in plain decimal, and one that is not finite is not sent", sentSince(module, from), {
    "register1=100000000000000000000",
    "analogOutput1=1.235",
  })
end

T.finish()
