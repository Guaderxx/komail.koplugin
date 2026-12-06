local lfs = require("libs/libkoreader-lfs")
local util = require("util")
local Paths = require("komail.paths")

local Rich = require("komail.rich")
local Mime = require("komail.mime")

local Article = {}

local BASE_DIR = Paths.documents
local IMG_MARK = "\1KOMAIL_IMG:"

local function mkdir(path)
    if lfs.attributes(path, "mode") ~= "directory" then
        lfs.mkdir(path)
    end
    return lfs.attributes(path, "mode") == "directory"
end

local function write_file(path, data)
    local file = io.open(path, "wb")
    if not file then return false end
    local ok = file:write(data)
    file:close()
    return ok and true or false
end

local function copy_file(src, dst)
    local input = io.open(src, "rb")
    if not input then return false end
    local data = input:read("*a")
    input:close()
    return write_file(dst, data)
end

local function utf8_char(cp)
    if not cp or cp < 0 or cp > 0x10FFFF then return "" end
    if cp < 0x80 then
        return string.char(cp)
    elseif cp < 0x800 then
        return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40)
    elseif cp < 0x10000 then
        return string.char(0xE0 + math.floor(cp / 0x1000),
            0x80 + math.floor(cp / 0x40) % 0x40,
            0x80 + cp % 0x40)
    end
    return string.char(0xF0 + math.floor(cp / 0x40000),
        0x80 + math.floor(cp / 0x1000) % 0x40,
        0x80 + math.floor(cp / 0x40) % 0x40,
        0x80 + cp % 0x40)
end

local function decode_entities(text)
    text = text:gsub("&nbsp;", " ")
    text = text:gsub("&amp;", "&")
    text = text:gsub("&lt;", "<")
    text = text:gsub("&gt;", ">")
    text = text:gsub("&quot;", "\"")
    text = text:gsub("&#39;", "'")
    text = text:gsub("&#x(%x+);", function(hex) return utf8_char(tonumber(hex, 16)) end)
    text = text:gsub("&#(%d+);", function(dec) return utf8_char(tonumber(dec, 10)) end)
    return text
end

local function linkify_segment(text)
    return (text:gsub("(https?://[%w%-._~:/?#%[%]@!$&'()*+,;=%%]+)", function(url)
        local href = url:gsub("&amp;", "&")
        return '<a href="' .. util.htmlEscape(href) .. '">' .. url .. "</a>"
    end))
end

