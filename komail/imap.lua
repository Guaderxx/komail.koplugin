local socket = require("socket")
local mime = require("mime")

local Imap = {}

local tag_counter = 0

local function next_tag()
    tag_counter = tag_counter + 1
    return string.format("A%03d", tag_counter)
end

local function quote(value)
    return '"' .. tostring(value or ""):gsub('[\\"]', "\\%0") .. '"'
end

local function receive_exact(conn, size)
    local parts = {}
    local remaining = size
    while remaining > 0 do
        local chunk, err, partial = conn:receive(remaining)
        if not chunk then
            if partial and #partial > 0 then
                parts[#parts + 1] = partial
                remaining = remaining - #partial
            else
                return nil, err or "connection closed"
            end
        else
            parts[#parts + 1] = chunk
            remaining = remaining - #chunk
        end
    end
    return table.concat(parts)
end

-- Sends a command and consumes through its tagged response.
-- Literals are read and spliced into the untagged line; this is only used by
-- commands whose literals are small (SEARCH/SELECT/STORE). FETCH has its own
-- literal reader below.
local function command(conn, text)
    local tag = next_tag()
    local ok, err = conn:send(tag .. " " .. text .. "\r\n")
    if not ok then return nil, err or "send failed", {} end

    local untagged = {}
    while true do
        local line
        line, err = conn:receive("*l")
        if not line then return nil, err or "connection closed", untagged end

        local status = line:match("^" .. tag .. " (%a+)")
        if status then
            return status:upper() == "OK", line, untagged
        end

        local size = tonumber(line:match("{(%d+)}$"))
        if size then
            local data
            data, err = receive_exact(conn, size)
            if not data then return nil, err or "literal read failed", untagged end
            -- The rest of the response line follows the literal directly (no
            -- extra CRLF); the next receive("*l") reads it.
            line = line:gsub("{%d+}$", "") .. data
        end
        untagged[#untagged + 1] = line
    end
end

local function open_tcp(host, port)
    local errors = {}
    for _, family in ipairs({ { "tcp4", "IPv4" }, { "tcp6", "IPv6" } }) do
        local create = socket[family[1]]
        local conn = create and create()
        if conn then
            conn:settimeout(20)
            local ok, err = conn:connect(host, port)
            if ok then return conn end
            conn:close()
            errors[#errors + 1] = family[2] .. ": " .. tostring(err)
        end
    end
    if #errors == 0 then
        local conn = socket.tcp()
        conn:settimeout(20)
        local ok, err = conn:connect(host, port)
        if ok then return conn end
        conn:close()
        return nil, tostring(err)
    end
    return nil, table.concat(errors, "; ")
end

function Imap.connect(account)
    local conn, err = open_tcp(account.host, account.port)
    if not conn then return nil, err end
    conn:settimeout(30)

    if account.ssl ~= false then
        local ok_ssl, ssl = pcall(require, "ssl")
        if not ok_ssl then
            conn:close()
            return nil, "SSL module unavailable"
        end
        local wrapped, wrap_err = ssl.wrap(conn, {
            mode = "client",
            protocol = "tlsv1_2",
            verify = "none",
        })
        if not wrapped then
            conn:close()
            return nil, "SSL setup failed: " .. tostring(wrap_err)
        end
        conn = wrapped
        if conn.sni then pcall(conn.sni, conn, account.host) end
        conn:settimeout(30)
        local hs_ok, hs_err = conn:dohandshake()
        if not hs_ok then
            conn:close()
            return nil, "SSL handshake failed: " .. tostring(hs_err)
        end
    end

    local greeting, greeting_err = conn:receive("*l")
    if not greeting then
        conn:close()
        return nil, "No IMAP greeting: " .. tostring(greeting_err)
    end
    if not (greeting:match("^%* OK") or greeting:match("^%* PREAUTH")) then
        conn:close()
        return nil, "IMAP server rejected connection: " .. greeting
    end
    return conn
end

function Imap.login(conn, account)
    local ok, status = command(conn, "LOGIN " .. quote(account.email) .. " " .. quote(account.password))
    if ok then return true end
    local reason = status and status:match("^%S+ %a+ (.+)$") or status
    return false, reason or "LOGIN failed"
end

function Imap.select(conn, folder)
    local ok, status = command(conn, "SELECT " .. quote(folder or "INBOX"))
    if ok then return true end
    local reason = status and status:match("^%S+ %a+ (.+)$") or status
    return false, reason or "SELECT failed"
end

function Imap.search_all(conn)
    return Imap.search_query(conn, "ALL")
end

function Imap.search_query(conn, criteria)
    local ok, status, untagged = command(conn, "UID SEARCH " .. criteria)
    if not ok then return nil, status end
    local ids = {}
    for _, line in ipairs(untagged or {}) do
        local list = line:match("^%* [Ss][Ee][Aa][Rr][Cc][Hh](.*)$")
        if list then
            for id in list:gmatch("%d+") do ids[#ids + 1] = id end
        end
    end
    return ids
end

function Imap.sort_uids(conn, key)
    local ok, status, untagged = command(conn, "UID SORT (" .. key .. ") UTF-8 ALL")
    if not ok then return nil, status end
    local ids = {}
    for _, line in ipairs(untagged or {}) do
        local list = line:match("^%* [Ss][Oo][Rr][Tt](.*)$")
        if list then
            for id in list:gmatch("%d+") do ids[#ids + 1] = id end
        end
    end
    return ids
end

function Imap.status(conn, folder)
    folder = folder or "INBOX"
    local escaped = folder:gsub("\\", "\\\\"):gsub('"', '\\"')
    local ok, status, untagged = command(conn, 'STATUS "' .. escaped .. '" (MESSAGES UIDNEXT UIDVALIDITY)')
    if not ok then return nil, status end
    local result = {}
    for _, line in ipairs(untagged or {}) do
        local body = line:match("^%* [Ss][Tt][Aa][Tt][Uu][Ss] .- %((.*)%)$")
        if body then
            for key, value in body:gmatch("(%a+)%s+(%d+)") do
                result[key:lower()] = tonumber(value)
            end
        end
    end
    return result
end

-- Folder names are returned as IMAP modified-UTF-7; that is fine for
-- diagnostic use and for selecting an ASCII folder such as INBOX.
function Imap.list_folders(conn)
    local ok, status, untagged = command(conn, 'LIST "" "*"')
    if not ok then return nil, status end
    local folders = {}
    for _, line in ipairs(untagged or {}) do
        local mailbox = line:match("^%* LIST %b()%s+%S+%s+(.+)$")
        if mailbox then
            mailbox = mailbox:match('^"(.*)"$') or mailbox
            folders[#folders + 1] = mailbox
        end
    end
    return folders
end

function Imap.list_folders_detail(conn)
    local ok, status, untagged = command(conn, 'LIST "" "*"')
    if not ok then return nil, status end
    local folders = {}
    for _, line in ipairs(untagged or {}) do
        local mailbox = line:match("^%* LIST %b()%s+%S+%s+(.+)$")
        local attrs = line:match("^%* LIST %(([^)]*)%)")
        if mailbox then
            mailbox = mailbox:match('^"(.*)"$') or mailbox
            folders[#folders + 1] = {
                name = mailbox,
                flags = (attrs or ""):lower(),
            }
        end
    end
    return folders
end

function Imap.capability(conn)
    local ok, status, untagged = command(conn, "CAPABILITY")
    if not ok then return nil, status end
    local caps = {}
    for _, line in ipairs(untagged or {}) do
        for cap in line:gmatch("%S+") do
            if cap ~= "*" and cap:upper() ~= "CAPABILITY" then
                caps[#caps + 1] = cap:upper()
            end
        end
    end
    return caps
end

local function utf16be_to_utf8(data)
    local out = {}
    local i = 1
    while i + 1 <= #data do
        local cp = data:byte(i) * 256 + data:byte(i + 1)
        i = i + 2
        if cp >= 0xD800 and cp <= 0xDBFF and i + 1 <= #data then
            local low = data:byte(i) * 256 + data:byte(i + 1)
            if low >= 0xDC00 and low <= 0xDFFF then
                cp = 0x10000 + (cp - 0xD800) * 0x400 + (low - 0xDC00)
                i = i + 2
            end
        end
        if cp < 0x80 then
            out[#out + 1] = string.char(cp)
        elseif cp < 0x800 then
            out[#out + 1] = string.char(
                0xC0 + math.floor(cp / 0x40),
                0x80 + cp % 0x40)
        elseif cp < 0x10000 then
            out[#out + 1] = string.char(
                0xE0 + math.floor(cp / 0x1000),
                0x80 + math.floor(cp / 0x40) % 0x40,
                0x80 + cp % 0x40)
        else
            out[#out + 1] = string.char(
                0xF0 + math.floor(cp / 0x40000),
                0x80 + math.floor(cp / 0x1000) % 0x40,
                0x80 + math.floor(cp / 0x40) % 0x40,
                0x80 + cp % 0x40)
        end
    end
    return table.concat(out)
end

-- Decode IMAP modified UTF-7 for display; the raw name is still used in SELECT.
function Imap.decode_folder_name(name)
    if type(name) ~= "string" then return name end
    return (name:gsub("&([^-]*)-", function(part)
        if part == "" then return "&" end
        local b64 = part:gsub(",", "/")
        local pad = (4 - #b64 % 4) % 4
        local ok, decoded = pcall(mime.unb64, b64 .. string.rep("=", pad))
        if ok and decoded then return utf16be_to_utf8(decoded) end
        return "&" .. part .. "-"
    end))
end

-- Reads the first literal of a UID FETCH response. BODY.PEEK[] returns the
-- message source; BODY.PEEK[HEADER.FIELDS (...)] returns a header block.
local function fetch_literal(conn, uid, spec)
    local tag = next_tag()
    local sent, send_err = conn:send(tag .. " UID FETCH " .. uid .. " (" .. spec .. ")\r\n")
    if not sent then return nil, send_err or "send failed" end

    local line
    local size
    local internal_date
    while true do
        local err
        line, err = conn:receive("*l")
        if not line then return nil, err or "connection closed" end
        if line:match("^" .. tag .. " ") then
            return nil, "server returned no body: " .. line
        end
        internal_date = internal_date or line:match('INTERNALDATE%s+"([^"]+)"')
        size = tonumber(line:match("{(%d+)}$"))
        if size then break end
    end

    local data
    local read_err
    data, read_err = receive_exact(conn, size)
    if not data then return nil, read_err or "fetch read failed" end
    -- The rest of the response line (usually ")") follows the literal
    -- immediately; there is no extra CRLF to consume here.

    -- Consume the remainder of the FETCH response up to the tagged line.
    while true do
        local rest, err = conn:receive("*l")
        if not rest then return nil, err or "connection closed" end
        if rest:match("^" .. tag .. " ") then break end
    end
    return data, internal_date
end

function Imap.fetch_headers(conn, uid)
    return fetch_literal(conn, uid, "INTERNALDATE BODY.PEEK[HEADER.FIELDS (FROM SUBJECT DATE)]")
end

-- Fetch several header blocks in one command. The inbox refresh used to do
-- one round trip per message, which dominated the 10-second startup time.
function Imap.fetch_headers_batch(conn, uids)
    local result = {}
    local pos = 1
    while pos <= #uids do
        local chunk = {}
        for i = pos, math.min(pos + 19, #uids) do chunk[#chunk + 1] = uids[i] end
        pos = pos + 20
        local tag = next_tag()
        local sent = conn:send(tag .. " UID FETCH " .. table.concat(chunk, ",")
            .. " (INTERNALDATE BODY.PEEK[HEADER.FIELDS (FROM SUBJECT DATE)])\r\n")
        if sent then
            while true do
                local line, err = conn:receive("*l")
                if not line then break end
                if line:match("^" .. tag .. " ") then break end
                local uid = line:match("[Uu][Ii][Dd]%s+(%d+)")
                local internal = line:match('INTERNALDATE%s+"([^"]+)"')
                local size = tonumber(line:match("{(%d+)}$"))
                if size and uid then
                    local data, read_err = receive_exact(conn, size)
                    if not data then break end
                    result[uid] = { raw = data, internal_date = internal }
                end
            end
        end
    end
    return result
end

function Imap.fetch_body(conn, uid)
    return fetch_literal(conn, uid, "BODY.PEEK[]")
end

function Imap.uid_exists(conn, uid)
    local ids, err = Imap.search_query(conn, "UID " .. uid)
    if not ids then return nil, err end
    return #ids > 0
end

function Imap.delete(conn, uid)
    local ok, status = command(conn, "UID STORE " .. uid .. " +FLAGS.SILENT (\\Deleted)")
    if not ok then
        return false, status and status:match("^%S+ %a+ (.+)$") or status
    end

    -- QQ advertises UIDPLUS. UID EXPUNGE is safer than a global EXPUNGE and is
    -- required here because QQ sometimes answers MOVE/COPY success while
    -- leaving the source message visible in the source folder.
    local exp_ok, exp_status = command(conn, "UID EXPUNGE " .. uid)
    if not exp_ok then
        exp_ok, exp_status = command(conn, "EXPUNGE")
    end
    if not exp_ok then
        return false, exp_status and exp_status:match("^%S+ %a+ (.+)$") or exp_status
    end

    local exists, exists_err = Imap.uid_exists(conn, uid)
    if exists == nil then return false, exists_err end
    if exists then
        -- Retry without SILENT so the server is forced to report the flag
        -- update, then expunge that UID again.
        command(conn, "UID STORE " .. uid .. " +FLAGS (\\Deleted)")
        command(conn, "UID EXPUNGE " .. uid)
        exists, exists_err = Imap.uid_exists(conn, uid)
        if exists == nil then return false, exists_err end
        if exists then
            return false, "源邮件仍留在原文件夹"
        end
    end
    return true
end

function Imap.logout(conn)
    if not conn then return end
    local tag = next_tag()
    pcall(function() conn:send(tag .. " LOGOUT\r\n") end)
    pcall(function()
        conn:settimeout(3)
        conn:receive("*l")
    end)
    pcall(function() conn:close() end)
end

-- High-level helpers: one connection per operation. Fine for a 20-message inbox.
local function with_connection(account, fn, folder)
    local conn, err = Imap.connect(account)
    if not conn then return nil, err end

    local ok, account_ok, account_err = pcall(function()
        local logged, login_err = Imap.login(conn, account)
        if not logged then return false, login_err end
        local selected, select_err = Imap.select(conn, folder or account.folder or "INBOX")
        if not selected then return false, select_err end
        return true
    end)
    if not ok then
        Imap.logout(conn)
        return nil, tostring(account_ok)
    end
    if not account_ok then
        Imap.logout(conn)
        return nil, account_err
    end

    local call_ok, result, result_err = pcall(fn, conn)
    Imap.logout(conn)
    if not call_ok then return nil, tostring(result) end
    if result == nil then return nil, result_err or "IMAP operation failed" end
    return result
end

local parse_internal_date

local function date_days_ago(days)
    return os.date("!%d-%b-%Y", os.time() - days * 86400)
end

-- QQ does not sort UIDs chronologically: a December 2026 message can have a
-- lower UID than a 2021 message. Ask the server for INTERNALDATE windows
-- instead, then sort the fetched rows locally.
local function recent_uids(conn, limit)
    local last
    for _window_index, days in ipairs({30, 365, 365 * 5}) do
        local ids, err = Imap.search_query(conn, "SINCE " .. date_days_ago(days))
        if ids then
            last = ids
            if #ids >= limit then return ids end
        else
            return nil, err
        end
    end
    if last and #last > 0 then return last end

    local ids, err = Imap.search_all(conn)
    if not ids then return nil, err end
    table.sort(ids, function(a, b)
        return (tonumber(a) or 0) < (tonumber(b) or 0)
    end)
    local first = math.max(1, #ids - limit + 1)
    local result = {}
    for i = #ids, first, -1 do result[#result + 1] = ids[i] end
    return result
end

local function sort_rows_by_received(rows)
    table.sort(rows, function(a, b)
        local ad = parse_internal_date(a.internal_date)
        local bd = parse_internal_date(b.internal_date)
        if ad ~= bd then return ad > bd end
        return (tonumber(a.uid) or 0) > (tonumber(b.uid) or 0)
    end)
end

function Imap.list(account, limit)
    limit = math.max(1, math.min(tonumber(limit) or 20, 100))
    return with_connection(account, function(conn)
        local ids, err = recent_uids(conn, limit)
        if not ids then return nil, err end
        if #ids == 0 then return {} end

        local rows = {}
        local batch = Imap.fetch_headers_batch(conn, ids)
        for _id_index, uid in ipairs(ids) do
            local item = batch[uid] or {}
            local raw, internal = item.raw, item.internal_date
            if not raw then
                raw, internal = Imap.fetch_headers(conn, uid)
            end
            if not raw then return nil, internal end
            rows[#rows + 1] = {
                uid = uid,
                raw = raw,
                folder = account.folder,
                internal_date = internal,
            }
        end
        sort_rows_by_received(rows)
        local result = {}
        for i = 1, math.min(limit, #rows) do result[#result + 1] = rows[i] end
        return result
    end, account.folder)
end

local MONTHS = {
    Jan = 1, Feb = 2, Mar = 3, Apr = 4, May = 5, Jun = 6,
    Jul = 7, Aug = 8, Sep = 9, Oct = 10, Nov = 11, Dec = 12,
}

local function parse_date(raw)
    local date = raw and raw:match("[Dd][Aa][Tt][Ee]:%s*([^\r\n]+)")
    if not date then return 0 end
    date = date:gsub("%s*%b()", "")
    local day, month, year, hour, minute, second, offset =
        date:match("(%d+)%s+(%a+)%s+(%d+)%s+(%d+):(%d+):(%d+)%s+([%+%-]%d%d%d%d)")
    if not day then return 0 end
    local month_num = MONTHS[month]
    if not month_num then return 0 end
    local t = os.time{
        year = tonumber(year),
        month = month_num,
        day = tonumber(day),
        hour = tonumber(hour),
        min = tonumber(minute),
        sec = tonumber(second),
    }
    if not t then return 0 end
    local sign = offset:sub(1, 1) == "-" and -1 or 1
    local offset_seconds = sign * (tonumber(offset:sub(2, 3)) * 3600 + tonumber(offset:sub(4, 5)) * 60)
    return t - offset_seconds
end

function parse_internal_date(value)
    if not value then return 0 end
    local day, month, year, hour, minute, second, offset =
        value:match("(%d+)%-(%a+)%-(%d+)%s+(%d+):(%d+):(%d+)%s+([%+%-]%d%d%d%d)")
    if not day then return 0 end
    local month_num = MONTHS[month]
    if not month_num then return 0 end
    local t = os.time{
        year = tonumber(year),
        month = month_num,
        day = tonumber(day),
        hour = tonumber(hour),
        min = tonumber(minute),
        sec = tonumber(second),
    }
    if not t then return 0 end
    local sign = offset:sub(1, 1) == "-" and -1 or 1
    local offset_seconds = sign * (tonumber(offset:sub(2, 3)) * 3600 + tonumber(offset:sub(4, 5)) * 60)
    return t - offset_seconds
end

-- Cross-folder newest view: INBOX + user folders, excluding system
-- Sent/Drafts/Deleted/Junk. Each folder contributes its newest few messages;
-- rows are then ordered by IMAP INTERNALDATE (when the server received the
-- message), falling back to the Date header. UIDs are only meaningful inside
-- one folder.
function Imap.list_all(account, limit)
    return with_connection(account, function(conn)
        local folders, err = Imap.list_folders(conn)
        if not folders then return nil, err end

        local skip = {
            ["Sent Messages"] = true,
            ["Drafts"] = true,
            ["Deleted Messages"] = true,
            ["Junk"] = true,
            ["Trash"] = true,
        }
        local per_folder = math.max(3, math.min(10, math.ceil((tonumber(limit) or 20) / 4)))
        local rows = {}
        for _folder_index, folder in ipairs(folders) do
            if not skip[folder] and Imap.select(conn, folder) then
                local ids = recent_uids(conn, per_folder)
                if ids then
                    local batch = Imap.fetch_headers_batch(conn, ids)
                    for _id_index, uid in ipairs(ids) do
                        local item = batch[uid] or {}
                        local raw, internal = item.raw, item.internal_date
                        if not raw then
                            raw, internal = Imap.fetch_headers(conn, uid)
                        end
                        if raw then
                            local epoch = parse_internal_date(internal)
                            if epoch == 0 then epoch = parse_date(raw) end
                            rows[#rows + 1] = {
                                uid = uid,
                                raw = raw,
                                folder = folder,
                                internal_date = internal,
                                date_epoch = epoch,
                            }
                        else
                            return nil, internal or "fetch failed"
                        end
                    end
                end
            end
        end

        table.sort(rows, function(a, b)
            if a.date_epoch ~= b.date_epoch then return a.date_epoch > b.date_epoch end
            return (tonumber(a.uid) or 0) > (tonumber(b.uid) or 0)
        end)
        local result = {}
        for i = 1, math.min(tonumber(limit) or 20, #rows) do
            result[#result + 1] = rows[i]
        end
        return result
    end, "INBOX")
end

function Imap.body(account, uid, folder)
    return with_connection(account, function(conn)
        local raw, err = Imap.fetch_body(conn, uid)
        if not raw then return nil, err end
        return raw
    end, folder or account.folder)
end

function Imap.mark_seen(account, uid, folder)
    return with_connection(account, function(conn)
        local ok, status = command(conn, "UID STORE " .. uid .. " +FLAGS.SILENT (\\Seen)")
        if not ok then return nil, status end
        return true
    end, folder or account.folder)
end

-- Copy first, verify the destination UID via UIDPLUS COPYUID, and only then
-- remove the source. Never trust MOVE/COPY's OK alone: QQ can report success
-- while leaving the source in place. If COPYUID or the destination check fails,
-- the source is deliberately left untouched.
function Imap.copy_verified(conn, uid, source_folder, target, mark_seen)
    local escaped = target:gsub("\\", "\\\\"):gsub('"', '\\"')
    local ok, status = command(conn, 'UID COPY ' .. uid .. ' "' .. escaped .. '"')
    if not ok then return nil, status end
    local dst_uid = status
        and status:match("[Cc][Oo][Pp][Yy][Uu][Ii][Dd]%s+%d+%s+%d+%s+(%d+)")
    if not dst_uid then
        return nil, "服务器未返回 COPYUID，源邮件保持不动"
    end

    if not Imap.select(conn, target) then
        return nil, "无法打开目标文件夹，源邮件保持不动"
    end
    local ids, search_err = Imap.search_query(conn, "UID " .. dst_uid)
    if not ids or #ids == 0 then
        Imap.select(conn, source_folder)
        return nil, "目标文件夹未确认副本，源邮件保持不动"
    end
    if mark_seen then
        local seen_ok, seen_status = command(conn,
            "UID STORE " .. dst_uid .. " +FLAGS.SILENT (\\Seen)")
        if not seen_ok then
            Imap.select(conn, source_folder)
            return nil, "副本已创建但未标记为已读，源邮件保持不动: " .. tostring(seen_status)
        end
    end

    if not Imap.select(conn, source_folder) then
        return nil, "无法重新打开源文件夹，源邮件保持不动"
    end
    local deleted, del_err = Imap.delete(conn, uid)
    if not deleted then return nil, del_err end
    return true, target
end

function Imap.archive_message(account, uid, folder)
    return with_connection(account, function(conn)
        local folders, err = Imap.list_folders(conn)
        if not folders then return nil, err end
        local target
        for _, name in ipairs(folders) do
            local display = Imap.decode_folder_name(name)
            if display == "邮件归档" or display:match("/邮件归档$") then
                target = name
                break
            end
        end
        if not target then
            for _, name in ipairs(folders) do
                if name == "Archive" or name == "Archives" then
                    target = name
                    break
                end
            end
        end
        if not target then return nil, "找不到归档文件夹" end
        if target == folder then return nil, "这封邮件已经在归档文件夹" end

        local copied, copy_err = Imap.copy_verified(conn, uid, folder or account.folder, target, true)
        if not copied then return nil, copy_err end
        return true, target
    end, folder or account.folder)
end

function Imap.trash_message(account, uid, folder)
    return with_connection(account, function(conn)
        local folders, err = Imap.list_folders(conn)
        if not folders then return nil, err end
        local target
        for _, name in ipairs(folders) do
            local display = Imap.decode_folder_name(name)
            if display == "Deleted Messages" or display == "Trash"
                or display == "已删除" or display == "回收站"
                or display:match("/回收站$") or display:match("/已删除$") then
                target = name
                break
            end
        end
        if not target then return nil, "找不到回收站文件夹" end
        if target == folder then return nil, "这封邮件已经在回收站" end

        local copied, copy_err = Imap.copy_verified(conn, uid, folder or account.folder, target)
        if not copied then return nil, copy_err end
        return true, target
    end, folder or account.folder)
end

function Imap.move_to_folder(account, uid, folder, target)
    return with_connection(account, function(conn)
        if not target or target == folder then
            return nil, "目标文件夹无效"
        end

        local copied, copy_err = Imap.copy_verified(conn, uid, folder or account.folder, target)
        if not copied then return nil, copy_err end
        return true, target
    end, folder or account.folder)
end

return Imap
