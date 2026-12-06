local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local Menu = require("ui/widget/menu")
local TextViewer = require("ui/widget/textviewer")
local ConfirmBox = require("ui/widget/confirmbox")
local Screenshoter = require("ui/widget/screenshoter")
local NetworkMgr = require("ui/network/manager")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")

local Config = require("komail.config")
local Imap = require("komail.imap")
local Mime = require("komail.mime")
local Rich = require("komail.rich")
local Article = require("komail.article")
local State = require("komail.state")
local Paths = require("komail.paths")

local MailUI = {}

local inbox_cache = {}

local function is_mail_document(path)
    if not path then return false end
    path = tostring(path):gsub("\\", "/")
    if path:sub(1, #Paths.documents) == Paths.documents then return true end
    if path:find("/plugins/komail.koplugin/documents/", 1, true) then return true end
    if path:find("/koreader/komail/", 1, true) then return true end
    return false
end

function MailUI.installHistoryFilter()
    local ok, ReadHistory = pcall(require, "readhistory")
    if not ok or not ReadHistory then return end
    if not ReadHistory._komail_filter then
        local original = ReadHistory.addItem
        ReadHistory.addItem = function(self, file, ts, no_flush)
            if is_mail_document(file) then return false end
            return original(self, file, ts, no_flush)
        end
        ReadHistory._komail_filter = true
    end

    -- Purge existing "mail.html" entries, including old document paths from
    -- earlier plugin versions. Only KOReader's history is touched; the files
    -- themselves stay in place.
    ReadHistory:reload(true)
    local removed = 0
    for i = #ReadHistory.hist, 1, -1 do
        if is_mail_document(ReadHistory.hist[i].file) then
            ReadHistory:removeItem(ReadHistory.hist[i], i, true)
            removed = removed + 1
        end
    end
    if removed > 0 then
        ReadHistory:_flush()
    end
    logger.info("komail history filter installed removed=", tostring(removed))
end

local function inbox_cache_key(account, limit)
    return table.concat({
        account.email or "",
        account.folder or "INBOX",
        tostring(limit or 20),
    }, "|")
end

local function remove_row_from_inbox_cache(account, source_folder, uid)
    local key = inbox_cache_key(account, account.limit or 20)
    local entry = inbox_cache[key] or State.get_inbox_cache(key)
    if not entry or not entry.rows then return end
    local rows = {}
    for _row_index, row in ipairs(entry.rows) do
        local same = tostring(row.uid) == tostring(uid)
            and (row.folder or account.folder) == source_folder
        if not same then rows[#rows + 1] = row end
    end
    entry.rows = rows
    entry.time = os.time()
    inbox_cache[key] = entry
    State.set_inbox_cache(key, rows)
end

local function clear_other_memory_inbox_caches(keep_key)
    for key in pairs(inbox_cache) do
        if key ~= keep_key then inbox_cache[key] = nil end
    end
end

local function count_visible_rows(account, rows)
    local n = 0
    for _row_index, row in ipairs(rows) do
        if not State.is_hidden(row.folder or account.folder, row.uid) then
            n = n + 1
        end
    end
    return n
end

local function attach_screenshot_gestures(menu, plugin)
    -- The inbox is a Menu dialog on top of FileManager/SimpleUI. In that case
    -- the FileManager Screenshoter never receives the two-finger diagonal tap,
    -- so attach the same gesture ranges to the inbox menu itself.
    local shot = MailUI._screenshoter
    if not shot then
        shot = Screenshoter:new{
            prefix = "KOMail",
            ui = plugin and plugin.ui,
        }
        MailUI._screenshoter = shot
    else
        shot.ui = plugin and plugin.ui or shot.ui
    end
    menu.ges_events = menu.ges_events or {}
    for name, range in pairs(shot.ges_events or {}) do
        menu.ges_events[name] = range
    end
    menu.onTapDiagonal = function() return shot:onTapDiagonal() end
    menu.onSwipeDiagonal = function() return shot:onSwipeDiagonal() end
end

local function trim(value)
    return (value or ""):match("^%s*(.-)%s*$")
end

local function showInfo(text, timeout)
    if MailUI._active_info then
        pcall(function() UIManager:close(MailUI._active_info) end)
        MailUI._active_info = nil
    end
    local info = InfoMessage:new{
        text = text,
        timeout = timeout or 4,
    }
    MailUI._active_info = info
    UIManager:show(info)
    -- InfoMessage's own timeout can be skipped when the action immediately
    -- closes the reader or when the device locks. Keep a plugin-side close as a
    -- safety net so a transient toast never survives on the lock screen.
    UIManager:scheduleIn((timeout or 4) + 0.5, function()
        if MailUI._active_info == info then
            MailUI._active_info = nil
            pcall(function() UIManager:close(info) end)
        end
    end)
end

local function showBusy(text)
    if MailUI._active_info then
        pcall(function() UIManager:close(MailUI._active_info) end)
    end
    local info = InfoMessage:new{ text = text }
    MailUI._active_info = info
    UIManager:show(info)
    return info
end

local function hideBusy(info)
    if MailUI._active_info == info then
        MailUI._active_info = nil
    end
    pcall(function() UIManager:close(info) end)
end

local function friendlyError(err)
    err = tostring(err or "未知错误")
    local lower = err:lower()
    if lower:find("auth", 1, true) or lower:find("login", 1, true)
        or lower:find("invalid credential", 1, true) then
        return err .. "\n\nQQ 邮箱请使用16位授权码，不是QQ密码；并确认网页版已开启 IMAP/SMTP 服务。"
    end
    return err
end

local MONTHS = {
    Jan = 1, Feb = 2, Mar = 3, Apr = 4, May = 5, Jun = 6,
    Jul = 7, Aug = 8, Sep = 9, Oct = 10, Nov = 11, Dec = 12,
}

local function format_date(date)
    if not date or date == "" then return "" end
    local day, month, year, hour, minute =
        date:match("(%d+)%s+(%a+)%s+(%d+)%s+(%d+):(%d+)")
    if not day then
        day, month, year, hour, minute =
            date:match("(%d+)%-(%a+)%-(%d+)%s+(%d+):(%d+)")
    end
    local month_num = month and MONTHS[month]
    if not month_num then
        return date:sub(1, 20)
    end
    return string.format("%04d-%02d-%02d %02d:%02d",
        tonumber(year), month_num, tonumber(day), tonumber(hour), tonumber(minute))
end

local function whenOnline(callback)
    local online = NetworkMgr:isOnline()
    local connected = NetworkMgr:isConnected()
    logger.info("komail network online=", tostring(online), "connected=", tostring(connected))
    -- NetworkMgr:runWhenOnline() deliberately drops its callback when Wi-Fi is
    -- connected but isOnline() is false (e.g. DNS/connectivity check still
    -- failing). That leaves the mail click silently stuck forever at Home.
    -- Run immediately whenever the device has a connection and let IMAP report
    -- a real network error; only wait for a connection when one is absent.
    if NetworkMgr:isOnline() or NetworkMgr:isConnected() then
        callback()
    else
        NetworkMgr:runWhenConnected(callback)
    end
end

function MailUI.showAccountDialog(plugin, on_saved, seed)
    local account = seed or Config.load()
    local dialog

    local function save()
        local fields = dialog:getFields()
        local new_account = {
            id = account.id,
            email = trim(fields[1]),
            password = trim(fields[2]),
            host = trim(fields[3]),
            port = tonumber(fields[4]),
            folder = trim(fields[5]),
            ssl = true,
            limit = account.limit or 20,
        }
        if new_account.email == "" or new_account.password == "" then
            showInfo("邮箱地址和授权码不能为空", 5)
            return
        end
        if not new_account.port or new_account.port < 1 or new_account.port > 65535 then
            showInfo("IMAP 端口必须在 1–65535 之间", 5)
            return
        end
        if new_account.host == "" then new_account.host = "imap.qq.com" end
        if new_account.folder == "" then new_account.folder = "INBOX" end
        new_account.id = Config.save(new_account)
        UIManager:close(dialog)
        showInfo("账号已保存", 2)
        if on_saved then UIManager:scheduleIn(0.3, function() on_saved(new_account) end) end
    end

    dialog = MultiInputDialog:new{
        title = account.id and _("编辑邮件账号（QQ 邮箱请填授权码）")
            or _("添加邮件账号（QQ 邮箱请填授权码）"),
        fields = {
            {
                description = _("邮箱地址"),
                text = account.email or "",
                hint = "123456@qq.com",
            },
            {
                description = _("授权码 / 密码"),
                text = account.password or "",
                hint = "QQ 邮箱的16位授权码",
            },
            {
                description = _("IMAP 服务器"),
                text = account.host or "imap.qq.com",
                hint = "imap.qq.com",
            },
            {
                description = _("IMAP 端口"),
                text = tostring(account.port or 993),
                input_type = "number",
                hint = "993",
            },
            {
                description = _("收件箱文件夹"),
                text = account.folder or "INBOX",
                hint = "INBOX",
            },
        },
        buttons = {
            {
                {
                    text = _("取消"),
                    callback = function() UIManager:close(dialog) end,
                },
                {
                    text = _("保存"),
                    callback = save,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function MailUI.switchAccount(plugin, account, force)
    if not account or not account.id then return end
    Config.set_active(account.id)
    State.reset()
    inbox_cache = {}
    logger.info("komail switched account id=", tostring(account.id), " email=", tostring(account.email))
    showInfo(string.format(_("已切换到：%s"), account.email or account.id), 2)
    UIManager:scheduleIn(0.3, function()
        MailUI.showInbox(plugin, force)
    end)
end

function MailUI.showAccountSwitcher(plugin)
    local accounts = Config.list()
    local active_id = Config.active_id()
    local items = {}
    for _index, account in ipairs(accounts) do
        local current = account.id == active_id
        items[#items + 1] = {
            text = (current and "★ " or "") .. (account.email ~= "" and account.email or account.id),
            mandatory = account.folder or "INBOX",
            callback = function()
                UIManager:close(MailUI._account_switcher)
                MailUI.switchAccount(plugin, account, false)
            end,
        }
    end
    items[#items + 1] = {
        text = _("添加账号…"),
        callback = function()
            if MailUI._account_switcher then UIManager:close(MailUI._account_switcher) end
            MailUI.showAccountDialog(plugin, function(new_account)
                MailUI.switchAccount(plugin, new_account, true)
            end, {
                host = "imap.qq.com",
                port = 993,
                folder = "INBOX",
                limit = 20,
            })
        end,
    }
    if #accounts > 0 then
        items[#items + 1] = {
            text = _("删除当前账号…"),
            callback = function()
                local current = Config.load()
                local confirm
                confirm = ConfirmBox:new{
                    text = string.format(_("删除账号及其本地缓存/文档？\n\n%s"), current.email or current.id),
                    ok_text = _("删除"),
                    cancel_text = _("取消"),
                    ok_callback = function()
                        UIManager:close(confirm)
                        if MailUI._account_switcher then UIManager:close(MailUI._account_switcher) end
                        local old_id = current.id
                        local next_id = Config.remove(old_id)
                        State.reset()
                        inbox_cache = {}
                        if old_id then
                            Paths.remove_account_data(old_id)
                        end
                        MailUI.installHistoryFilter()
                        if next_id then
                            MailUI.showInbox(plugin, true)
                        else
                            MailUI.showAccountDialog(plugin)
                        end
                    end,
                }
                UIManager:show(confirm)
            end,
        }
    end
    if #items == 0 then
        showInfo(_("还没有账号"), 3)
        return
    end
    MailUI._account_switcher = Menu:new{
        title = _("切换邮件账号"),
        item_table = items,
    }
    UIManager:show(MailUI._account_switcher)
end

local function renderInbox(plugin, account, rows)
    local cache_key = inbox_cache_key(account, account.limit or 20)
    local visible = {}
    for _visible_index, row in ipairs(rows) do
        if not State.is_hidden(row.folder or account.folder, row.uid) then
            visible[#visible + 1] = row
        end
    end
    rows = visible
    local visible_limit = tonumber(account.limit) or 20
    if #rows > visible_limit then
        local trimmed = {}
        for i = 1, visible_limit do trimmed[#trimmed + 1] = rows[i] end
        rows = trimmed
    end
    if #rows == 0 then
        showInfo(_("收件箱是空的"), 3)
        return
    end

    local all_folders = account.folder == "__ALL__"
    local function confirmDeleteFromList(row, subject)
        local confirm
        confirm = ConfirmBox:new{
            text = _("确定把这封邮件移到回收站吗？\n\n") .. (subject or ""),
            ok_text = _("移到回收站"),
            cancel_text = _("取消"),
            ok_callback = function()
                showInfo(_("正在移到回收站…"), 2)
                UIManager:scheduleIn(0.1, function()
                    local del_ok, del_res, del_err = pcall(Imap.trash_message, account, row.uid, row.folder)
                    if not del_ok then
                        showInfo(friendlyError(del_res), 8)
                    elseif not del_res then
                        showInfo(friendlyError(del_err), 8)
                    else
                        showInfo(_("已移到回收站"), 2)
                        State.unhide(row.folder, row.uid)
                        local last = State.get_last()
                        if last and last.folder == row.folder and tostring(last.uid) == tostring(row.uid) then
                            State.remove_local_doc(last.dir)
                            State.clear_last()
                        end
                        remove_row_from_inbox_cache(account, row.folder, row.uid)
                        State.clear_other_inbox_caches(cache_key)
                        clear_other_memory_inbox_caches(cache_key)
                        UIManager:scheduleIn(0.5, function()
                            MailUI.showInbox(plugin, false)
                        end)
                    end
                end)
            end,
            cancel_callback = function()
                -- ConfirmBox closes itself after this callback.
            end,
        }
        UIManager:show(confirm)
    end
    local items = {}
    local last = State.get_last()
    if last and not State.is_hidden(last.folder, last.uid) then
        local last_subject = last.subject or _("（无主题）")
        if #last_subject > 42 then last_subject = last_subject:sub(1, 42) .. "…" end
        items[#items + 1] = {
            text = _("上次阅读：") .. last_subject,
            mandatory = last.date or "",
            callback = function()
                MailUI.showReadActions(plugin)
            end,
        }
    end
    for _row_index, row in ipairs(rows) do
        local meta = Mime.parse(row.raw)
        local subject = meta.subject ~= "" and meta.subject or _("（无主题）")
        if #subject > 60 then subject = subject:sub(1, 60) .. "…" end

        items[#items + 1] = {
            text = subject,
            mandatory = format_date(row.internal_date or meta.date),
            callback = function()
                MailUI.showMessage(plugin, account, row.uid, meta, row.folder)
            end,
        }
    end

    local more_menu
    local function close_more()
        if more_menu then
            UIManager:close(more_menu)
            more_menu = nil
        end
    end

    local action_items = {}
    action_items[#action_items + 1] = {
        text = _("移到回收站…"),
        callback = function()
            close_more()
            local delete_items = {}
            for _delete_index, row in ipairs(rows) do
                local meta = Mime.parse(row.raw)
                local subject = meta.subject ~= "" and meta.subject or _("（无主题）")
                delete_items[#delete_items + 1] = {
                    text = subject,
                    mandatory = format_date(row.internal_date or meta.date),
                    callback = function()
                        confirmDeleteFromList(row, subject)
                    end,
                }
            end
            UIManager:show(Menu:new{
                title = _("选择要移到回收站的邮件"),
                item_table = delete_items,
            })
        end,
    }
    local hidden_count = State.hidden_count()
    if hidden_count > 0 then
        action_items[#action_items + 1] = {
            text = string.format(_("恢复隐藏邮件（%d）"), hidden_count),
            callback = function()
                close_more()
                State.clear_hidden()
                inbox_cache = {}
                State.clear_inbox_cache(nil)
                MailUI.showInbox(plugin, true)
            end,
        }
    end
    action_items[#action_items + 1] = {
        text = _("选择文件夹"),
        callback = function()
            close_more()
            MailUI.showFolderDialog(plugin)
        end,
    }
    action_items[#action_items + 1] = {
        text = _("刷新"),
        callback = function()
            close_more()
            inbox_cache[cache_key] = nil
            State.clear_inbox_cache(cache_key)
            MailUI.showInbox(plugin, true)
        end,
    }
    action_items[#action_items + 1] = {
        text = string.format(_("切换账号（%d）"), #Config.list()),
        callback = function()
            close_more()
            MailUI.showAccountSwitcher(plugin)
        end,
    }
    action_items[#action_items + 1] = {
        text = _("账号设置"),
        callback = function()
            close_more()
            MailUI.showAccountDialog(plugin)
        end,
    }
    items[#items + 1] = {
        text = _("更多操作…"),
        callback = function()
            more_menu = Menu:new{
                title = _("收件箱操作"),
                item_table = action_items,
            }
            UIManager:show(more_menu)
        end,
    }

    local title_label = all_folders and _("全部文件夹") or Imap.decode_folder_name(account.folder or "INBOX")
    local menu = Menu:new{
        title = string.format("%s · %s（最近 %d 封）",
            _("收件箱"),
            title_label,
            #rows),
        subtitle = account.email or account.id or "",
        item_table = items,
    }
    if MailUI.active_inbox_menu then
        pcall(function() UIManager:close(MailUI.active_inbox_menu) end)
    end
    MailUI.active_inbox_menu = menu
    menu.covers_fullscreen = true
    attach_screenshot_gestures(menu, plugin)
    MailUI.install_simpleui_resume_guard(plugin)
    function menu:onResume()
        MailUI.onResume()
        return true
    end
    function menu:onSuspend()
        MailUI.onSuspend()
        return true
    end
    function menu:onClose()
        if menu._komail_closing then return true end
        menu._komail_closing = true

        local ok_hs, HS = pcall(require, "screens/sui_homescreen")
        local ok_fm, FM = pcall(require, "apps/filemanager/filemanager")

        -- SimpleUI Home alone can be closed by the menu-close path. Put a real
        -- FileManager window underneath first; even if Home immediately closes,
        -- the window stack still has a KOReader base screen and cannot quit.
        if ok_fm and FM and type(FM.showFiles) == "function" then
            local fm_ok = pcall(FM.showFiles, FM)
            logger.info("komail X base FM shown=", tostring(fm_ok),
                " instance=", tostring(FM.instance),
                " in_stack=", tostring(FM.instance and UIManager:isWidgetShown(FM.instance) or false))
        end

        MailUI.active_inbox_menu = nil
        UIManager:close(menu)

        if ok_hs and HS and type(HS.show) == "function" then
            local called, hs = pcall(HS.show)
            logger.info("komail X home after close called=", tostring(called),
                " widget=", tostring(hs),
                " shown=", tostring(hs and UIManager:isWidgetShown(hs) or false),
                " fm_in_stack=", tostring(FM and FM.instance and UIManager:isWidgetShown(FM.instance) or false))
            if called and hs and UIManager:isWidgetShown(hs) then
                return true
            end
        end

        if ok_fm and FM and FM.instance and UIManager:isWidgetShown(FM.instance) then
            return true
        end

        -- Last resort: keep a real window open instead of leaving zero dialogs.
        UIManager:show(Menu:new{
            title = _("KOMail"),
            item_table = {
                {
                    text = _("返回收件箱"),
                    callback = function() MailUI.showInbox(plugin, false) end,
                },
            },
        })
        return true
    end
    UIManager:show(menu)
end

local function showInbox(plugin, account, force)
    local cache_key = inbox_cache_key(account, account.limit or 20)
    local visible_limit = tonumber(account.limit) or 20
    local fetch_limit = math.min(100, visible_limit + State.hidden_count() + 10)
    local cached
    if not force then
        cached = inbox_cache[cache_key] or State.get_inbox_cache(cache_key)
    end
    if cached then
        local visible = count_visible_rows(account, cached.rows or {})
        if visible > 0 then
            logger.info("komail inbox cached rows=", tostring(#(cached.rows or {})),
                " visible=", tostring(visible), " (render cached immediately; no implicit network fetch)")
            inbox_cache[cache_key] = cached
            renderInbox(plugin, account, cached.rows)
            return
        end
        -- The cache has only hidden rows; fetch a fresh window.
    end

    whenOnline(function()
        UIManager:scheduleIn(0.1, function()
            local info = showBusy(_("正在连接邮箱…"))
            local function fetch_rows()
                local ok, rows, err
                if account.folder == "__ALL__" then
                    ok, rows, err = pcall(Imap.list_all, account, fetch_limit)
                else
                    ok, rows, err = pcall(Imap.list, account, fetch_limit)
                end
                return ok, rows, err
            end
            logger.info("komail inbox fetch start all=", tostring(account.folder == "__ALL__"))
            local ok, rows, err = fetch_rows()
            logger.info("komail inbox fetch done ok=", tostring(ok),
                " rows=", rows and tostring(#rows) or "nil", " err=", tostring(err))
            if not ok or not rows then
                -- A single retry recovers transient Wi-Fi/IMAP failures after
                -- resume or after a network switch.
                logger.info("komail inbox fetch retry")
                ok, rows, err = fetch_rows()
                logger.info("komail inbox fetch retry done ok=", tostring(ok),
                    " rows=", rows and tostring(#rows) or "nil", " err=", tostring(err))
            end
            hideBusy(info)

            if not ok then
                showInfo(friendlyError(rows), 8)
                return
            end
            if not rows then
                showInfo(friendlyError(err), 8)
                return
            end
            inbox_cache[cache_key] = { time = os.time(), rows = rows }
            State.set_inbox_cache(cache_key, rows)
            logger.info("komail inbox rows cached=", tostring(#rows))
            renderInbox(plugin, account, rows)
        end)
    end)
end

function MailUI.onSuspend()
    -- Never leave a transient toast (for example "已移到回收站") in the window
    -- stack when the device locks; it otherwise gets baked into the lockscreen
    -- image and can stay above the restored screen.
    if MailUI._active_info then
        pcall(function() UIManager:close(MailUI._active_info) end)
        MailUI._active_info = nil
    end

    -- The inbox stays in the window stack. On resume, the SimpleUI
    -- _resumeScreens guard below keeps it as the visible screen instead of
    -- reopening Homescreen above it.
    logger.info("komail inbox remains open for suspend")
end

function MailUI.onResume()
    local menu = MailUI.active_inbox_menu
    if not menu or not UIManager:isWidgetShown(menu) then return end
    -- The inbox is full-screen; repaint it as a whole on wake so its title bar
    -- is painted together with the rows instead of appearing seconds later.
    UIManager:scheduleIn(0.05, function()
        if MailUI.active_inbox_menu == menu and UIManager:isWidgetShown(menu) then
            UIManager:setDirty(menu, "full")
            UIManager:forceRePaint()
        end
    end)
end

function MailUI.install_simpleui_resume_guard(plugin)
    local sui
    local ok_core, core = pcall(require, "infra/sui_core")
    if ok_core and core and type(core.getLivePlugin) == "function" then
        sui = core.getLivePlugin()
    end
    if not sui and plugin and plugin.ui then
        sui = plugin.ui._simpleui_plugin
    end
    if not sui or sui._komail_resume_guard then return end
    local original = sui._resumeScreens
    if type(original) ~= "function" then return end
    sui._komail_resume_guard = true
    sui._resumeScreens = function(self, reader_active)
        local menu = MailUI.active_inbox_menu
        if menu and UIManager:isWidgetShown(menu)
            and UIManager:getTopmostVisibleWidget() == menu then
            logger.info("komail resume keeping inbox")
            UIManager:setDirty(menu, "full")
            UIManager:scheduleIn(0.05, function()
                if MailUI.active_inbox_menu == menu and UIManager:isWidgetShown(menu) then
                    UIManager:forceRePaint()
                end
            end)
            return
        end
        logger.info("komail resume deferring to SimpleUI (inbox not top)")
        return original(self, reader_active)
    end
    logger.info("komail SimpleUI resume guard installed on live plugin")
end

function MailUI.showInbox(plugin, force)
    if plugin then MailUI.last_plugin = plugin end
    local account = Config.load()
    if not Config.hasAccount(account) then
        showInfo(_("请先设置邮箱账号"), 3)
        MailUI.showAccountDialog(plugin, function()
            MailUI.showInbox(plugin, force)
        end)
        return
    end
    -- KOReader's Screensaver requires ReaderUI or FileManager.instance. When
    -- the inbox is launched from SimpleUI Home there is no reader and often no
    -- FileManager, so screensaver setup is skipped and the Kindle lockscreen
    -- keeps the inbox framebuffer. Create a hidden FileManager base first.
    local ok_fm, FM = pcall(require, "apps/filemanager/filemanager")
    if ok_fm and FM and not FM.instance and type(FM.showFiles) == "function" then
        pcall(FM.showFiles, FM)
        logger.info("komail base FileManager created for screensaver")
    end
    showInbox(plugin, account, force)
end

function MailUI.showFolderDialog(plugin)
    local account = Config.load()
    if not Config.hasAccount(account) then
        showInfo(_("请先设置邮箱账号"), 3)
        MailUI.showAccountDialog(plugin, function()
            MailUI.showFolderDialog(plugin)
        end)
        return
    end

    whenOnline(function()
        UIManager:scheduleIn(0.1, function()
            local info = showBusy(_("正在读取文件夹…"))
            local ok, entries, err = pcall(function()
                local conn, conn_err = Imap.connect(account)
                if not conn then return nil, conn_err end
                local logged, login_err = Imap.login(conn, account)
                if not logged then
                    Imap.logout(conn)
                    return nil, login_err
                end
                local folders, list_err = Imap.list_folders(conn)
                if not folders then
                    Imap.logout(conn)
                    return nil, list_err
                end
                local result = {}
                for _folder_index, raw in ipairs(folders) do
                    local count = 0
                    if Imap.select(conn, raw) then
                        local ids = Imap.search_all(conn)
                        if ids then count = #ids end
                    end
                    result[#result + 1] = { raw = raw, count = count }
                end
                Imap.logout(conn)
                return result
            end)
            hideBusy(info)
            if not ok or not entries then
                showInfo(friendlyError(not ok and entries or err), 8)
                return
            end

            local items = {}
            items[1] = {
                text = _("全部文件夹（最新，不含垃圾/已删除）") .. (account.folder == "__ALL__" and "  ★" or ""),
                callback = function()
                    account.folder = "__ALL__"
                    Config.save(account)
                    showInfo(_("已选择：全部文件夹"), 2)
                    UIManager:scheduleIn(0.3, function()
                        MailUI.showInbox(plugin)
                    end)
                end,
            }
            for _entry_index, entry in ipairs(entries) do
                if entry.count > 0 then
                    local display = Imap.decode_folder_name(entry.raw)
                    local current = entry.raw == (account.folder or "INBOX")
                    items[#items + 1] = {
                        text = string.format("%s  (%d)%s", display, entry.count, current and "  ★" or ""),
                        callback = function()
                            account.folder = entry.raw
                            Config.save(account)
                            showInfo(_("已选择：") .. display, 2)
                            UIManager:scheduleIn(0.3, function()
                                MailUI.showInbox(plugin)
                            end)
                        end,
                    }
                end
            end
            if #items == 0 then
                showInfo(_("没有非空文件夹"), 3)
                return
            end
            UIManager:show(Menu:new{
                title = _("选择收件箱文件夹（显示邮件数）"),
                item_table = items,
            })
        end)
    end)
end

function MailUI.showMessage(plugin, account, uid, header_meta, folder)
    if plugin then MailUI.last_plugin = plugin end
    local cached_path, cached_dir = Article.cached(uid, folder, account.id)
    logger.info("komail showMessage uid=", tostring(uid), " folder=", tostring(folder),
        " cached=", tostring(cached_path ~= nil))
    if cached_path then
        State.set_last({
            uid = uid,
            folder = folder,
            subject = header_meta.subject or _("（无主题）"),
            date = format_date(header_meta.date or ""),
            doc_path = cached_path,
            dir = cached_dir,
        })
        UIManager:scheduleIn(0.1, function()
            local open_ok, open_err = pcall(function()
                require("apps/reader/readerui"):showReader(cached_path)
            end)
            if not open_ok then showInfo(friendlyError(open_err), 8) end
        end)
        return
    end

    whenOnline(function()
        UIManager:scheduleIn(0.1, function()
            local info = showBusy(_("正在读取邮件…"))
            local ok, raw, err = pcall(Imap.body, account, uid, folder)
            hideBusy(info)
            logger.info("komail body done uid=", tostring(uid), " ok=", tostring(ok),
                " bytes=", raw and tostring(#raw) or "nil", " err=", tostring(err))

            if not ok then
                showInfo(friendlyError(raw), 8)
                return
            end
            if not raw then
                showInfo(friendlyError(err), 8)
                return
            end

            local doc_info = showBusy(_("正在生成阅读文档…"))
            local doc_ok, doc_path, _doc_dir, doc_err = pcall(Article.build, raw, header_meta, uid, folder, account.id)
            hideBusy(doc_info)
            logger.info("komail doc done uid=", tostring(uid), " ok=", tostring(doc_ok),
                " path=", tostring(doc_path), " err=", tostring(doc_err))
            if doc_ok and doc_path then
                State.set_last({
                    uid = uid,
                    folder = folder,
                    subject = header_meta.subject or _("（无主题）"),
                    date = format_date(header_meta.date or ""),
                    doc_path = doc_path,
                    dir = _doc_dir,
                })
                UIManager:scheduleIn(0.1, function()
                    local open_ok, open_err = pcall(function()
                        require("apps/reader/readerui"):showReader(doc_path)
                    end)
                    if not open_ok then
                        showInfo(friendlyError(open_err), 8)
                    end
                end)
                return
            end

            local ok_rich, rich = pcall(Rich.prepare, raw)
            if not ok_rich or not rich then
                rich = { text = (Mime.parse(raw).body or ""), dir = nil }
            end

            local title = header_meta.subject ~= "" and header_meta.subject or _("（无主题）")
            local plain_text = string.format("%s\n%s\n\n%s",
                header_meta.from ~= "" and ("发件人：" .. header_meta.from) or "",
                header_meta.date ~= "" and ("时间：" .. header_meta.date) or "",
                rich.text or "")

            local viewer
            local function cleanupRich()
                if rich.dir then
                    Rich.cleanup(rich.dir)
                    rich.dir = nil
                end
            end
            local function closeViewer()
                cleanupRich()
                if viewer then viewer:onClose() end
            end

            local function confirmDelete()
                local confirm
                confirm = ConfirmBox:new{
                    text = _("确定把这封邮件移到回收站吗？"),
                    ok_text = _("移到回收站"),
                    cancel_text = _("取消"),
                    ok_callback = function()
                        closeViewer()
                        showInfo(_("正在移到回收站…"), 2)
                        UIManager:scheduleIn(0.1, function()
                            local del_ok, del_res, del_err = pcall(Imap.trash_message, account, uid, folder)
                            if not del_ok then
                                showInfo(friendlyError(del_res), 8)
                            elseif not del_res then
                                showInfo(friendlyError(del_err), 8)
                            else
                                showInfo(_("已移到回收站"), 2)
                                State.unhide(folder, uid)
                                local last = State.get_last()
                                if last and last.folder == folder and tostring(last.uid) == tostring(uid) then
                                    State.remove_local_doc(last.dir)
                                    State.clear_last()
                                end
                                remove_row_from_inbox_cache(account, folder, uid)
                                State.clear_other_inbox_caches(inbox_cache_key(account, account.limit or 20))
                                clear_other_memory_inbox_caches(inbox_cache_key(account, account.limit or 20))
            clear_other_memory_inbox_caches(inbox_cache_key(account, account.limit or 20))
                                UIManager:scheduleIn(0.5, function()
                                    MailUI.showInbox(plugin, false)
                                end)
                            end
                        end)
                    end,
                    cancel_callback = function()
                        -- ConfirmBox closes itself after this callback.
                    end,
                }
                UIManager:show(confirm)
            end

            local buttons_table = {
                {
                    { text = _("移到回收站"), callback = confirmDelete },
                    { text = _("关闭"), callback = closeViewer },
                },
            }

            if rich.html_path then
                local prefix = string.format("<p>%s<br>%s</p><hr>",
                    util.htmlEscape("发件人：" .. (header_meta.from or "")),
                    util.htmlEscape("时间：" .. (header_meta.date or "")))
                viewer = TextViewer:new{
                    title = title,
                    file = rich.html_path,
                    text_format = "html",
                    text = prefix .. (rich.html or ""),
                    buttons_table = buttons_table,
                }
                local original_on_close = viewer.onClose
                function viewer:onClose()
                    cleanupRich()
                    return original_on_close(self)
                end
            else
                viewer = TextViewer:new{
                    title = title,
                    text = plain_text,
                    buttons_table = buttons_table,
                }
            end
            UIManager:show(viewer)
        end)
    end)
end

function MailUI.showReadActions(plugin)
    local account = Config.load()
    local last = State.get_last()
    if not last then
        showInfo(_("没有最近阅读的邮件"), 3)
        return
    end

    local function finish(message, hide_local)
        if hide_local then
            State.hide(last.folder, last.uid)
        else
            State.unhide(last.folder, last.uid)
            remove_row_from_inbox_cache(account, last.folder, last.uid)
            State.clear_other_inbox_caches(inbox_cache_key(account, account.limit or 20))
            clear_other_memory_inbox_caches(inbox_cache_key(account, account.limit or 20))
        end
        State.remove_local_doc(last.dir)
        State.clear_last()
        showInfo(message, 2)
        UIManager:scheduleIn(0.4, function()
            MailUI.showInbox(plugin, false)
        end)
    end

    local function run_action(action, success_message, hide_local)
        local confirm
        confirm = ConfirmBox:new{
            text = _("确定执行这个操作吗？"),
            ok_text = _("确定"),
            cancel_text = _("取消"),
            ok_callback = function()
                showInfo(_("正在处理…"), 2)
                UIManager:scheduleIn(0.1, function()
                    local ok, result, result_err = pcall(action)
                    if not ok then
                        showInfo(friendlyError(result), 8)
                    elseif not result then
                        showInfo(friendlyError(result_err), 8)
                    else
                        finish(success_message, hide_local)
                    end
                end)
            end,
            cancel_callback = function()
                -- ConfirmBox closes itself after this callback.
            end,
        }
        UIManager:show(confirm)
    end

    local items = {
        {
            text = _("重新打开"),
            callback = function()
                local f = io.open(last.doc_path or "", "rb")
                if not f then
                    showInfo(_("本地文档不存在"), 4)
                    return
                end
                f:close()
                local ok, open_err = pcall(function()
                    require("apps/reader/readerui"):showReader(last.doc_path)
                end)
                if not ok then showInfo(friendlyError(open_err), 8) end
            end,
        },
        {
            text = _("归档到“邮件归档”"),
            callback = function()
                run_action(function()
                    return Imap.archive_message(account, last.uid, last.folder)
                end, _("已归档"), false)
            end,
        },
        {
            text = _("移到回收站"),
            callback = function()
                run_action(function()
                    return Imap.trash_message(account, last.uid, last.folder)
                end, _("已移到回收站"), false)
            end,
        },
        {
            text = _("标记为已读并隐藏"),
            callback = function()
                run_action(function()
                    return Imap.mark_seen(account, last.uid, last.folder)
                end, _("已标记为已读并隐藏"), true)
            end,
        },
    }
    UIManager:show(Menu:new{
        title = _("上次阅读：") .. (last.subject or _("（无主题）")),
        item_table = items,
    })
end

function MailUI.showMoveFolderPicker(account, last, on_success)
    whenOnline(function()
        UIManager:scheduleIn(0.1, function()
            local info = showBusy(_("正在读取文件夹…"))
            local ok, folders, err = pcall(function()
                local conn, conn_err = Imap.connect(account)
                if not conn then return nil, conn_err end
                local logged, login_err = Imap.login(conn, account)
                if not logged then
                    Imap.logout(conn)
                    return nil, login_err
                end
                local list, list_err = Imap.list_folders(conn)
                Imap.logout(conn)
                return list, list_err
            end)
            hideBusy(info)
            if not ok or not folders then
                showInfo(friendlyError(not ok and folders or err), 8)
                return
            end

            local items = {}
            for _folder_index, raw in ipairs(folders) do
                if raw ~= last.folder then
                    local display = Imap.decode_folder_name(raw)
                    items[#items + 1] = {
                        text = display,
                        callback = function()
                            showInfo(_("正在移动…"), 2)
                            UIManager:scheduleIn(0.1, function()
                                local moved, result, move_err = pcall(
                                    Imap.move_to_folder, account, last.uid, last.folder, raw)
                                if not moved then
                                    showInfo(friendlyError(result), 8)
                                elseif not result then
                                    showInfo(friendlyError(move_err), 8)
                                else
                                    on_success()
                                end
                            end)
                        end,
                    }
                end
            end
            if #items == 0 then
                showInfo(_("没有其他文件夹"), 3)
                return
            end
            UIManager:show(Menu:new{
                title = _("移到文件夹"),
                item_table = items,
            })
        end)
    end)
end

function MailUI.showEndActions(reader_ui)
    local last = State.get_last()
    if not last then return false end
    local account = Config.load()
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog

    local function finish(message, hide_local)
        if hide_local then
            State.hide(last.folder, last.uid)
        else
            State.unhide(last.folder, last.uid)
            remove_row_from_inbox_cache(account, last.folder, last.uid)
            State.clear_other_inbox_caches(inbox_cache_key(account, account.limit or 20))
            clear_other_memory_inbox_caches(inbox_cache_key(account, account.limit or 20))
        end
        State.remove_local_doc(last.dir)
        State.clear_last()

        local plugin = MailUI.last_plugin
        if not plugin then
            local fm = package.loaded["apps/filemanager/filemanager"]
            fm = fm and fm.instance
            plugin = fm and fm["komail"]
        end
        if not plugin then
            showInfo(_("操作已完成，但无法重新打开收件箱，请从首页进入"), 6)
            return
        end

        showInfo(message, 2)
        UIManager:scheduleIn(0.2, function()
            reader_ui:onClose()
            UIManager:nextTick(function()
                MailUI.showInbox(plugin, false)
            end)
        end)
    end

    local function run_action(action, message, hide_local)
        UIManager:close(dialog)
        showInfo(_("正在处理…"), 2)
        UIManager:scheduleIn(0.1, function()
            local ok, result, result_err = pcall(action)
            if not ok then
                showInfo(friendlyError(result), 8)
            elseif not result then
                showInfo(friendlyError(result_err), 8)
            else
                finish(message, hide_local)
            end
        end)
    end

    local function close_reader()
        UIManager:close(dialog)
        UIManager:nextTick(function()
            reader_ui:onClose()
        end)
    end

    local buttons = {
        {
            {
                text = _("标记为已读并隐藏"),
                callback = function()
                    run_action(function()
                        return Imap.mark_seen(account, last.uid, last.folder)
                    end, _("已标记为已读并隐藏"), true)
                end,
            },
            {
                text = _("归档"),
                callback = function()
                    run_action(function()
                        return Imap.archive_message(account, last.uid, last.folder)
                    end, _("已归档"), false)
                end,
            },
        },
        {
            {
                text = _("移到文件夹…"),
                callback = function()
                    UIManager:close(dialog)
                    MailUI.showMoveFolderPicker(account, last, function()
                        finish(_("已移动"), false)
                    end)
                end,
            },
            {
                text = _("移到回收站"),
                callback = function()
                    run_action(function()
                        return Imap.trash_message(account, last.uid, last.folder)
                    end, _("已移到回收站"), false)
                end,
            },
        },
        {
            {
                text = _("返回文件浏览器"),
                callback = close_reader,
            },
        },
    }
    dialog = ButtonDialog:new{
        title = _("邮件已读完"),
        buttons = buttons,
    }
    UIManager:show(dialog)
    return true
end

function MailUI.installReaderHook(plugin)
    MailUI.last_plugin = plugin
    local ok, ReaderStatus = pcall(require, "apps/reader/modules/readerstatus")
    if not ok or not ReaderStatus
        or type(ReaderStatus.onEndOfBook) ~= "function"
        or ReaderStatus._komail_hook then
        return
    end
    ReaderStatus._komail_hook = true
    local Paths = require("komail.paths")
    local original = ReaderStatus.onEndOfBook
    function ReaderStatus:onEndOfBook(...)
        local path = self.document and self.document.file
        if path and path:sub(1, #Paths.documents) == Paths.documents
            and MailUI.showEndActions(self.ui) then
            return true
        end
        return original(self, ...)
    end
end

return MailUI
