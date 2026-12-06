# KOMail

KOMail is a **KOReader plugin** for reading and organizing an IMAP mailbox on an
e-ink reader. It was built for **QQ Mail** (`imap.qq.com:993`, SSL, QQ
authorization code), but works with standard IMAP servers.

It is not a Kindle application. The current test device is a Kindle PaperWhite,
but the runtime target is KOReader.

- **Status**: 1.0.1; tested on a real device
- **Version**: 1.0.1
- **License**: [GNU GPL v3.0 only](LICENSE)
- **Release notes**: [CHANGELOG.md](CHANGELOG.md)
- **Chinese documentation**: [README.zh-CN.md](README.zh-CN.md)
- **Project record**: [PROJECT.md](PROJECT.md) · [中文](PROJECT_zh.md)

## Screenshots

| Inbox | Reading |
|---|---|
| ![Inbox](screenshots/inbox.png) | ![Mail reading](screenshots/mail-reading.png) |

![End-of-mail actions](screenshots/end-actions.png)

## What it does

- Lists the newest visible mail by server `INTERNALDATE`, not by UID.
- Opens mail as a clean KOReader HTML document with readable text, images,
  tables, links and no fixed-width marketing layout.
- Supports reading and organizing: mark read and hide, archive, move to a
  folder, move to the server trash.
- Supports several IMAP accounts with an explicit active-account switch.
- Keeps a per-account inbox cache and generated-document cache.
- Works with SimpleUI Home and the KOReader file manager.

## Implementation

The plugin is pure Lua on top of KOReader:

- IMAP over LuaSocket/LuaSec, with literal handling and UID operations;
- MIME parsing, RFC 2047 headers, GBK/GB2312/GB18030 decoding;
- HTML sanitization and persistent document generation;
- LuaSettings for accounts and per-account state;
- KOReader `Menu`, `InfoMessage`, `ReaderUI`, `ReadHistory` and SimpleUI APIs;
- runtime guards/patches only; no KOReader core source files are modified.

Generated documents use:

```text
documents/<account-id>/<folder>_<uid>/
  mail.html
  images/
  message.eml
```

The plugin filters these generated `mail.html` documents out of KOReader's
History so they do not appear as blank `mail` entries.

## Feature boundaries

Supported:

- receive/list/read mail;
- multiple accounts, one active at a time;
- mark read and hide locally;
- archive, move to folder, move to server trash;
- generated reading documents and local cache;
- SimpleUI home shortcut.

Not supported:

- sending mail;
- attachments;
- a merged all-accounts inbox;
- OAuth/provider APIs;
- permanent delete (only **移到回收站** is exposed);
- faithful rendering of arbitrary marketing HTML;
- background IDLE/push.

## Data layout

```text
plugins/komail.koplugin/
├── data/
│   ├── accounts.lua                 accounts + active account id (plaintext)
│   ├── accounts/<account-id>/state.lua
│   └── tmp/                         build scratch space
├── documents/<account-id>/          generated mail documents
├── icons/email.svg
├── komail/                          Lua modules
├── screenshots/
├── PROJECT.md
├── PROJECT_zh.md
├── README.md
└── README.zh-CN.md
```

Each account has separate hidden/read markers, last-read row, inbox cache and
documents. Nothing account-specific is shared between accounts.

## Install

Download `komail.koplugin-v1.0.1.zip` from the
[latest release](https://github.com/Guaderxx/komail.koplugin/releases/latest)
and extract it under KOReader's `plugins/` directory, so the final path is:

```text
koreader/plugins/komail.koplugin/
```

Alternatively, copy the plugin directory from a source checkout.

Restart KOReader. Open:

```text
Tools → 邮件
```

or the SimpleUI **邮件** shortcut.

### QQ Mail

1. Enable IMAP in QQ Mail web settings.
2. Generate a 16-character authorization code; do not use the QQ password.
3. Open **收件箱 → 更多操作… → 账号设置** and enter:
   - email address;
   - authorization code;
   - server `imap.qq.com`;
   - port `993`;
   - folder `INBOX`.

Use **收件箱 → 更多操作… → 选择文件夹** for QQ folders such as
`其他文件夹/邮件归档`.

## Accounts

**收件箱 → 更多操作… → 切换账号（N）**:

- `★` marks the active account;
- select another account to switch;
- add an account;
- delete the current account and its state/cache/documents.

Accounts are isolated, not merged into one inbox.

## Operation semantics

| Action | Server | Local |
|---|---|---|
| 标记为已读并隐藏 | set `\Seen` | add hidden key, remove document |
| 归档 | copy/move to archive, set target `\Seen` | remove document, no hidden key |
| 移到文件夹 | copy/move and verify target UID | remove document, no hidden key |
| 移到回收站 | move to `Deleted Messages` | remove document, no hidden key |

Source mail is deleted only after the destination UID is verified. The only
user-facing delete action is **移到回收站**.

## Notes

- **TLS**: LuaSec uses `verify = "none"`; the connection is encrypted but the
  certificate and hostname are not validated. Use only on a trusted home
  network. On public Wi-Fi, an active MITM could capture the QQ authorization
  code or mail.
- **Credentials**: account passwords and authorization codes are stored in
  plaintext in `data/accounts.lua`.
- **Cache**: opening the inbox renders cached rows immediately; **刷新** performs
  a network refresh. Generating a document happens on first open.
- **History**: generated mail documents are filtered from KOReader History.
- **KOReader updates**: the plugin uses internal KOReader/SimpleUI APIs. After a
  major update, retest opening, resume, X, screenshots and History filtering.
- **No core edits**: all hooks are runtime-only.

## Environment

```text
KOReader v2026.07.2
Kindle PaperWhite 6
armv7l, 1272 × 1696
SimpleUI
QQ Mail IMAP over SSL
```

Requires KOReader's LuaJIT, LuaSocket/LuaSec/ltn12, LuaSettings and UI modules.
Remote image prefetch uses Kindle firmware `curl`. No Python, Node.js, VPS or
service is required.

## Development and tests

`tests/` is local-only and is not installed on the device.

```sh
cd /mnt/us/koreader
./luajit -e "assert(loadfile('plugins/komail.koplugin/main.lua'))"
```

## Project record

Implemented primarily by the DeepSeek Harness `deepseek-flash` agent; the
project owner supplied requirements, the test device and acceptance testing.
Time, token usage and cost are recorded in [PROJECT.md](PROJECT.md).

## License

KOMail is free software licensed under the **GNU General Public License v3.0
only** (`GPL-3.0-only`).

Copyright (C) 2026 Guaderxx.

See [LICENSE](LICENSE) for the full text.
