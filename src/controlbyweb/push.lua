-- What a module's Remote Services link sends: a connection string, then its state.xml, again at
-- each connection interval and on a "send device state" task. The module closes the link unless
-- the server answers "ACK" within 10 seconds.

require("lib.utils")

local M = {}

--- What a link may hold that is not yet a whole state page. A link that sends more without
--- finishing one is not a module: what it sent is dropped.
M.MAX_PENDING = 16 * 1024

--- The end of a state page.
local PAGE_END = "</datavalues>"

--- Counts the whole state pages in what a link has sent, and returns what follows the last.
--- @param buffer string
--- @return integer pages
--- @return string rest
function M.pages(buffer)
  local pages = 0
  local after = 1
  while true do
    local _, last = buffer:find(PAGE_END, after, true)
    if last == nil then
      break
    end
    pages = pages + 1
    after = last + 1
  end
  local rest = buffer:sub(after)
  if #rest > M.MAX_PENDING then
    rest = ""
  end
  return pages, rest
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

--- Whether a link came from the module the IP Address names.
--- @param clientAddress string? The address the link came from.
--- @param moduleAddress string? The IP Address property.
--- @return boolean
function M.fromModule(clientAddress, moduleAddress)
  local module = normalized(moduleAddress)
  return module ~= "" and normalized(clientAddress) == module
end

return M
