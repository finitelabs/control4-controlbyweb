--- Remote Services push from a 400 Series module: the driver listens on the Push Port, answers
--- each state page with ACK, reads the state at once, takes links only from the module at the IP
--- Address, closes idle and surplus links, and polls less often, but still polls, while the
--- module pushes. In Push mode it tries once to turn on the module's Remote Services through its
--- setup pages, and in Poll mode turns off only what it turned on.
---
--- Run from the driver root:
---   make test
--- or:
---   ./test/run_test.sh test_controlbyweb_push.lua

local T = require("testlib")
local CBW = require("controlbyweb_fixtures")
local push = require("controlbyweb.push")

local IP = { ["IP Address"] = "192.0.2.10", ["Connection Mode"] = "Push" }

--- Push Status while it waits for the module on port 9100.
local WAITING = "Waiting for the module on port 9100"

--- Push Status once the driver could not turn on the module's Remote Services.
local FALLBACK = "Polling; turn on Remote Services on the module: server 192.0.2.1, port 9100"

--- `props` in Push mode.
--- @param props table
--- @return table
local function pushMode(props)
  props["Connection Mode"] = "Push"
  return props
end
local LINK = 7

--- What the driver saved of the Remote Services it turned on.
--- @return table?
function CBW_persisted()
  return require("lib.persist"):get("RemoteServicesTurnedOn")
end

--- What a module sends on its link: its connection string, then its state page.
--- @param module table
--- @return string
local function connectionAndState(module)
  return "CBW link\r\n" .. module:stateXml()
end

--- How many times the state page was read.
--- @param module table
--- @return integer
local function reads(module)
  return #module:requestsTo("/state.xml")
end

--- A client links to the Push Port.
--- @param handle integer
--- @param port integer?
local function open(handle, port)
  OnServerConnectionStatusChanged(handle, port or 9100, "ONLINE")
end

--- A client links and sends `data` from `address`.
--- @param handle integer
--- @param data string
--- @param address string?
local function linkAndSend(handle, data, address)
  open(handle)
  OnServerDataIn(handle, data, address or "192.0.2.10", "49152")
end

--- A fresh item listening, its server online.
--- @param props table?
--- @return table module
local function listening(props)
  CBW.fresh()
  CBW.server.reset()
  local module = CBW.Module.new("x410-e")
  CBW.load(props or IP)
  OnServerStatusChanged(9100, "ONLINE")
  return module
end

T.section("Finding the pages a link sends")
do
  local page = "<datavalues><relay1>0</relay1></datavalues>"
  T.eq("none in a connection string", { push.pages("CBW link") }, { 0, "CBW link" })
  T.eq("one after its connection string", { push.pages("CBW link" .. page) }, { 1, "" })
  T.eq("two at once, and what follows", { push.pages(page .. page .. "<data") }, { 2, "<data" })
  T.eq("a page cut in two waits", { push.pages("<datavalues><rel") }, { 0, "<datavalues><rel" })
  T.eq("a page's end alone is no page", select(1, push.pages("</relay1></datavalues>")), 0)
  local long = "<datavalues>" .. string.rep("x", push.MAX_PENDING)
  T.eq("too long an unfinished page is dropped", { push.pages(long) }, { 0, "" })
  T.eq("of other text, only a short tail is kept", select(2, push.pages(string.rep("x", 100))), string.rep("x", 11))
end

T.section("Telling the module's address")
do
  T.truthy("the same address", push.fromModule("192.0.2.10", "192.0.2.10"))
  T.truthy("with a port on the IP Address", push.fromModule("192.0.2.10", " 192.0.2.10:8080 "))
  T.truthy("an IPv4-mapped address", push.fromModule("::ffff:192.0.2.10", "192.0.2.10"))
  T.truthy("an IPv6 address in brackets", push.fromModule("fd00::1", "[FD00::1]:80"))
  T.falsy("another address", push.fromModule("192.0.2.11", "192.0.2.10"))
  T.falsy("no IP Address", push.fromModule("192.0.2.10", ""))
  T.truthy("an IPv4 address is numeric", push.isNumeric("192.0.2.10:80"))
  T.truthy("an IPv6 address is numeric", push.isNumeric("[fd00::1]:80"))
  T.falsy("a host name is not", push.isNumeric("module.local"))
  T.falsy("nor a host name with a port", push.isNumeric("module.local:80"))
