local lfs = require("libs/libkoreader-lfs")

local Paths = {}

local source = debug.getinfo(1, "S").source or ""
if source:sub(1, 1) == "@" then source = source:sub(2) end
local module_dir = source:match("^(.*)/[^/]+$")
local root = module_dir and module_dir:match("^(.-)/komail$")
Paths.root = root or "/mnt/us/koreader/plugins/komail.koplugin"
Paths.data = Paths.root .. "/data"
Paths.documents = Paths.root .. "/documents"
Paths.tmp = Paths.data .. "/tmp"
Paths.accounts = Paths.data .. "/accounts.lua"
Paths.accounts_dir = Paths.data .. "/accounts"
Paths.account = Paths.data .. "/account.lua"
Paths.state = Paths.data .. "/state.lua"

local function safe_id(id)
    return tostring(id or "default"):gsub("[^%w_-]", "_")
end

function Paths.account_dir(id)
    return Paths.accounts_dir .. "/" .. safe_id(id)
end

function Paths.account_state(id)
    return Paths.account_dir(id) .. "/state.lua"
end

function Paths.account_documents(id)
    return Paths.documents .. "/" .. safe_id(id)
end

function Paths.migrate_documents(id)
    Paths.ensure()
    local target = Paths.account_documents(id)
    if lfs.attributes(target, "mode") ~= "directory" then lfs.mkdir(target) end
    for entry in lfs.dir(Paths.documents) do
        if entry ~= "." and entry ~= ".." and entry ~= safe_id(id)
            and not entry:match("^acct_") then
            local source = Paths.documents .. "/" .. entry
            local dest = target .. "/" .. entry
            if lfs.attributes(source, "mode") and not lfs.attributes(dest, "mode") then
                pcall(os.rename, source, dest)
            end
        end
    end
end

function Paths.remove_account_data(id)
    local dirs = { Paths.account_dir(id), Paths.account_documents(id) }
    for _index, dir in ipairs(dirs) do
        if dir and dir ~= "" then
            pcall(os.execute, "rm -rf '" .. dir .. "'")
        end
    end
end

function Paths.ensure()
    for _index, path in ipairs({ Paths.data, Paths.documents, Paths.tmp, Paths.accounts_dir }) do
        if lfs.attributes(path, "mode") ~= "directory" then
            lfs.mkdir(path)
        end
    end
end

return Paths
