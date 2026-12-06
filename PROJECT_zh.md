# KOMail 项目记录

## 项目状况

KOMail **1.0.1** 是当前公开版本，使用 **GNU GPL v3.0 only** 许可证。已在真实
Kindle PaperWhite 6 + QQ 邮箱上验证收件箱阅读、标记已读并隐藏、归档、回收站、
多账号切换、休眠恢复、锁屏和 History 过滤。

## 项目目的

KOMail 为电纸书提供一条专注的 IMAP 邮箱工作流：阅读最新邮件，把邮件渲染成
干净的 KOReader 文档，并在服务器上整理邮件。它不是通用邮件客户端，不发信，
不处理附件。

## 作者与分工

- 实现、调试、文档与 Git 整理：DeepSeek Harness 的 `deepseek-flash` agent；
- 需求、测试设备、设备验收与反馈：项目所有者。

## 时间

统计截至 **2026-12-06 12:14 +08:00**：

```text
首次项目会话：2026-12-05 19:01:59 +08:00
最后记录时间：2026-12-06 12:14:00 +08:00
日历跨度：约 17 小时 12 分
活跃交互：约 7 小时 10 分
```

“活跃”按相邻操作间隔不超过 30 分钟累计，不含约 10 小时的夜间中断，不是连续
坐在设备前的时间。

## Token 与费用估算

项目期间的会话记录：

```text
未命中缓存输入：  1,990,369
命中缓存输入：  586,429,568
输出：              961,804
总计：          589,381,741
```

按 DeepSeek Flash 非高峰价格估算（USD / 百万 tokens）：

```text
未命中缓存输入  $0.15/M  ≈ $0.30
命中缓存输入    $0.003/M ≈ $1.76
输出            $0.60/M  ≈ $0.58
合计                     ≈ $2.63
```

折合人民币约 **¥19**（按 1 USD ≈ 7.2 CNY 粗算）。

说明：

- 这是基于本地会话记录的纯 token 估算；
- 项目时间都落在 DeepSeek 非高峰时段；
- 不含 DSH 订阅或加价；
- 实际账单可能因缓存统计和最后几条记录略有差异；
- 价格参考：<https://api-docs.deepseek.com/quick_start/pricing/>。

## 运行和测试环境

```text
KOReader: v2026.07.2
设备:     Kindle PaperWhite 6
架构:     armv7l
屏幕:     1272 × 1696
系统 UI:  SimpleUI
邮箱:     QQ Mail IMAP over SSL
服务器:   imap.qq.com:993
认证:     QQ 授权码
```

运行时依赖 KOReader 自带的 LuaJIT、LuaSocket、LuaSec、ltn12、LuaSettings 和
UI 组件；远程图片预取使用 Kindle 固件 `curl`。不需要 Python、Node.js、VPS
或外部服务。

## 实现方法

- 基于 LuaSecure socket 的轻量 IMAP 客户端；
- MIME / RFC 2047 解析和 GBK/GB2312/GB18030 解码；
- HTML 清洗与持久文档生成；
- 每账号 LuaSettings 状态和账号级文档路径；
- KOReader UI/ReaderUI/ReadHistory/SimpleUI 集成；
- 仅运行时守卫和过滤，不修改 KOReader 核心源码。

## 仓库结构

```text
komail.koplugin/
├── komail/          Lua 模块
├── icons/           插件图标
├── screenshots/     文档截图
├── tests/           本地测试
├── README.md        英文文档
├── README.zh-CN.md  中文文档
├── PROJECT.md       英文项目记录
└── PROJECT_zh.md    本文件
```

## 注意事项

- TLS 不校验证书和主机名，请只在可信网络使用；
- 账号授权码明文保存在插件内；
- 生成的邮件文档会从 KOReader History 中过滤；
- KOReader/SimpleUI 内部 API 在大版本升级后可能需要兼容修复。

## 许可证

GNU General Public License v3.0 only（`GPL-3.0-only`）。
Copyright (C) 2026 Guaderxx。完整文本见 [LICENSE](LICENSE)。

## 文档

- [README.md](README.md) / [README.zh-CN.md](README.zh-CN.md)
- [screenshots/README.md](screenshots/README.md)
