# KOMail Project Record

## Status

KOMail **1.0.1** is the current public release, distributed under the
**GNU General Public License v3.0 only**. It has been exercised on a real
Kindle PaperWhite 6 with QQ Mail: inbox reading, mark-read/hide, archive, trash,
multi-account switching, sleep/resume, lock screen and History filtering.

## Purpose

KOMail gives an e-ink reader a focused IMAP mailbox workflow: read the latest
mail, render it as a clean KOReader document, and organize it on the server. It
is intentionally not a general mail client; it does not send mail or handle
attachments.

## Authorship

- Implementation, debugging, documentation and Git cleanup: DeepSeek Harness
  `deepseek-flash` agent.
- Requirements, test device, on-device acceptance and feedback: project owner.

## Timeline

Recorded as of **2026-12-06 12:14 +08:00**:

```text
first project session: 2026-12-05 19:01:59 +08:00
last recorded event:   2026-12-06 12:14:00 +08:00
calendar span:         about 17 h 12 min
active interaction:    about 7 h 10 min
```

“Active” is the sum of adjacent activity gaps of at most 30 minutes. It excludes
the overnight break and is not desk time.

## Token usage and estimated cost

Session records for the project period:

```text
uncached input:     1,990,369
cached input:     586,429,568
output:               961,804
total:            589,381,741
```

Estimated with DeepSeek Flash off-peak pricing (USD per 1M tokens):

```text
uncached input  $0.15/M  ≈ $0.30
cached input    $0.003/M ≈ $1.76
output          $0.60/M  ≈ $0.58
total                    ≈ $2.63
```

Approximately **¥19** at 1 USD ≈ 7.2 CNY.

Notes:

- This is a pure token estimate from local session records.
- The project period fell in DeepSeek's off-peak windows (weekday UTC
  01:00–04:00 / 06:00–10:00 excluded; weekends off-peak).
- It excludes DSH subscription/markup.
- Actual billing may differ slightly due to cache accounting and the last few
  records.
- Pricing reference: <https://api-docs.deepseek.com/quick_start/pricing/>.

## Test environment

```text
KOReader: v2026.07.2
Device:   Kindle PaperWhite 6
Arch:     armv7l
Display:  1272 × 1696
Shell:    SimpleUI
Mail:     QQ Mail IMAP over SSL
Host:     imap.qq.com:993
Auth:     QQ authorization code
```

Runtime dependencies are KOReader's LuaJIT, LuaSocket, LuaSec, ltn12,
LuaSettings and UI modules. Remote image prefetch uses the Kindle firmware
`curl`. No Python, Node.js, VPS or external service is required.

## Implementation

- minimal IMAP client over LuaSecure sockets;
- MIME/RFC 2047 parsing and GBK/GB2312/GB18030 decoding;
- HTML sanitization and persistent document generation;
- per-account LuaSettings state and account-scoped document paths;
- KOReader UI/ReaderUI/ReadHistory/SimpleUI integration;
- runtime guards and filters, no KOReader core source edits.

## Repository

```text
komail.koplugin/
├── komail/          Lua modules
├── icons/           plugin icon
├── screenshots/     documentation screenshots
├── tests/           local-only tests
├── README.md        English documentation
├── README.zh-CN.md  Chinese documentation
├── PROJECT.md       this record
└── PROJECT_zh.md    Chinese record
```

## Notes

- TLS certificate/hostname verification is disabled; use trusted networks.
- Account authorization codes are stored in plaintext inside the plugin.
- Generated mail documents are filtered from KOReader History.
- KOReader/SimpleUI internal APIs may require a compatibility fix after a major
  update.

## License

GNU General Public License v3.0 only (`GPL-3.0-only`).
Copyright (C) 2026 Guaderxx. See [LICENSE](LICENSE).

## Documentation

- [README.md](README.md) / [README.zh-CN.md](README.zh-CN.md)
- [screenshots/README.md](screenshots/README.md)