end

T.section("Poll, the default")
do
  CBW.fresh()
  CBW.server.reset()
  CBW.Module.new("x410-e")
  CBW.load({ ["IP Address"] = "192.0.2.10" })
  T.eq("listens on no port", CBW.server.ports, {})
  T.eq("says push is off", Properties["Push Status"], "Off")
  T.falsy("and hides the Push Port", CBW.shown["Push Port"])
end

T.section("Listening on the Push Port")
do
  CBW.fresh()
  CBW.server.reset()
  CBW.Module.new("x410-e")
  CBW.load(IP)
  T.eq("it listens on 9100", CBW.server.ports, { 9100 })
  OnServerStatusChanged(9100, "ONLINE")
  T.eq("then waits for the module", Properties["Push Status"], WAITING)
  T.truthy("and shows the Push Port", CBW.shown["Push Port"])
  T.truthy("and the Push Address", CBW.shown["Push Address"])
  OnServerStatusChanged(9100, "OFFLINE")
  T.eq("a port it can't take is said", Properties["Push Status"], "Port 9100 is not available")

  Properties["Push Port"] = "9200"
  OnPropertyChanged("Push Port")
  T.eq("a new port closes the old one first", CBW.server.ports, { 9100, "destroyed 9100", 9200 })
  OnServerStatusChanged(9100, "OFFLINE")
  T.eq("the old port going offline says nothing", Properties["Push Status"], "Waiting for the module on port 9200")
  open(LINK, 9100)
  OnServerDataIn(LINK, "<datavalues><relay1>1</relay1></datavalues>", "192.0.2.10", "49152")
  T.eq("a link on the old port is not answered", CBW.server.sentTo(LINK), "")

  Properties["Connection Mode"] = "Poll"
  OnPropertyChanged("Connection Mode")
  T.eq("Poll stops listening on it", CBW.server.ports, { 9100, "destroyed 9100", 9200, "destroyed 9200" })
  T.eq("and says so", Properties["Push Status"], "Off")
  T.falsy("and hides the Push Port", CBW.shown["Push Port"])
  T.falsy("and the Push Address", CBW.shown["Push Address"])

  Properties["Push Port"] = "9100"
  Properties["Connection Mode"] = "Push"
  OnPropertyChanged("Connection Mode")
  T.truthy("Push shows the Push Port", CBW.shown["Push Port"])
  CBW.reload("update")
  T.eq("a driver going away stops listening", CBW.server.ports[#CBW.server.ports], "destroyed 9100")
end

T.section("A module named by host name")
do
  CBW.fresh()
  CBW.server.reset()
  CBW.Module.new("x410-e")
  CBW.load(pushMode({ ["IP Address"] = "module.local" }))
  T.eq("is not listened for", CBW.server.ports, {})
  T.eq("and the status says why", Properties["Push Status"], "Needs the module's numeric IP Address")
  Properties["IP Address"] = "192.0.2.10"
  OnPropertyChanged("IP Address")
  T.eq("a numeric address listens", CBW.server.ports, { 9100 })
  Properties["IP Address"] = "module.local"
  OnPropertyChanged("IP Address")
  T.eq("and a host name again stops", CBW.server.ports, { 9100, "destroyed 9100" })
end

T.section("A state the module pushes")
do
  local module = listening()
  local before = reads(module)
  module.values.relay1 = "1"
  linkAndSend(LINK, connectionAndState(module))
  T.eq("is answered ACK", CBW.server.sentTo(LINK), "ACK")
  T.eq("and the state is read at once, with units", reads(module) - before, 1)
  T.eq("which is shown", Variables["Relay 1 State"], "1")
  T.eq("the status says changes come in", Properties["Push Status"], "Receiving changes from the module")

  local page = module:stateXml()
  OnServerDataIn(LINK, page:sub(1, 60), "192.0.2.10", "49152")
  T.eq("half a page waits", CBW.server.sentTo(LINK), "ACK")
  OnServerDataIn(LINK, page:sub(61), "192.0.2.10", "49152")
  T.eq("its rest is answered", CBW.server.sentTo(LINK), "ACKACK")
  OnServerDataIn(LINK, page .. page, "192.0.2.10", "49152")
  T.eq("two pages at once are answered twice", CBW.server.sentTo(LINK), "ACKACKACKACK")

  CBW.clock.run(70000)
  T.falsy("the module's quiet link stays open", CBW.server.closed[LINK])
end

T.section("Polling while the module pushes")
do
  local module = listening()
  linkAndSend(LINK, connectionAndState(module))
  local before = reads(module)
  CBW.clock.run(30000)
  T.eq("it still polls, every 30 s", reads(module) - before, 1)

  OnServerConnectionStatusChanged(LINK, 9100, "OFFLINE")
  T.eq("a closed link waits again", Properties["Push Status"], WAITING)
  before = reads(module)
  CBW.clock.run(9000)
  T.eq("and polls at the module's rate", reads(module) - before, 3)
end

T.section("A push while a poll waits for its answer")
do
  local module = listening()
  CBW.clock.run(3000)
  module:hold()
  CBW.clock.run(3000)
  local before = reads(module)
  module.values.relay2 = "1"
  linkAndSend(LINK, connectionAndState(module))
  T.eq("adds no read beside it", reads(module), before)
  module:release()
  T.eq("reads again once it is answered", reads(module), before + 1)
  T.eq("and shows the change", Variables["Relay 2 State"], "1")
end

T.section("A link from another address")
do
  local module = listening(pushMode({ ["IP Address"] = "192.0.2.10", ["Log Mode"] = "Print" }))
  local before = reads(module)
  local _, _, output = T.capture(function()
    linkAndSend(LINK, connectionAndState(module), "192.0.2.99")
    linkAndSend(LINK + 1, connectionAndState(module), "192.0.2.99")
  end)
  T.eq("is not answered", CBW.server.sentTo(LINK), "")
  T.truthy("is closed", CBW.server.closed[LINK])
  T.eq("reads nothing", reads(module), before)
  local _, warnings = output:gsub("Refusing a Remote Services link from 192.0.2.99", "")
  T.eq("is logged once", warnings, 1)
  T.eq("and leaves the status", Properties["Push Status"], WAITING)
end

T.section("A link before the driver has started")
do
  CBW.fresh()
  CBW.server.reset()
  local module = CBW.Module.new("x410-e")
  local port
  CBW.server.onCreate = function(listened)
    CBW.server.onCreate = nil
    port = listened
    linkAndSend(LINK, connectionAndState(module), "192.0.2.99")
  end
  local _, _, output = T.capture(function()
    CBW.load(pushMode({ ["IP Address"] = "192.0.2.10", ["Log Mode"] = "Print" }))
  end)
  T.eq("comes on the port it listens on", port, 9100)
  T.eq("is not answered", CBW.server.sentTo(LINK), "")
  T.truthy("is closed", CBW.server.closed[LINK])
  T.excludes("and is not logged as refused", output, "Refusing")
  OnServerStatusChanged(9100, "ONLINE")
  _, _, output = T.capture(function()
    linkAndSend(LINK + 1, connectionAndState(module), "192.0.2.99")
  end)
  T.contains("and is not remembered: a later one from its address is refused", output, "Refusing")
end

T.section("Idle and surplus links")
do
  local module = listening()
  linkAndSend(LINK, connectionAndState(module))
  open(20)
  CBW.clock.run(70000)
  T.truthy("a link that sends nothing for a minute is closed", CBW.server.closed[20])
  T.falsy("the module's link is not", CBW.server.closed[LINK])

  for handle = 30, 33 do
    open(handle)
  end
  T.truthy("a fifth link closes the oldest", CBW.server.closed[30])
  T.falsy("and leaves the module's", CBW.server.closed[LINK])
  T.falsy("and the others", CBW.server.closed[31])
end

T.section("The module the IP Address names changes")
do
  local module = listening(pushMode({ ["IP Address"] = "192.0.2.10:80" }))
  linkAndSend(LINK, connectionAndState(module))
  T.eq("a port on the IP Address still takes the module's link", CBW.server.sentTo(LINK), "ACK")

  Properties["Password"] = "secret"
  OnPropertyChanged("Password")
  T.falsy("a new password keeps the link", CBW.server.closed[LINK])
  T.eq("and its status", Properties["Push Status"], "Receiving changes from the module")

  Properties["IP Address"] = "192.0.2.20"
  OnPropertyChanged("IP Address")
  T.truthy("another module closes it", CBW.server.closed[LINK])
  T.eq("and waits again", Properties["Push Status"], WAITING)
end

--- How many times the setup form was read and submitted.
--- @param module table
--- @return integer reads
--- @return integer submits
local function setupCalls(module)
  return #module:requestsTo("/adv-network.json"), #module.submits
end

T.section("Turning on the module's Remote Services")
do
  local module = listening()
  local submit = module.submits[1]
  T.truthy("the setup form is submitted", submit)
  T.eq("to the page the module's setup submits to", submit.path, "/adv-network.srv")
  T.eq(
    "with its login",
    Select(submit.headers, "Authorization"),
    "Basic " .. C4:Base64Encode(Properties["Username"] .. ":" .. Properties["Password"])
  )
  local expected = CBW.setupForm()
  expected.gen1_remoteServicesEnabled = "1"
  expected.gen1_rmtSrvVersion = "1"
  expected.gen1_rmtSrvUseClientCert = "0"
  expected.gen1_rmtSrvHostName = "192.0.2.1"
  expected.gen1_rmtSrvPort = "9100"
  expected.gen1_rmtSrvInterval = "1"
  expected.gen1_modbusMode = nil
  T.eq("every other field is sent as served, the disabled one left out", submit.fields, expected)
  T.eq("it waits for the module", Properties["Push Status"], WAITING)
  T.eq("and remembers it turned it on", CBW_persisted(), {
    module = "192.0.2.10",
    server = "192.0.2.1",
    port = 9100,
    saved = {
      gen1_remoteServicesEnabled = "0",
      gen1_rmtSrvHostName = "devices.controlbyweb.cloud",
      gen1_rmtSrvPort = "8000",
      gen1_rmtSrvInterval = "30",
      gen1_rmtSrvVersion = "2",
      gen1_rmtSrvUseClientCert = "1",
    },
  })

  linkAndSend(LINK, connectionAndState(module))
  CBW.clock.run(3 * 60000)
  T.eq("a link in time keeps the module's status", Properties["Push Status"], "Receiving changes from the module")
end

T.section("The module does not link in time")
do
  local module = listening()
  CBW.clock.run(2 * 60000)
  T.eq("the status says what to set on the module", Properties["Push Status"], FALLBACK)
  local before = reads(module)
  CBW.clock.run(9000)
  T.eq("and it polls at the module's rate", reads(module) - before, 3)
  CBW.clock.run(30 * 60000)
  T.eq("it tries once", { setupCalls(module) }, { 1, 1 })

  Properties["Push Port"] = "9200"
  OnPropertyChanged("Push Port")
  T.eq("a new Push Port tries again, once", { setupCalls(module) }, { 2, 2 })
  OnServerConnectionStatusChanged(LINK, 9200, "ONLINE")
  OnServerDataIn(LINK, connectionAndState(module), "192.0.2.10", "49152")
  T.eq("and a link after the fallback is taken", Properties["Push Status"], "Receiving changes from the module")
end

T.section("A module already sending elsewhere")
do
  CBW.fresh()
  CBW.server.reset()
  local module = CBW.Module.new("x410-e")
  module.form.gen1_remoteServicesEnabled = "1"
  CBW.load(IP)
  T.eq("ControlByWeb's cloud is left as it is", #module.submits, 0)
  T.eq("and the status says what to set", Properties["Push Status"], FALLBACK)

  module.form.gen1_rmtSrvHostName = "192.0.2.1"
  module.form.gen1_rmtSrvPort = "9100"
  Properties["Connection Mode"] = "Poll"
  OnPropertyChanged("Connection Mode")
  Properties["Connection Mode"] = "Push"
  OnPropertyChanged("Connection Mode")
  T.eq("one already sending to the driver is not written", #module.submits, 0)
  T.eq("and is waited for", Properties["Push Status"], WAITING)
  Properties["Connection Mode"] = "Poll"
  OnPropertyChanged("Connection Mode")
  T.eq("nor turned off in Poll mode, as the driver did not turn it on", #module.submits, 0)
end

T.section("The setup pages refuse")
do
  CBW.fresh()
  CBW.server.reset()
  local module = CBW.Module.new("x410-e")
  module.refuseSubmit = true
  CBW.load(IP)
  T.eq("a refused submit says what to set", Properties["Push Status"], FALLBACK)
  T.eq("and is not remembered as turned on", CBW_persisted(), nil)

  CBW.fresh()
  CBW.server.reset()
  module = CBW.Module.new("x410-e")
  module.noSetup = true
  CBW.load(IP)
  T.eq("a module without the setup page says what to set", Properties["Push Status"], FALLBACK)
  T.eq("and sends nothing", #module.submits, 0)
end

T.section("Setup values served as text")
do
  CBW.fresh()
  CBW.server.reset()
  local module = CBW.Module.new("x410-e")
  module.setupAsText = true
  CBW.load(IP)
  T.eq("are read as well", module.form.gen1_remoteServicesEnabled, "1")
end

T.section("A Push Address")
do
  local module = listening(pushMode({ ["IP Address"] = "192.0.2.10", ["Push Address"] = " 198.51.100.15 " }))
  T.eq("is what the module is set to send to", module.form.gen1_rmtSrvHostName, "198.51.100.15")
  Properties["Push Address"] = "198.51.100.16"
  OnPropertyChanged("Push Address")
  T.eq("a new one tries again", module.form.gen1_rmtSrvHostName, "198.51.100.16")
  CBW.clock.run(2 * 60000)
  T.eq(
    "and the fallback names it",
    Properties["Push Status"],
    "Polling; turn on Remote Services on the module: server 198.51.100.16, port 9100"
  )
end

--- The Remote Services fields a turn on changes, as the module has them.
--- @param module table
--- @return table
local function remoteServices(module)
  local f = module.form
  return {
    f.gen1_remoteServicesEnabled,
    f.gen1_rmtSrvHostName,
    f.gen1_rmtSrvPort,
    f.gen1_rmtSrvInterval,
    f.gen1_rmtSrvVersion,
    f.gen1_rmtSrvUseClientCert,
  }
end

--- What a new module has, with a 45 minute interval.
local ORIGINAL = { "0", "devices.controlbyweb.cloud", "8000", "45", "2", "1" }

--- A fresh item in Push mode whose module has a 45 minute interval, turned on by the driver.
--- @return table module
local function turnedOn()
  CBW.fresh()
  CBW.server.reset()
  local module = CBW.Module.new("x410-e")
  module.form.gen1_rmtSrvInterval = "45"
  CBW.load(IP)
  return module
end

--- @param mode string
local function setMode(mode)
  Properties["Connection Mode"] = mode
  OnPropertyChanged("Connection Mode")
end

T.section("Poll mode sets back only what the driver turned on")
do
  local module = turnedOn()
  T.eq("the driver turned it on", remoteServices(module), { "1", "192.0.2.1", "9100", "1", "1", "0" })
  setMode("Poll")
  T.eq("Poll sets all six back as they were", remoteServices(module), ORIGINAL)
  T.eq("and forgets them", CBW_persisted(), nil)

  module = turnedOn()
  Properties["Push Port"] = "9200"
  OnPropertyChanged("Push Port")
  T.eq("a new Push Port moves it", module.form.gen1_rmtSrvPort, "9200")
  setMode("Poll")
  T.eq("and Poll still sets back what the module had first", remoteServices(module), ORIGINAL)

  module = turnedOn()
  module.form.gen1_rmtSrvHostName = "203.0.113.5"
  setMode("Poll")
  T.eq("one the integrator set elsewhere since is left on", module.form.gen1_remoteServicesEnabled, "1")
  T.eq("and forgotten", CBW_persisted(), nil)

  module = turnedOn()
  CBW.reload("restart")
  CBW.load({ ["IP Address"] = "192.0.2.10" })
  T.eq("a start in Poll mode sets back what it turned on", remoteServices(module), ORIGINAL)
end

T.section("Removing the driver")
do
  local module = turnedOn()
  CBW.reload("update")
  CBW.load(IP)
  T.eq("an update leaves it on", module.form.gen1_remoteServicesEnabled, "1")
  OnDriverRemovedFromProject()
  T.eq("removing it sets back what it turned on", remoteServices(module), ORIGINAL)

  local submits = #module.submits
  OnDriverRemovedFromProject()
  T.eq("and nothing it did not", #module.submits, submits)
end

T.finish()
