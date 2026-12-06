local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local Paths = require("komail.paths")
local logger = require("logger")

local Config = {}

local OLD_SETTINGS_PATH = DataStorage:getSettingsDir() .. "/komail.lua"

local DEFAULTS = {
    email = "",
    password = "",
    host = "imap.qq.com",
    port = 993,
    folder = "INBOX",
    ssl = true,
    limit = 20,
}

local function load_legacy_account()
    for _index, path in ipairs({ Paths.account, OLD_SETTINGS_PATH }) do
        local file = io.open(path, "rb")
        if file then
            file:close()
            local legacy = LuaSettings:open(path)
            local account = legacy:readSetting("account")
            if account then return account, path end
        end
    end
end

local function new_id(accounts)
    local base = os.time()
    local n = 0
    while true do
        n = n + 1
        local id = string.format("acct_%d_%d", base, n)
        if not accounts[id] then return id end
    end
end

local function migrate(s)
    local accounts = s:readSetting("accounts")
    if accounts ~= nil then return accounts end

    accounts = {}
    local legacy, legacy_path = load_legacy_account()
    if legacy then
        local id = new_id(accounts)
        legacy.id = id
        accounts[id] = legacy
        s:saveSetting("accounts", accounts)
        s:saveSetting("active_id", id)
        s:flush()
        Paths.migrate_documents(id)
        logger.info("komail migrated legacy account to id=", id)
        if legacy_path then os.remove(legacy_path) end
    else
        s:saveSetting("accounts", accounts)
        s:flush()
    end
    return accounts
end

local function settings()
    Paths.ensure()
    local s = LuaSettings:open(Paths.accounts)
    migrate(s)
    return s
end

local function merged(account)
    local result = {}
    for key, value in pairs(DEFAULTS) do
        result[key] = account[key]
        if result[key] == nil then result[key] = value end
    end
    result.port = tonumber(result.port) or DEFAULTS.port
    result.limit = tonumber(result.limit) or DEFAULTS.limit
    if account.id then result.id = account.id end
    return result
end

local function accounts_map(s)
    return s:readSetting("accounts") or {}
end

function Config.active_id()
    local s = settings()
    local accounts = accounts_map(s)
    local id = s:readSetting("active_id")
    if id and accounts[id] then return id end
    for candidate in pairs(accounts) do return candidate end
    return nil
end

function Config.load()
    local s = settings()
    local accounts = accounts_map(s)
    local id = s:readSetting("active_id")
    if not id or not accounts[id] then
        id = nil
        for candidate in pairs(accounts) do
            id = candidate
            break
        end
    end
    if not id then return merged({}) end
    local account = accounts[id]
    account.id = account.id or id
    return merged(account)
end

function Config.save(account)
    local s = settings()
    local accounts = accounts_map(s)
    local id = account.id
    if not id or not accounts[id] then
        id = new_id(accounts)
        account.id = id
    end
    accounts[id] = account
    s:saveSetting("accounts", accounts)
    s:saveSetting("active_id", id)
    s:flush()
    return id
end

function Config.set_active(id)
    local s = settings()
    local accounts = accounts_map(s)
    if not accounts[id] then return false end
    s:saveSetting("active_id", id)
    s:flush()
    return true
end

function Config.list()
    local s = settings()
    local accounts = accounts_map(s)
    local list = {}
    for id, account in pairs(accounts) do
        local item = merged(account)
        item.id = id
        list[#list + 1] = item
    end
    table.sort(list, function(a, b)
        return (a.email or "") < (b.email or "")
    end)
    return list
end

function Config.remove(id)
    local s = settings()
    local accounts = accounts_map(s)
    if not accounts[id] then return nil end
    accounts[id] = nil
    local active = s:readSetting("active_id")
    if active == id then
        active = nil
        for candidate in pairs(accounts) do
            active = candidate
            break
        end
        s:saveSetting("active_id", active)
    end
    s:saveSetting("accounts", accounts)
    s:flush()
    return active
end

function Config.hasAccount(account)
    return account
        and type(account.email) == "string" and account.email ~= ""
        and type(account.password) == "string" and account.password ~= ""
end

function Config.path()
    return Paths.accounts
end

return Config
