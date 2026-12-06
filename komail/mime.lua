local mime = require("mime")
local Gbk = require("komail.gbk")

local M = {}

local function trim(s)
    return (s or ""):match("^%s*(.-)%s*$")
end

-- Unfold RFC 5322 headers: continuation lines start with space/tab.
function M.parseHeaders(header_text)
    local headers = {}
    local unfolded = (header_text or ""):gsub("\r\n[ \t]+", " "):gsub("\n[ \t]+", " ")
    for line in unfolded:gmatch("[^\r\n]+") do
        local name, value = line:match("^([^:]+):%s*(.*)$")
        if name then
            name = name:lower()
            if headers[name] == nil then
                headers[name] = value
            end
        end
    end
    return headers
end

local function splitMessage(raw)
    local pos = raw:find("\r\n\r\n", 1, true)
    if pos then
        return raw:sub(1, pos - 1), raw:sub(pos + 4)
    end
    pos = raw:find("\n\n", 1, true)
    if pos then
        return raw:sub(1, pos - 1), raw:sub(pos + 2)
    end
    return raw, ""
end

local function decodeQuotedPrintable(text)
    text = text:gsub("=\r\n", ""):gsub("=\n", "")
    return (text:gsub("=(%x%x)", function(hex)
        return string.char(tonumber(hex, 16))
    end))
end

local function decodeBase64(text)
    text = text:gsub("%s+", "")
    local ok, decoded = pcall(mime.unb64, text)
    if ok and decoded then
        return decoded
    end
    return text
end

local function decodeTransfer(body, encoding)
    encoding = (encoding or ""):lower():match("^%s*(.-)%s*$")
    if encoding == "base64" then
        return decodeBase64(body)
    elseif encoding == "quoted-printable" then
        return decodeQuotedPrintable(body)
    end
    return body
end

local function is_utf8(data)
    local i = 1
    local n = #data
    while i <= n do
        local c = data:byte(i)
        if c < 0x80 then
            i = i + 1
        elseif c >= 0xC2 and c <= 0xDF then
            if i + 1 > n or data:byte(i + 1) < 0x80 or data:byte(i + 1) > 0xBF then return false end
            i = i + 2
        elseif c >= 0xE0 and c <= 0xEF then
            if i + 2 > n then return false end
            local b2, b3 = data:byte(i + 1), data:byte(i + 2)
            if b2 < 0x80 or b2 > 0xBF or b3 < 0x80 or b3 > 0xBF then return false end
            i = i + 3
        elseif c >= 0xF0 and c <= 0xF4 then
            if i + 3 > n then return false end
            for j = 1, 3 do
                local b = data:byte(i + j)
                if b < 0x80 or b > 0xBF then return false end
            end
            i = i + 4
        else
            return false
        end
    end
    return true
end

local CHARSET_ALIASES = {
    ["gb2312"] = "GB18030",
    ["gbk"] = "GB18030",
    ["gb18030"] = "GB18030",
    ["x-gbk"] = "GB18030",
    ["cp936"] = "GB18030",
    ["big5"] = "BIG5",
    ["big5-hkscs"] = "BIG5",
    ["iso-8859-1"] = "ISO-8859-1",
    ["latin1"] = "ISO-8859-1",
    ["windows-1252"] = "WINDOWS-1252",
}

-- QQ Mail often stores Chinese bodies as GBK/GB2312 while the MIME charset
-- says so. The Kindle's iconv binary cannot load its GBK conversion modules,
-- so use a generated GBK/GB18030 two-byte mapping table instead.
local function to_utf8(data, charset)
    if type(data) ~= "string" or data == "" then return data end
    charset = (charset or ""):lower():gsub("^%s+", ""):gsub("%s+$", ""):gsub("[\"']", "")
    if charset == "" then
        if is_utf8(data) then return data end
        return Gbk.decode(data)
    end
    if charset == "utf-8" or charset == "utf8" or charset == "us-ascii" or charset == "ascii" then
        return data
    end
    local from = CHARSET_ALIASES[charset]
    if from == "GB18030" then
        return Gbk.decode(data)
    end
    return data