local function linkify_html(html)
    local out = {}
    local pos = 1
    local in_anchor = false
    while true do
        local tag_start, tag_end = html:find("<[^>]+>", pos)
        local text = html:sub(pos, tag_start and (tag_start - 1) or #html)
        if text ~= "" then
            out[#out + 1] = in_anchor and text or linkify_segment(text)
        end
        if not tag_start then break end
        local tag = html:sub(tag_start, tag_end)
        local lower = tag:lower()
        if lower:match("^<a[%s>]") then
            in_anchor = true
        elseif lower:match("^</a%s*>") then
            in_anchor = false
        end
        out[#out + 1] = tag
        pos = tag_end + 1
    end
    return table.concat(out)
end

local function flatten_image_tables(html)
    local lower = html:lower()
    local out = {}
    local pos = 1
    while true do
        local open_start = lower:find("<table", pos, true)
        if not open_start then
            out[#out + 1] = html:sub(pos)
            break
        end
        out[#out + 1] = html:sub(pos, open_start - 1)
        local open_end = html:find(">", open_start, true)
        if not open_end then
            out[#out + 1] = html:sub(open_start)
            break
        end

        local depth = 1
        local scan = open_end + 1
        local close_start, close_end
        while scan <= #html do
            local next_open = lower:find("<table", scan, true)
            local next_close = lower:find("</table>", scan, true)
            if not next_close then break end
            if next_open and next_open < next_close then
                depth = depth + 1
                scan = next_open + 6
            else
                depth = depth - 1
                if depth == 0 then
                    close_start = next_close
                    close_end = next_close + 7
                    break
                end
                scan = next_close + 8
            end
        end
        if not close_start then
            out[#out + 1] = html:sub(open_start)
            break
        end

        local inner = html:sub(open_end + 1, close_start - 1)
        inner = flatten_image_tables(inner)
        local visible_text = inner:gsub("<[^>]+>", "")
        visible_text = decode_entities(visible_text):gsub("%s+", "")
        local short_image_label = #visible_text <= 80 and inner:find("<img", 1, true) ~= nil
        if visible_text == "" or short_image_label then
            for _tag_index, tag in ipairs({ "table", "tbody", "thead", "tfoot", "tr", "td", "th",
                    "p", "div", "span", "br", "hr", "ul", "ol", "li" }) do
                inner = inner:gsub("</?" .. tag .. "[^>]*>", "")
            end
            out[#out + 1] = '<div class="image-row">' .. inner .. "</div>"
        else
            out[#out + 1] = "<table>" .. inner .. "</table>"
        end
        pos = close_end + 1
    end
    return table.concat(out)
end

local function to_blocks(html)
    html = html:gsub("<!%-%-.-%-%->", " ")
    html = html:gsub("<[Ss][Cc][Rr][Ii][Pp][Tt][^>]*>.-</[Ss][Cc][Rr][Ii][Pp][Tt]>", " ")
    html = html:gsub("<[Ss][Tt][Yy][Ll][Ee][^>]*>.-</[Ss][Tt][Yy][Ll][Ee]>", " ")
    html = html:gsub("<[Hh][Ee][Aa][Dd][^>]*>.-</[Hh][Ee][Aa][Dd]>", " ")
    local body = html:match("<[Bb][Oo][Dd][Yy][^>]*>(.-)</[Bb][Oo][Dd][Yy]>") or html

    body = body:gsub("<[Ii][Mm][Gg][^>]*>", function(tag)
        local src = tag:match("[Ss][Rr][Cc]%s*=%s*[\"']([^\"']+)[\"']")
        if src and src ~= "" then
            return "\n" .. IMG_MARK .. src .. "\2\n"
        end
        return "\n"
    end)
    body = body:gsub("<[Bb][Rr]%s*/?>", "\n")
    body = body:gsub("</[Pp]>", "\n")
    body = body:gsub("</[Dd][Ii][Vv]>", "\n")
    body = body:gsub("</[Tt][Rr]>", "\n")
    body = body:gsub("</[Tt][Dd]>", "\n")
    body = body:gsub("</[Ll][Ii]>", "\n")
    body = body:gsub("<[Hh][1-6][^>]*>", "\n")
    body = body:gsub("</[Hh][1-6]>", "\n")
    body = body:gsub("<[^>]+>", " ")
    body = decode_entities(body)
    body = body:gsub("\r", "")
    body = body:gsub("[ \t]+", " ")
    body = body:gsub(" *\n *", "\n")
    body = body:gsub("\n\n+", "\n\n")
    return body
end

local function append_text_blocks(blocks, text)
    for line in text:gmatch("[^\n]+") do
        line = line:match("^%s*(.-)%s*$")
        if line ~= "" then
            blocks[#blocks + 1] = { kind = "text", text = line }
        end
    end
end

local function sanitize_html(html, rich, docdir)
    html = html:gsub("<!%-%-.-%-%->", " ")
    html = html:gsub("<[Ss][Cc][Rr][Ii][Pp][Tt][^>]*>.-</[Ss][Cc][Rr][Ii][Pp][Tt]>", " ")
    html = html:gsub("<[Ss][Tt][Yy][Ll][Ee][^>]*>.-</[Ss][Tt][Yy][Ll][Ee]>", " ")
    html = html:gsub("<[Hh][Ee][Aa][Dd][^>]*>.-</[Hh][Ee][Aa][Dd]>", " ")
    local body = html:match("<[Bb][Oo][Dd][Yy][^>]*>(.-)</[Bb][Oo][Dd][Yy]>") or html

    body = body:gsub("<[Ii][Mm][Gg][^>]*>", function(tag)
        local src = tag:match("[Ss][Rr][Cc]%s*=%s*[\"']([^\"']+)[\"']")
        if not src then return "" end
        local base = src:match("([^/]+)$")
        if not base then return "" end
        local source = rich.dir .. "/" .. base
        local target = docdir .. "/images/" .. base
        if lfs.attributes(source, "mode") == "file" and copy_file(source, target) then
            local width = tag:match("[Ww][Ii][Dd][Tt][Hh]%s*=%s*[\"'](%d+)[\"']")
            local height = tag:match("[Hh][Ee][Ii][Gg][Hh][Tt]%s*=%s*[\"'](%d+)[\"']")
            local attrs = ""
            if width then attrs = attrs .. ' width="' .. width .. '"' end
            if height then attrs = attrs .. ' height="' .. height .. '"' end
            return '<img src="images/' .. base .. '" alt=""' .. attrs .. '>'
        end
        return ""
    end)

    body = body:gsub("</?[Ii][Ff][Rr][Aa][Mm][Ee][^>]*>", " ")
    body = body:gsub("</?[Oo][Bb][Jj][Ee][Cc][Tt][^>]*>", " ")
    body = body:gsub("</?[Ee][Mm][Bb][Ee][Dd][^>]*>", " ")
    body = body:gsub("</?[Ff][Oo][Rr][Mm][^>]*>", " ")
    body = body:gsub("</?[Ii][Nn][Pp][Uu][Tt][^>]*>", " ")
    body = body:gsub("</?[Bb][Uu][Tt][Tt][Oo][Nn][^>]*>", " ")
    body = body:gsub("</?[Mm][Ee][Tt][Aa][^>]*>", " ")
    body = body:gsub("</?[Ll][Ii][Nn][Kk][^>]*>", " ")
    body = body:gsub("<[Oo]:[Pp][^>]*>", " ")
    body = body:gsub("</[Oo]:[Pp]>", " ")

    -- Image-only layout tables (social icon rows, logo rows) otherwise become
    -- one image per table row, i.e. a vertical stack. Flatten those tables so
    -- their images flow inline.
    body = flatten_image_tables(body)
    body = linkify_html(body)

    -- Keep structural/attribute information only; original mail CSS (fixed
    -- widths, colors, spacer heights) is what causes the huge blank areas.
    body = body:gsub("([%s])([%w:_-]+)(%s*=%s*)([\"'])(.-)%4", function(space, name, eq, quote, value)
        local lower = name:lower()
        if lower == "src" or lower == "href" or lower == "alt"
            or lower == "title" or lower == "colspan" or lower == "rowspan" then
            return space .. name .. eq .. quote .. value .. quote
        end
        if (lower == "width" or lower == "height") and value:match("^%d+$") then
            return space .. name .. eq .. quote .. value .. quote
        end
        return ""
    end)

    body = body:gsub("<[Pp][^>]*>%s*</[Pp]>", "")
    body = body:gsub("<[Dd][Ii][Vv][^>]*>%s*</[Dd][Ii][Vv]>", "")
    body = body:gsub("<[Ss][Pp][Aa][Nn][^>]*>%s*</[Ss][Pp][Aa][Nn]>", "")
    return body
end

local function docdir_for(uid, folder, account_id)
    local safe_uid = tostring(uid or "0"):gsub("[^%w_-]", "_")
    local safe_folder = tostring(folder or "INBOX"):gsub("[^%w_-]", "_")
    local safe_account = tostring(account_id or "default"):gsub("[^%w_-]", "_")
    return BASE_DIR .. "/" .. safe_account .. "/" .. safe_folder .. "_" .. safe_uid
end

function Article.cached(uid, folder, account_id)
    local docdir = docdir_for(uid, folder, account_id)
    local html_path = docdir .. "/mail.html"
    if lfs.attributes(html_path, "mode") == "file" then
        return html_path, docdir
    end
end

function Article.build(raw, header_meta, uid, folder, account_id)
    local docdir = docdir_for(uid, folder, account_id)
    local cached_path, cached_dir = Article.cached(uid, folder, account_id)
    if cached_path then return cached_path, cached_dir end

    local rich = Rich.prepare(raw)
    local account_dir = docdir:match("^(.*)/[^/]+$")
    if not mkdir(BASE_DIR) or not mkdir(account_dir) or not mkdir(docdir) or not mkdir(docdir .. "/images") then
        if rich.dir then Rich.cleanup(rich.dir) end
        return nil, nil, "cannot create document directory"
    end

    local body_html = ""
    if rich.html and rich.dir then
        body_html = sanitize_html(rich.html, rich, docdir)
    end

    local blocks = {}
    if not body_html:match("%S") then
        append_text_blocks(blocks, rich.text or "")
    end

    local out = {}
    out[#out + 1] = "<!DOCTYPE html>"
    out[#out + 1] = "<html><head><meta charset=\"utf-8\">"
    out[#out + 1] = "<title>" .. util.htmlEscape(header_meta.subject or "") .. "</title>"
    out[#out + 1] = [[
<style>
body { margin: 0; padding: 0; line-height: 1.45; word-wrap: break-word; }
.meta { font-size: 0.9em; color: #444; border-bottom: 1px solid #999; margin-bottom: 1em; padding-bottom: 0.6em; }
.subject { font-size: 1.15em; font-weight: bold; margin-bottom: 0.3em; }
p { margin: 0 0 0.75em 0; }
a { text-decoration: underline; }
div { max-width: 100%; }
.image-row { line-height: 0; margin: 0.6em 0; }
.image-row a, .image-row img { display: inline-block; vertical-align: middle; }
.image-row img { margin: 0.15em; }
table { width: 100% !important; max-width: 100% !important; border-collapse: collapse; table-layout: auto; }
td, th { padding: 0.2em 0.35em; vertical-align: top; }
img { max-width: 100% !important; height: auto !important; display: inline-block; vertical-align: middle; }
h1, h2, h3, h4, h5, h6 { font-size: 1.1em; margin: 0.8em 0 0.4em 0; }
</style></head><body>
]]
    out[#out + 1] = "<div class=\"meta\"><div class=\"subject\">"
        .. util.htmlEscape(header_meta.subject or "（无主题）") .. "</div>"
    if header_meta.from and header_meta.from ~= "" then
        out[#out + 1] = "<div>" .. util.htmlEscape(header_meta.from) .. "</div>"
    end
    if header_meta.date and header_meta.date ~= "" then
        out[#out + 1] = "<div>" .. util.htmlEscape(header_meta.date) .. "</div>"
    end
    out[#out + 1] = "</div>"

    if body_html:match("%S") then
        out[#out + 1] = body_html
    else
        for _block_index, block in ipairs(blocks) do
            if block.kind == "image" then
                out[#out + 1] = "<p><img src=\"" .. util.htmlEscape(block.src) .. "\" alt=\"\"></p>"
            else
                out[#out + 1] = "<p>" .. linkify_segment(util.htmlEscape(block.text)) .. "</p>"
            end
        end
    end
    out[#out + 1] = "</body></html>"

    local html_path = docdir .. "/mail.html"
    if not write_file(html_path, table.concat(out, "\n")) then
        Rich.cleanup(rich.dir)
        return nil, nil, "cannot write html"
    end
    write_file(docdir .. "/message.eml", raw)

    Rich.cleanup(rich.dir)
    return html_path, docdir
end

return Article
