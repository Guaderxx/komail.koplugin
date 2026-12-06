local WidgetContainer = require("ui/widget/container/widgetcontainer")
local MailUI = require("komail.ui")
local Config = require("komail.config")
local _ = require("gettext")

local KOMail = WidgetContainer:extend{
    name = "komail",
    is_doc_only = false,
}

function KOMail:init()
    self.ui.menu:registerToMainMenu(self)
    pcall(function() MailUI.installHistoryFilter() end)
    pcall(function() MailUI.installReaderHook(self) end)
    pcall(function()
        local Dispatcher = require("dispatcher")
        Dispatcher:registerAction("komail_open_inbox", {
            category = "none",
            event = "KOMailOpenInbox",
            title = _("邮件：打开收件箱"),
            general = true,
        })
    end)
end

function KOMail:launch()
    MailUI.showInbox(self)
end

function KOMail:onSuspend()
    MailUI.onSuspend()
end

function KOMail:onKOMailOpenInbox()
    self:launch()
    return true
end

function KOMail:addToMainMenu(menu_items)
    menu_items.komail = {
        text = _("邮件"),
        sorting_hint = "tools",
        sub_item_table = {
            {
                text = _("收件箱"),
                callback = function()
                    MailUI.showInbox(self)
                end,
            },
            {
                text = _("切换账号"),
                callback = function()
                    MailUI.showAccountSwitcher(self)
                end,
            },
            {
                text = _("账号设置"),
                callback = function()
                    MailUI.showAccountDialog(self)
                end,
            },
            {
                text = _("选择收件箱文件夹"),
                callback = function()
                    MailUI.showFolderDialog(self)
                end,
            },
        },
    }
end

function KOMail:getAccount()
    return Config.load()
end

return KOMail