end

function M.decodeWords(value)
    if type(value) ~= "string" then return value end
    value = value:gsub("(%?=)%s+(=%?)", "%1%2")
    return (value:gsub("=%?([^%?]+)%?([bBqQ])%?([^%?]+)%?=", function(charset, enc, data)
        if enc:lower() == "q" then
            data = data:gsub("_", " ")
            data = data:gsub("=(%x%x)", function(hex)
                return string.char(tonumber(hex, 16))
            end)
            return to_utf8(data, charset)
        end
        local ok, decoded = pcall(mime.unb64, data)
        if ok and decoded then return to_utf8(decoded, charset) end
        return data
    end))
end

local function parseContentType(value)
    value = value or ""
    local ctype, rest = value:match("^%s*([^;]+)(.*)$")
    local params = {}
    for key, val in (rest or ""):gmatch(";%s*([^=;]+)%s*=%s*\"?([^\";]+)\"?") do
        params[key:lower()] = val
    end
    return (ctype or "text/plain"):lower(), params
end

local function decodeText(body, headers, ctype)
    local decoded = decodeTransfer(body, headers["content-transfer-encoding"])
    local charset = (headers["content-type"] or ""):match("[Cc]harset%s*=%s*[\"']?([%w_.-]+)")
    if not charset and ctype == "text/html" then
        charset = decoded:match("[Cc]harset%s*=%s*[\"']?([%w_.-]+)")
    end
    return to_utf8(decoded, charset)
end

local function htmlToText(html)
    -- Lua patterns have no inline /i or /s flags; spell out the common cases.
    html = html:gsub("<[Ss][Cc][Rr][Ii][Pp][Tt][^>]*>.-</[Ss][Cc][Rr][Ii][Pp][Tt]>", " ")
    html = html:gsub("<[Ss][Tt][Yy][Ll][Ee][^>]*>.-</[Ss][Tt][Yy][Ll][Ee]>", " ")
    html = html:gsub("<[Bb][Rr]%s*/?>", "\n")
    html = html:gsub("</[Pp]>", "\n")
    html = html:gsub("</[Dd][Ii][Vv]>", "\n")
    html = html:gsub("</[Ll][Ii]>", "\n")
    html = html:gsub("</[Tt][Rr]>", "\n")
    html = html:gsub("<[Ll][Ii][^>]*>", "• ")
    html = html:gsub("<[^>]+>", " ")
    html = html:gsub("&nbsp;", " ")
    html = html:gsub("&amp;", "&")
    html = html:gsub("&lt;", "<")
    html = html:gsub("&gt;", ">")
    html = html:gsub("&quot;", "\"")
    html = html:gsub("&#39;", "'")
    html = html:gsub("&#(%d+);", function(n)
        return string.char(tonumber(n, 10) % 256)
    end)
    html = html:gsub("&#x(%x+);", function(n)
        return string.char(tonumber(n, 16) % 256)
    end)
    html = html:gsub("[ \t]+", " ")
    html = html:gsub(" *\n *", "\n")
    html = html:gsub("\n\n\n+", "\n\n")
    return trim(html)
end

