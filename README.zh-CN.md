# KOMail 中文文档

KOMail 是一个 **KOReader 插件**，用于在电纸书上通过 IMAP 阅读和整理邮箱。
它主要针对 **QQ 邮箱**（`imap.qq.com:993`、SSL、授权码），也适用于标准 IMAP
服务器。

它不是 Kindle 原生应用。当前测试设备是 Kindle PaperWhite，运行目标是
KOReader。

- **项目状态**：1.0.1，已在真实设备测试
- **版本**：1.0.1
- **许可证**：[GNU GPL v3.0 only](LICENSE)
- **更新记录**：[CHANGELOG.md](CHANGELOG.md)
- **英文文档**：[README.md](README.md)
- **项目记录**：[PROJECT_zh.md](PROJECT_zh.md) · [English](PROJECT.md)

## 截图

| 收件箱 | 邮件阅读 |
|---|---|
| ![收件箱](screenshots/inbox.png) | ![邮件阅读](screenshots/mail-reading.png) |

![读完后操作](screenshots/end-actions.png)

## 功能

- 按服务器 `INTERNALDATE` 排序，而不是按 UID；
- 把邮件生成干净的 KOReader HTML 文档；
- 保留图片、表格、链接，去掉原邮件的固定宽度和脚本；
- GBK / GB2312 / GB18030 解码；
- 标记已读并隐藏、归档、移动到文件夹、移到回收站；
- 多账号，一次切换一个当前账号；
- 每个账号独立状态、缓存和文档；
- 支持 SimpleUI 首页快捷方式。

## 实现方法

- 纯 Lua KOReader 插件；
- LuaSocket/LuaSec 实现 IMAP over SSL；
- MIME 解析、RFC 2047 头部和 GBK 系编码处理；
- 清洗 HTML 并生成持久阅读文档；
- LuaSettings 保存账号和每账号状态；
- 使用 KOReader `Menu`、`InfoMessage`、`ReaderUI`、`ReadHistory` 和 SimpleUI
  API；
- 只使用运行时包装/守卫，不修改 KOReader 核心源码。

生成的文档：

```text
documents/<account-id>/<folder>_<uid>/
  mail.html
  images/
  message.eml
```

生成的 `mail.html` 会被过滤，不进入 KOReader History。

## 功能边界

支持：

- 收信、列表、阅读；
- 多账号切换；
- 标记已读并隐藏；
- 归档、移动文件夹、移到回收站；
- 文档和收件箱缓存；
- SimpleUI 快捷方式。

不支持：

- 发信；
- 下载附件；
- 所有账号合并收件箱；
- OAuth；
- 永久删除（只提供“移到回收站”）；
- 完全忠实还原营销 HTML；
- 后台 IDLE/推送。

## 数据布局

```text
plugins/komail.koplugin/
├── data/
│   ├── accounts.lua                 账号 + 当前账号 id（明文）
│   ├── accounts/<account-id>/state.lua
│   └── tmp/                         临时构建文件
├── documents/<account-id>/          生成的邮件文档
├── icons/email.svg
├── komail/                          Lua 模块
├── screenshots/
├── PROJECT.md
├── PROJECT_zh.md
├── README.md
└── README.zh-CN.md
```

每个账号有独立的隐藏/已读标记、上次阅读、收件箱缓存和文档目录。

## 安装

从[最新 Release](https://github.com/Guaderxx/komail.koplugin/releases/latest)
下载 `komail.koplugin-v1.0.1.zip`，解压到 KOReader 的 `plugins/` 下，最终目录为：

```text
koreader/plugins/komail.koplugin/
```

也可以直接复制源码中的插件目录。

重启 KOReader，在：

```text
工具 → 邮件
```

或 SimpleUI 的“邮件”快捷方式打开。

### QQ 邮箱

1. QQ 邮箱网页设置开启 IMAP；
2. 生成 16 位授权码，不使用 QQ 登录密码；
3. 在 **收件箱 → 更多操作… → 账号设置** 填写：
   - 邮箱地址；
   - 授权码；
   - `imap.qq.com`；
   - 端口 `993`；
   - 文件夹 `INBOX`。

QQ 子文件夹（如“其他文件夹/邮件归档”）用：

```text
收件箱 → 更多操作… → 选择文件夹
```

## 多账号

**收件箱 → 更多操作… → 切换账号（N）**：

- `★` 表示当前账号；
- 可以切换账号；
- 可以添加账号；
- 可以删除当前账号及其状态、缓存和文档。

账号之间完全隔离，不是合并收件箱。

## 操作语义

| 操作 | 服务器 | 本地 |
|---|---|---|
| 标记为已读并隐藏 | 设置 `\Seen` | 加隐藏标记，删本地文档 |
| 归档 | 复制/移动到归档，目标设为 `\Seen` | 删文档，不加隐藏标记 |
| 移到文件夹 | 复制/移动并验证目标 UID | 删文档，不加隐藏标记 |
| 移到回收站 | 移到 `Deleted Messages` | 删文档，不加隐藏标记 |

只有目标 UID 验证成功后才删除源邮件。界面唯一删除入口是“移到回收站”。

## 注意事项

- **TLS**：LuaSec 使用 `verify = "none"`，连接加密但不校验证书和主机名；
  只建议在可信家庭 Wi-Fi 使用，公共网络有中间人风险。
- **凭据**：账号和授权码明文保存在 `data/accounts.lua`。
- **缓存**：收件箱优先显示缓存，点“刷新”才联网；首次打开邮件才生成文档。
- **History**：生成邮件不会进入 KOReader 历史。
- **KOReader 更新**：插件依赖内部 UI/SimpleUI API；大版本升级后需要重新测试
  打开、恢复、X、截图和 History 过滤。
- **不改核心**：所有钩子都是运行时包装。

## 运行环境

```text
KOReader v2026.07.2
Kindle PaperWhite 6
armv7l，1272 × 1696
SimpleUI
QQ Mail IMAP over SSL
```

依赖 KOReader 自带的 LuaJIT、LuaSocket/LuaSec/ltn12、LuaSettings 和 UI 组件；
远程图片预取使用 Kindle 固件 `curl`。不需要 Python、Node.js、VPS 或服务端。

## 测试

`tests/` 只用于本地开发，不安装到设备。

```sh
cd /mnt/us/koreader
./luajit -e "assert(loadfile('plugins/komail.koplugin/main.lua'))"
```

## 项目记录

主要实现由 DeepSeek Harness 的 `deepseek-flash` agent 完成；项目所有者提供需求、
测试设备和验收。耗时、token 和费用见 [PROJECT_zh.md](PROJECT_zh.md)。

## 许可证

KOMail 是自由软件，使用 **GNU General Public License v3.0 only**
（`GPL-3.0-only`）许可证。

Copyright (C) 2026 Guaderxx。

完整文本见 [LICENSE](LICENSE)。
