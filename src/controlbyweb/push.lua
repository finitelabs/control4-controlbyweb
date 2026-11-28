-- What a module's Remote Services link sends: a connection string, then its state.xml, again at
-- each connection interval and on a "send device state" task. The module closes the link unless
-- the server answers "ACK" within 10 seconds.

require("lib.utils")

local M = {}

--- What a link may hold that is not yet a whole state page. A link that sends more without
--- finishing one is not a module: what it sent is dropped.
M.MAX_PENDING = 16 * 1024

--- The start and end of a state page.
local PAGE_START = "<datavalues>"
local PAGE_END = "</datavalues>"

--- Counts the whole state pages in what a link has sent, and returns what may begin the next:
--- an unfinished page, or the last few characters, which may be a page start cut in two.
--- @param buffer string
--- @return integer pages
--- @return string rest
function M.pages(buffer)
  local pages, at = 0, 1
  while true do
    local first = buffer:find(PAGE_START, at, true)
    if first == nil then
      return pages, buffer:sub(math.max(at, #buffer - #PAGE_START + 2))
    end
    local _, last = buffer:find(PAGE_END, first, true)
    if last == nil then
      local rest = buffer:sub(first)
      return pages, #rest > M.MAX_PENDING and "" or rest
    end
    pages = pages + 1
    at = last + 1
  end
end

--- An address as the controller and the IP Address property give it, for comparing: no
--- surrounding spaces, port, brackets or IPv4-mapped IPv6 prefix, lowercase.
--- @param address string?
--- @return string
local function normalized(address)
  local text = tostring(address or ""):gsub("^%s+", ""):gsub("%s+$", ""):lower()
  text = text:match("^%[(.-)%]:?%d*$") or text:match("^([^:]+):%d+$") or text
  return (text:gsub("^::ffff:", ""))
end

--- Whether the IP Address is a numeric address, which a link's address can be told against.
--- @param moduleAddress string? The IP Address property.
--- @return boolean
function M.isNumeric(moduleAddress)
  local module = normalized(moduleAddress)
  return module:match("^%d+%.%d+%.%d+%.%d+$") ~= nil
    or (module:find(":", 1, true) ~= nil and module:match("^[%x:%.]+$") ~= nil)
end

--- Whether a link came from the module the IP Address names.
--- @param clientAddress string? The address the link came from.
--- @param moduleAddress string? The IP Address property.
--- @return boolean
function M.fromModule(clientAddress, moduleAddress)
  local module = normalized(moduleAddress)
  return module ~= "" and normalized(clientAddress) == module
end

return M
