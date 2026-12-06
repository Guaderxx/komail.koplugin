# Changelog

## v1.0.1 — 2026-12-06

License and metadata release.

- Added the GNU General Public License v3.0 only (`GPL-3.0-only`).
- Added the `LICENSE` file and copyright notice.
- Updated version metadata and documentation.
- No functional code changes.

## v1.0.0 — 2026-12-06

First public release.

### Highlights

- Multi-account IMAP mailbox reader for KOReader.
- QQ Mail defaults (`imap.qq.com:993`, SSL, authorization code).
- Clean e-ink HTML documents with images, tables and clickable links.
- Inbox cache and per-account generated-document cache.
- Mark read and hide, archive, move to folder and move to server trash.
- Per-account state, cache and document isolation.
- SimpleUI home shortcut; History filtering; sleep/resume and lock-screen guards.

### Package

- Release asset: `komail.koplugin-v1.0.0.zip`
- Install by extracting it under `koreader/plugins/`; the plugin directory must
  be `komail.koplugin/`.

### Notes

- TLS certificate/hostname verification is disabled; use trusted networks only.
- Account authorization codes are stored in plaintext inside the plugin data.
- Sending mail, attachments, OAuth, merged inboxes and permanent delete are out
  of scope.

### Links

- Repository: <https://github.com/Guaderxx/komail.koplugin>
- English documentation: [README.md](README.md)
- Chinese documentation: [README.zh-CN.md](README.zh-CN.md)