local function multipartText(body, boundary)
    if not boundary or boundary == "" then return nil end
    local delimiter = "--" .. boundary
    local pieces = {}
    local pos = body:find(delimiter, 1, true)
    while pos do
        local after = body:find("\r\n", pos + #delimiter, true)
        if not after then break end
        local next_pos = body:find(delimiter, after + 2, true)
        local chunk = next_pos and body:sub(after + 2, next_pos - 1) or body:sub(after + 2)
        local closing = body:sub(pos + #delimiter, pos + #delimiter + 1) == "--"
        if not closing and #chunk > 0 then
            pieces[#pieces + 1] = chunk
        end
        if closing or not next_pos then break end
        pos = next_pos
    end
    if #pieces == 0 then return nil end

    local plain, html
    for _, chunk in ipairs(pieces) do
        local part_headers_text, part_body = splitMessage(chunk)
        local part_headers = M.parseHeaders(part_headers_text)
        local ctype, params = parseContentType(part_headers["content-type"])
        local subtype = ctype:match("^([^/]+)/")
        if subtype == "multipart" then
            local nested = multipartText(part_body, params.boundary)
            if nested and nested ~= "" then
                plain = plain or nested
            end
        elseif ctype == "text/plain" then
            local decoded = decodeText(part_body, part_headers, ctype)
            if plain == nil or #decoded > #plain then plain = decoded end
        elseif ctype == "text/html" then
            local decoded = decodeText(part_body, part_headers, ctype)
            html = html or decoded
        end
    end
    if plain and trim(plain) ~= "" then return plain end
    if html then return htmlToText(html) end
    return nil
end

function M.parse(raw)
    local header_text, body = splitMessage(raw or "")
    local headers = M.parseHeaders(header_text)
    local ctype, params = parseContentType(headers["content-type"])
    local subtype = ctype:match("^([^/]+)/")
    local text
    if subtype == "multipart" then
        text = multipartText(body, params.boundary)
    elseif ctype == "text/html" then
        text = htmlToText(decodeText(body, headers, ctype))
    else
        text = decodeText(body, headers, ctype)
    end
    text = trim(text or "")
    if text == "" then text = "（无正文）" end
    return {
        subject = M.decodeWords(headers.subject or "（无主题）"),
        from = M.decodeWords(headers.from or ""),
        date = headers.date or "",
        body = text,
    }
end

local function splitMultipart(body, boundary)
    if not boundary or boundary == "" then return {} end
    local delimiter = "--" .. boundary
    local pieces = {}
    local pos = body:find(delimiter, 1, true)
    while pos do
        local after = body:find("\r\n", pos + #delimiter, true)
        if not after then break end
        local next_pos = body:find(delimiter, after + 2, true)
        local chunk = next_pos and body:sub(after + 2, next_pos - 1) or body:sub(after + 2)
        local closing = body:sub(pos + #delimiter, pos + #delimiter + 1) == "--"
        if not closing and #chunk > 0 then
            pieces[#pieces + 1] = chunk
        end
        if closing or not next_pos then break end
        pos = next_pos
    end
    return pieces
end

local function walkRich(headers, body, acc)
    local ctype, params = parseContentType(headers["content-type"])
    local subtype = ctype:match("^([^/]+)/")
    if subtype == "multipart" then
        for _, chunk in ipairs(splitMultipart(body, params.boundary)) do
            local part_headers_text, part_body = splitMessage(chunk)
            walkRich(M.parseHeaders(part_headers_text), part_body, acc)
        end
    else
        local decoded = decodeTransfer(body, headers["content-transfer-encoding"])
        if ctype == "text/plain" then
            local text = decodeText(body, headers, ctype)
            if acc.plain == nil or #text > #acc.plain then acc.plain = text end
        elseif ctype == "text/html" then
            local text = decodeText(body, headers, ctype)
            if acc.html == nil or #text > #acc.html then acc.html = text end
        elseif ctype:match("^image/") then
            local cid = (headers["content-id"] or ""):gsub("^%s*<", ""):gsub(">%s*$", "")
            acc.images[#acc.images + 1] = {
                content_type = ctype,
                cid = cid,
                filename = headers["content-disposition"] and headers["content-disposition"]:match("filename=\"?([^\";]+)\"?") or nil,
                data = decoded,
            }
        end
    end
end

-- Rich version: keeps the HTML tree and inline MIME images so the UI can
-- render the message instead of showing image URLs as plain text.
function M.parseRich(raw)
    local header_text, body = splitMessage(raw or "")
    local headers = M.parseHeaders(header_text)
    local acc = { images = {} }
    walkRich(headers, body, acc)

    local text = acc.plain
    if not text or trim(text) == "" then
        text = acc.html and htmlToText(acc.html) or ""
    end
    text = trim(text)
    if text == "" then text = "（无正文）" end

    return {
        subject = M.decodeWords(headers.subject or "（无主题）"),
        from = M.decodeWords(headers.from or ""),
        date = headers.date or "",
        text = text,
        html = acc.html,
        images = acc.images,
    }
end

return M
