dofile("setupkoenv.lua")
package.path = "/mnt/us/koreader/plugins/komail.koplugin/?.lua;" .. package.path
local Mime = require("komail.mime")
local Rich = require("komail.rich")
local raw = table.concat({
    "From: =?UTF-8?B?5byg5LiJ?= <a@qq.com>",
    "Subject: rich test",
    "Content-Type: multipart/related; boundary=abc",
    "",
    "--abc",
    "Content-Type: text/html; charset=UTF-8",
    "",
    "<html><body><p>Hello</p><img src=\"cid:img1\"></body></html>",
    "--abc",
    "Content-Type: image/png",
    "Content-Transfer-Encoding: base64",
    "Content-ID: <img1>",
    "",
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl2nXQAAAAASUVORK5CYII=",
    "--abc--",
}, "\r\n")
local m = Mime.parseRich(raw)
print("subject", m.subject, "images", #m.images, "html", m.html ~= nil)
assert(m.html and m.html:find("cid:img1", 1, true))
local r = Rich.prepare(raw)
print("html_path", r.html_path, "dir", r.dir, "count", r.image_count)
assert(r.html_path)
local f = io.open(r.html_path, "rb")
assert(f)
local html = f:read("*a")
f:close()
print("rewritten", html:find("image%-01", 1) ~= nil)
assert(html:find("image%-01", 1))
if r.dir then Rich.cleanup(r.dir) end
print("rich_test_ok")
