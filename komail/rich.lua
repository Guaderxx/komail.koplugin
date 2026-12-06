local lfs = require("libs/libkoreader-lfs")
local http = require("socket.http")
local https = require("ssl.https")
local ltn12 = require("ltn12")
local mime = require("mime")

local Mime = require("komail.mime")
local Paths = require("komail.paths")

local Rich = {}

local MAX_IMAGES = 30
local MAX_IMAGE_BYTES = 8 * 1024 * 1024

local EXTENSIONS = {
    ["image/jpeg"] = "jpg",
    ["image/jpg"] = "jpg",
    ["image/png"] = "png",
    ["image/gif"] = "gif",
    ["image/webp"] = "webp",
    ["image/bmp"] = "bmp",
}

local function file_extension(content_type, url)
    local ext = EXTENSIONS[(content_type or ""):lower():match("^([^;]+)")]
    if ext then return ext end
    if url then
        local from_url = url:match("%.([%w]+)[?#]?$")
        if from_url then
            from_url = from_url:lower()
            if from_url == "jpeg" or from_url == "jpg" then return "jpg" end
            if from_url == "png" or from_url == "gif" or from_url == "webp" or from_url == "bmp" then
                return from_url
            end
        end
    end
    return "img"
end

local function write_file(path, data)
    if type(data) ~= "string" or #data == 0 then return false end
    local file = io.open(path, "wb")
    if not file then return false end
    local ok = file:write(data)
    file:close()
    return ok and true or false
end

local function download(url)
    local chunks = {}
    local request = url:match("^https://") and https or http
    local ok, code = request.request{
        url = url,
        sink = ltn12.sink.table(chunks),
        redirect = true,
    }
    if ok and (tonumber(code) == 200 or code == 1) then
        local body = table.concat(chunks)
        if #body > 0 and #body <= MAX_IMAGE_BYTES then
            return body
        end
    end
    return nil
end

local function read_file(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local data = file:read("*a")
    file:close()
    return data
end

-- LuaSec on this Kindle fails these remote image fetches (and some CDNs are
-- very slow). curl is present in the firmware, so prefetch remote images in
-- parallel; individual files are later read and embedded normally.
local function prefetch_remote_images(html, dir)
    local urls, seen = {}, {}
    for tag in html:gmatch("<[Ii][Mm][Gg][^>]*>") do
        local src = tag:match("[Ss][Rr][Cc]%s*=%s*[\"']([^\"']+)[\"']")
        if src then
            src = src:gsub("&amp;", "&"):gsub("&#38;", "&")
            if src:match("^https?://") and not seen[src] and #urls < MAX_IMAGES then
                seen[src] = true
                urls[#urls + 1] = src
            end
        end
    end
    if #urls == 0 then return {} end

    local commands = {}
    local paths = {}
    for i, url in ipairs(urls) do
        local path = dir .. "/remote-" .. i .. ".bin"
        paths[url] = path
        commands[#commands + 1] = string.format(
            "curl -L -sS --max-time 2 --connect-timeout 2 -A %q -o %q %q",
            "Mozilla/5.0 (Kindle; KOReader komail)",
            path, url)
    end
    os.execute("(" .. table.concat(commands, " & ") .. " & wait)")

    local result = {}
    for url, path in pairs(paths) do
        local data = read_file(path)
        if data and #data > 0 and #data <= MAX_IMAGE_BYTES then
            result[url:lower()] = path
        end
    end
    return result
end

local function html_unescape_url(url)
    return (url:gsub("&amp;", "&"):gsub("&#38;", "&"))
end

local function image_ext_from_data_uri(src)
    local ext = src:match("^data:image/([%w.+-]+);base64,")
    if not ext then return nil end
    ext = ext:lower()
    if ext == "jpeg" or ext == "jpg" then return "jpg" end
    return ext
end

function Rich.prepare(raw)
    local meta = Mime.parseRich(raw)
    if not meta.html then
        return { text = meta.text, dir = nil }
    end

    Paths.ensure()
    local dir = string.format(Paths.tmp .. "/%d-%04d", os.time(), math.random(0, 9999))
    if lfs.attributes(dir, "mode") ~= "directory" then
        local ok = lfs.mkdir(dir)
        if not ok and lfs.attributes(dir, "mode") ~= "directory" then
            return { text = meta.text, dir = nil }
        end
    end

    local map = {}
    local image_index = 0

    local function add_image(data, content_type, cid, filename, source)
        if not data or #data == 0 or #data > MAX_IMAGE_BYTES then return nil end
        if image_index >= MAX_IMAGES then return nil end
        image_index = image_index + 1
        local ext = file_extension(content_type, source)
        local name = string.format("image-%02d.%s", image_index, ext)
        if not write_file(dir .. "/" .. name, data) then return nil end
        if cid and cid ~= "" then
            map["cid:" .. cid:lower()] = name
            map[cid:lower()] = name
        end
        if filename and filename ~= "" then
            map["filename:" .. filename:lower()] = name
        end
        if source and source ~= "" then
            map[source:lower()] = name
        end
        return name
    end

    for _, image in ipairs(meta.images or {}) do
        add_image(image.data, image.content_type, image.cid, image.filename, nil)
    end

    local remote_files = prefetch_remote_images(meta.html, dir)

    local html = meta.html
    html = html:gsub("(<[Ii][Mm][Gg][^>]-[%s][Ss][Rr][Cc]%s*=%s*[\"'])([^\"']*)([\"'])", function(pre, src, quote)
        local original = src
        src = html_unescape_url(src)
        local key = src:lower()
        local name = map[key]

        if not name then
            local data_uri = src:match("^data:image/")
            if data_uri then
                local payload = src:match("^data:image/[^;]+;base64,(.+)$")
                if payload then
                    local ok, decoded = pcall(mime.unb64, payload)
                    if ok and decoded then
                        name = add_image(decoded, "image/" .. (image_ext_from_data_uri(src) or "img"), nil, nil, original)
                    end
                end
            elseif src:match("^https?://") then
                local prefetched = remote_files[key] or remote_files[original:lower()]
                -- Never fall back to a second, per-image synchronous download:
                -- each LuaSocket request has no short timeout, and a mail with
                -- several blocked image hosts could block the UI for minutes.
                local data = prefetched and read_file(prefetched) or nil
                if data then
                    name = add_image(data, nil, nil, nil, original)
                end
            else
                local base = src:match("([^/]+)$")
                if base then
                    -- Some HTML refers to an attached image by its plain filename.
                    name = map["filename:" .. base:lower()]
                end
            end
        end

        if name then
            return pre .. name .. quote
        end
        -- Do not turn a failed image into a visible URL; render nothing useful.
        return pre .. "" .. quote
    end)

    html = "<style>img{max-width:100%;height:auto;}</style>" .. html
    local html_path = dir .. "/message.html"
    if not write_file(html_path, html) then
        Rich.cleanup(dir)
        return { text = meta.text, dir = nil }
    end

    return {
        text = meta.text,
        html = html,
        html_path = html_path,
        dir = dir,
        image_count = image_index,
    }
end

function Rich.cleanup(dir)
    if not dir then return end
    pcall(os.execute, "rm -rf '" .. dir .. "'")
end

return Rich
