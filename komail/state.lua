local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local lfs = require("libs/libkoreader-lfs")
local Paths = require("komail.paths")
local Config = require("komail.config")

local State = {}

local OLD_PATH = DataStorage:getSettingsDir() .. "/komail_state.lua"
local settings
local settings_account

local function active_id()
    return Config.active_id() or "default"
end

local function ensure_dir(path)
    if lfs.attributes(path, "mode") ~= "directory" then
        lfs.mkdir(path)
    end
end

local function fix_doc_path(value)
    if type(value) ~= "string" then return value end
    local account_docs = Paths.account_documents(active_id())
    if value:sub(1, #Paths.documents) == Paths.documents
        and value:sub(1, #account_docs) ~= account_docs then
        value = account_docs .. value:sub(#Paths.documents + 1)
    end
    return value
end

local function import_legacy(target)
    if lfs.attributes(target, "mode") == "file" then return false end
    local source
    if lfs.attributes(Paths.state, "mode") == "file" then
        source = Paths.state
    elseif lfs.attributes(OLD_PATH, "mode") == "file" then
        source = OLD_PATH
    end
    if not source then return false end

    local old = LuaSettings:open(source)
    local hidden = old:readSetting("hidden")
    local last = old:readSetting("last_read")
    local cache = old:readSetting("inbox_cache")
    local current = LuaSettings:open(target)
    if hidden then current:saveSetting("hidden", hidden) end
    if last then
        last.doc_path = fix_doc_path(last.doc_path)
        last.dir = fix_doc_path(last.dir)
        current:saveSetting("last_read", last)
    end
    if cache then current:saveSetting("inbox_cache", cache) end
    current:flush()
    os.remove(source)
    require("logger").info("komail migrated legacy state to account=", active_id())
    return true
end

local function store()
    local id = active_id()
    if settings and settings_account == id then return settings end
    Paths.ensure()
    local account_dir = Paths.account_dir(id)
    ensure_dir(account_dir)
    local path = Paths.account_state(id)
    import_legacy(path)
    settings = LuaSettings:open(path)
    settings_account = id
    return settings
end

function State.reset()
    settings = nil
    settings_account = nil
end

function State.account_id()
    return active_id()
end

local function key(folder, uid)
    return tostring(folder or "INBOX") .. "|" .. tostring(uid)
end

function State.get_last()
    return store():readSetting("last_read")
end

function State.set_last(value)
    local s = store()
    s:saveSetting("last_read", value)
    s:flush()
end

function State.clear_last()
    local s = store()
    s:delSetting("last_read")
    s:flush()
end

function State.is_hidden(folder, uid)
    local hidden = store():readSetting("hidden") or {}
    return hidden[key(folder, uid)] == true
end

function State.hide(folder, uid)
    local s = store()
    local hidden = s:readSetting("hidden") or {}
    hidden[key(folder, uid)] = true
    s:saveSetting("hidden", hidden)
    s:flush()
end

function State.unhide(folder, uid)
    local s = store()
    local hidden = s:readSetting("hidden") or {}
    local k = key(folder, uid)
    if hidden[k] then
        hidden[k] = nil
        s:saveSetting("hidden", hidden)
        s:flush()
    end
end

function State.hidden_count()
    local hidden = store():readSetting("hidden") or {}
    local n = 0
    for _key in pairs(hidden) do n = n + 1 end
    return n
end

function State.clear_hidden()
    local s = store()
    s:saveSetting("hidden", {})
    s:flush()
end

function State.remove_local_doc(dir)
    if not dir or dir == "" then return end
    pcall(os.execute, "rm -rf '" .. dir .. "'")
end

function State.get_inbox_cache(key)
    local caches = store():readSetting("inbox_cache") or {}
    return caches[key]
end

function State.set_inbox_cache(key, rows)
    local s = store()
    local caches = s:readSetting("inbox_cache") or {}
    caches[key] = { time = os.time(), rows = rows }
    s:saveSetting("inbox_cache", caches)
    s:flush()
end

function State.clear_inbox_cache(key)
    local s = store()
    local caches = s:readSetting("inbox_cache") or {}
    if key then
        caches[key] = nil
    else
        caches = {}
    end
    s:saveSetting("inbox_cache", caches)
    s:flush()
end

function State.clear_other_inbox_caches(keep_key)
    local s = store()
    local caches = s:readSetting("inbox_cache") or {}
    for key in pairs(caches) do
        if key ~= keep_key then caches[key] = nil end
    end
    s:saveSetting("inbox_cache", caches)
    s:flush()
end

return State
