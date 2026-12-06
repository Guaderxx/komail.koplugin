-- Self-contained protocol test for the IMAP reader. It replaces the socket
-- module, so it never opens a network connection.
dofile("setupkoenv.lua")
package.path = "/mnt/us/koreader/plugins/komail.koplugin/?.lua;" .. package.path

local responses = {
    "* OK mock ready\r\n",
    "A001 OK LOGIN completed\r\n",
    "A002 OK SELECT completed\r\n",
    "* SEARCH 10 11\r\n",
    "A003 OK SEARCH completed\r\n",
    "* 2 FETCH (UID 11 BODY[HEADER.FIELDS (FROM SUBJECT DATE)] {67}\r\n",
    "From: =?UTF-8?B?5byg5LiJ?= <a@qq.com>\r\nSubject: hi\r\nDate: today\r\n\r\n",
    ")\r\n",
    "A004 OK FETCH completed\r\n",
    "* 1 FETCH (UID 10 BODY[HEADER.FIELDS (FROM SUBJECT DATE)] {48}\r\n",
    "From: b@qq.com\r\nSubject: second\r\nDate: today\r\n\r\n",
    ")\r\n",
    "A005 OK FETCH completed\r\n",
    "A006 OK LOGOUT completed\r\n",
}
local buffer = table.concat(responses)

local fake_conn = {}
function fake_conn:settimeout() end
function fake_conn:connect() return true end
function fake_conn:send(data) return true end
function fake_conn:close() end
function fake_conn:receive(pattern)
    if pattern == "*l" then
        local line, rest = buffer:match("^(.-)\r\n(.*)$")
        if not line then return nil, "eof" end
        buffer = rest
        return line
    end
    local n = tonumber(pattern)
    if n and #buffer >= n then
        local data = buffer:sub(1, n)
        buffer = buffer:sub(n + 1)
        return data
    end
    return nil, "short"
end

package.loaded.socket = {
    tcp4 = function() return fake_conn end,
    tcp6 = nil,
    tcp = function() return fake_conn end,
}
local Imap = require("komail.imap")
local rows, err = Imap.list({
    host = "mock", port = 143, ssl = false, email = "u@qq.com", password = "p", folder = "INBOX",
}, 10)
assert(rows, err)
assert(#rows == 2, "expected 2 rows, got " .. tostring(#rows))
local Mime = require("komail.mime")
local one = Mime.parse(rows[1].raw)
local two = Mime.parse(rows[2].raw)
assert(one.subject == "hi", "bad first subject: " .. tostring(one.subject))
assert(two.subject == "second", "bad second subject: " .. tostring(two.subject))
print("mock_imap_ok rows=" .. #rows .. " subjects=" .. one.subject .. "," .. two.subject)
