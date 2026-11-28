--- Remote Services push from a 400 Series module: the driver listens on the Push Port, answers
--- each state page with ACK, reads the state at once, takes links only from the module at the IP
--- Address, and polls less often, but still polls, while the module pushes.
---
--- Run from the driver root:
---   make test
--- or:
---   ./test/run_test.sh test_controlbyweb_push.lua

local T = require("testlib")
local CBW = require("controlbyweb_fixtures")
local push = require("controlbyweb.push")

local IP = { ["IP Address"] = "192.0.2.10" }
local LINK = 7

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
  local long = string.rep("x", push.MAX_PENDING + 1)
  T.eq("too much without a page end is dropped", { push.pages(long) }, { 0, "" })
end

T.section("Telling the module's address")
do
  T.truthy("the same address", push.fromModule("192.0.2.10", "192.0.2.10"))
  T.truthy("with a port on the IP Address", push.fromModule("192.0.2.10", " 192.0.2.10:8080 "))
  T.truthy("an IPv4-mapped address", push.fromModule("::ffff:192.0.2.10", "192.0.2.10"))
  T.truthy("an IPv6 address in brackets", push.fromModule("fd00::1", "[FD00::1]:80"))
  T.falsy("another address", push.fromModule("192.0.2.11", "192.0.2.10"))
  T.falsy("no IP Address", push.fromModule("192.0.2.10", ""))
end

T.section("Listening on the Push Port")
do
  CBW.fresh()
  CBW.server.reset()
  CBW.Module.new("x410-e")
  CBW.load(IP)
  T.eq("it listens on 9100", CBW.server.ports, { 9100 })
  T.eq("starting", Properties["Push Status"], "Starting on port 9100")
  OnServerStatusChanged(9100, "ONLINE")
  T.eq("then waits for the module", Properties["Push Status"], "Waiting for the module on port 9100")
  OnServerStatusChanged(9100, "OFFLINE")
  T.eq("a port it can't take is said", Properties["Push Status"], "Port 9100 is not available")

  Properties["Push Port"] = "9200"
  OnPropertyChanged("Push Port")
  T.eq("a new port closes the old server first", CBW.server.ports, { 9100, "destroyed", 9200 })
  OnServerStatusChanged(9100, "OFFLINE")
  T.eq("the old port going offline says nothing", Properties["Push Status"], "Starting on port 9200")

  Properties["Push Port"] = "0"
  OnPropertyChanged("Push Port")
  T.eq("0 stops listening", CBW.server.ports, { 9100, "destroyed", 9200, "destroyed" })
  T.eq("and says so", Properties["Push Status"], "Off")
end

T.section("A state the module pushes")
do
  local module = listening()
  local before = reads(module)
  module.values.relay1 = "1"
  OnServerDataIn(LINK, connectionAndState(module), "192.0.2.10", "49152")
  T.eq("is answered ACK", CBW.server.sentTo(LINK), "ACK")
  T.eq("and the state is read at once, with units", reads(module) - before, 1)
  T.eq("which is shown", Variables["Relay 1 State"], "1")
  T.eq("the status says changes come in", Properties["Push Status"], "Receiving changes from the module")

  local page = module:stateXml()
  OnServerDataIn(LINK, page:sub(1, 40), "192.0.2.10", "49152")
  T.eq("half a page waits", CBW.server.sentTo(LINK), "ACK")
  OnServerDataIn(LINK, page:sub(41), "192.0.2.10", "49152")
  T.eq("its rest is answered", CBW.server.sentTo(LINK), "ACKACK")
  OnServerDataIn(LINK, page .. page, "192.0.2.10", "49152")
  T.eq("two pages at once are answered twice", CBW.server.sentTo(LINK), "ACKACKACKACK")
end

T.section("Polling while the module pushes")
do
  local module = listening()
  OnServerDataIn(LINK, connectionAndState(module), "192.0.2.10", "49152")
  local before = reads(module)
  CBW.clock.run(30000)
  T.eq("it still polls, every 30 s", reads(module) - before, 1)

  OnServerConnectionStatusChanged(LINK, 9100, "OFFLINE")
  T.eq("a closed link waits again", Properties["Push Status"], "Waiting for the module on port 9100")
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
  OnServerDataIn(LINK, connectionAndState(module), "192.0.2.10", "49152")
  T.eq("adds no read beside it", reads(module), before)
  module:release()
  T.eq("reads again once it is answered", reads(module), before + 1)
  T.eq("and shows the change", Variables["Relay 2 State"], "1")
end

T.section("A link from another address")
do
  local module = listening({ ["IP Address"] = "192.0.2.10", ["Log Mode"] = "Print" })
  local before = reads(module)
  local _, _, output = T.capture(function()
    OnServerDataIn(LINK, connectionAndState(module), "192.0.2.99", "49152")
    OnServerDataIn(LINK + 1, connectionAndState(module), "192.0.2.99", "49153")
  end)
  T.eq("is not answered", CBW.server.sentTo(LINK), "")
  T.truthy("is closed", CBW.server.closed[LINK])
  T.eq("reads nothing", reads(module), before)
  local _, warnings = output:gsub("Refusing a Remote Services link from 192.0.2.99", "")
  T.eq("is logged once", warnings, 1)
  T.eq("and leaves the status", Properties["Push Status"], "Waiting for the module on port 9100")
end

T.section("The module the IP Address names changes")
do
  local module = listening({ ["IP Address"] = "192.0.2.10:80" })
  OnServerDataIn(LINK, connectionAndState(module), "192.0.2.10", "49152")
  T.eq("a port on the IP Address still takes the module's link", CBW.server.sentTo(LINK), "ACK")

  Properties["Password"] = "secret"
  OnPropertyChanged("Password")
  T.falsy("a new password keeps the link", CBW.server.closed[LINK])
  T.eq("and its status", Properties["Push Status"], "Receiving changes from the module")

  Properties["IP Address"] = "192.0.2.20"
  OnPropertyChanged("IP Address")
  T.truthy("another module closes it", CBW.server.closed[LINK])
  T.eq("and waits again", Properties["Push Status"], "Waiting for the module on port 9100")
end

T.finish()
