![LLMeter](docs/assets/cover.svg)

# LLMeter

A macOS menu-bar app that shows AI usage for the tools its author uses:
Muse, DeepSeek (through a Claude agent harness), Gemini (desktop app),
and Google Antigravity IDE. Click the menu-bar item to open the panel.

Requires macOS 14 or later.

## What it shows

The panel has two sections, because the four providers do not report
usage the same way:

- **Token counts (today / last 7 days / last 30 days)** for the two
  providers whose usage can be counted locally: DeepSeek and
  Antigravity. Each row shows total tokens, share of the countable
  total, and input/output details. The header total covers only these
  two providers.
- **Subscription and balance rings (current values)** for Muse quota
  used, Gemini quota used, Antigravity quota remaining, and the
  DeepSeek account balance. The balance ring's arc is the balance
  divided by a budget you set in Settings (default ¥100).

The menu bar shows today's countable token total next to a gauge icon.
The panel refreshes on launch, every 5 minutes, and from the refresh
button in its footer.

If a token row shows 0, open Settings and read the diagnostics
section: it shows what the latest scan found — which DeepSeek
source was counted and how many CC Switch rows were found/used,
which directories exist, how many log/database files were found,
the model names present in the Claude logs, and how many
Antigravity rows decoded.
A button copies the same summary as plain text. Diagnostics contain
counts, home-relative paths, and model names only, no conversation
content.

## Where the numbers come from

| Provider | Source | What is read |
| --- | --- | --- |
| DeepSeek | `~/.cc-switch/cc-switch.db` (preferred), else `~/.claude/projects/**/*.jsonl`, `~/.config/claude/projects/**/*.jsonl` | From CC Switch's `proxy_request_logs` (opened read-only): request id, model/provider, token counts, status, and timestamp of rows whose model or provider id contains "deepseek"; failed (status >= 400) and zero-token rows are dropped. This covers DeepSeek running inside Claude Code through CC Switch, where the Claude logs record only the mapped Claude alias. When CC Switch has no usable DeepSeek rows, the Claude JSONL logs are used instead: records whose model name contains "deepseek", deduplicated by message id + request id. Only one source is counted, never both. If Claude Code runs DeepSeek exclusively, turn on "Claude Code 用量计入 DeepSeek" in Settings instead: every Claude Code log record (except `<synthetic>` placeholders) then counts as DeepSeek, alias model names included, and CC Switch records are ignored so nothing is counted twice. Leave it off if Claude Code also runs other providers, since their records would be counted as DeepSeek too. |
| Antigravity IDE | `~/.gemini/antigravity-ide/conversations/*.db`, `~/.gemini/antigravity/conversations/*.db` | The `steps` table, planner-response rows only: timestamp and usage counts from the `metadata` blob. These databases use WAL mode, which a plain read-only open cannot always read, so each database (with its `-wal`/`-shm` sidecars) is copied to a temporary directory, the copy is queried, and the copy is deleted right after; the originals are never modified. |
| Muse, Gemini | Manual entry in Settings | Quota percent used and a reset note. Neither exposes a public usage API or local token records, so v0.1 does not pretend to measure them. |
| Antigravity quota | Manual entry in Settings | Quota percent remaining. |
| DeepSeek balance | DeepSeek API (optional) or manual entry | `GET https://api.deepseek.com/user/balance`. DeepSeek reports balance only; there is no usage-history API, so token counts come from the local logs above. |

Daily totals are archived as JSON in
`~/Library/Application Support/LLMeter/archive.json` (aggregated
numbers only), merged with each fresh scan, so history survives source
log rotation — Claude Code deletes transcripts after 30 days by
default.

## Privacy

- Only usage numbers, timestamps, model names and record ids are read.
  Conversation text is never read, stored, or logged; the Antigravity
  `step_payload` column and CC Switch's `error_message`/`session_id`
  columns are not selected at all. The CC Switch database is opened
  read-only; Antigravity databases are copied to the system temp
  directory for the duration of a scan and the copy is deleted
  immediately after (the copy contains conversation data, but only
  usage numbers are read from it).
- The only network request is the optional DeepSeek balance query,
  made only when you have saved an API key. The key is stored in the
  macOS Keychain, not in preferences or files.
- No analytics, no accounts, no other network calls.

## Build and run

You need Xcode or the Xcode Command Line Tools (`xcode-select --install`).

```sh
swift test            # run the domain and data tests
swift run             # run the app from the package
./scripts/build-app.sh
open build/LLMeter.app
```

`build-app.sh` assembles `build/LLMeter.app` (menu-bar only, no Dock
icon) and ad-hoc signs it. There is no Apple Developer ID signature or
notarization yet, so on first launch Gatekeeper will block it:
right-click the app and choose **Open**, or allow it under
System Settings → Privacy & Security. The bundle identifier is
`com.jiawenli9411.llmeter`. The app icon (one ring, four arcs) has
its vector master at `docs/assets/icon.svg`; the iconset PNGs are
generated from it by `scripts/generate-iconset.sh` (run
automatically by `build-app.sh` when missing) and turned into
`AppIcon.icns` with `iconutil`, so no PNGs are stored in the
repository. The cover image above is `docs/assets/cover.svg`
(1280×640); the GitHub social preview image is uploaded manually
in the repository settings. Note: the DeepSeek API key is stored
in the Keychain under the bundle identifier, so if that identifier
ever changes, the key has to be entered once more in Settings.

## Architecture

A modular monolith in one Swift Package: a pure `LLMeterDomain`
(models, rules, protocols), `LLMeterData` owning all I/O as
per-provider slices, `LLMeterPresentation` with the SwiftUI views and
view models (it depends on Domain only), and the app target as the
composition root. Target boundaries enforce the dependency
direction. Details, the refresh data flow, and how to add a provider
are in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Limitations

- Muse, Gemini and Antigravity quota percentages are manual entries
  in v0.1. They are only as current as your last edit in Settings.
- Antigravity's older encrypted `.pb` conversations are not read; only
  SQLite `.db` conversations count. The usage fields inside the
  database are an undocumented protobuf schema, decoded by field
  number; if Google changes it, counts may stop until the decoder is
  updated.
- DeepSeek token counts cover usage recorded on this Mac: CC Switch
  request records when present (including DeepSeek inside Claude
  Code), otherwise Claude agent harness logs — or, with the
  alias-attribution setting on, all Claude Code log records. Calls made from other
  machines, or tools that leave neither record, are not counted;
  the balance, when the API key is configured, is account-wide.
- Counts are taken from the providers' own local records. They are
  suitable for watching your own usage, not for billing disputes.

## Roadmap

- Automatic quota sources for Muse / Gemini / Antigravity if a stable
  local or public source appears.
- Per-model breakdown for Antigravity.
- Cost estimates with an editable price table.
- Signed and notarized releases.

## License

MIT. See [LICENSE](LICENSE).

---

## 简体中文

LLMeter 是一个 macOS 菜单栏应用，显示作者日常使用的四家 AI 工具的
用量：Muse、DeepSeek（通过 Claude 代理）、Gemini（桌面应用）和
Google Antigravity IDE。点击菜单栏图标打开面板。需要 macOS 14 或更高版本。

面板分两部分，因为四家的用量口径不同：

- **Token 统计（今日 / 近 7 天 / 近 30 天）**：只统计能在本机数清的
  DeepSeek 和 Antigravity，显示总 token、占可统计用量的比例和
  输入/输出明细。标题旁的合计只包含这两家。
- **订阅与余额圆环（当前值）**：Muse 额度已用、Gemini 额度已用、
  Antigravity 配额剩余、DeepSeek 账户余额。余额圆环的弧长是余额除以
  设置里的预算（默认 ¥100）。

数据来源：DeepSeek 优先读本机 CC Switch 的请求记录
（`~/.cc-switch/cc-switch.db`，只读打开；覆盖在 Claude Code 里通过
CC Switch 使用 DeepSeek 的情况，此时 Claude 日志里只有映射后的
Claude 别名），没有可用记录时改读 Claude 代理的会话日志
（`~/.claude/projects/` 等）中模型名为 deepseek 的用量记录并去重，
两个来源只计一个。如果 Claude Code 只使用 DeepSeek，可在设置里开启
“Claude Code 用量计入 DeepSeek”：Claude Code 日志记录（除
`<synthetic>` 占位行外）将全部计入 DeepSeek，包括映射后的别名模型名，
同时忽略 CC Switch 记录以免双计；Claude Code 还使用其他供应商时不要
开启，否则那些记录也会算进 DeepSeek；
Antigravity 读本机 IDE 对话数据库
（`~/.gemini/antigravity-ide/conversations/*.db`）中每次生成的用量
数字；这类数据库是 WAL 模式，只读打开可能失败，所以每次扫描先把
数据库连同 `-wal`/`-shm` 文件复制到系统临时目录，查完立即删除
副本，原文件不修改。Muse、Gemini 和 Antigravity 配额没有
公开的用量接口，v0.1 中在设置里手动填写。DeepSeek 余额可选填 API
密钥后从官方接口读取，密钥保存在钥匙串中；不填则使用手动余额。

隐私：只读取用量数字、时间和模型名，不读取或保存对话内容
（Antigravity 的临时副本含对话数据，仅在扫描期间存在于系统临时
目录，查完即删）。唯一的
网络请求是保存了密钥时的 DeepSeek 余额查询。每日合计保存在本机
`~/Library/Application Support/LLMeter/archive.json`，避免日志轮转后
历史丢失。

如果 token 显示为 0，打开设置看“诊断”一节：它显示最近一次扫描找到
的内容——DeepSeek 当前来源和 CC Switch 行数、目录是否存在、
日志/数据库文件数量、Claude 日志里实际的模型名、Antigravity 解码
的行数，并可一键复制为纯文本。诊断信息只包含计数、相对主目录的
路径和模型名，不含对话内容。

构建与运行（需要 Xcode 或命令行工具）：

```sh
swift test
swift run
./scripts/build-app.sh
open build/LLMeter.app
```

打包出的应用只有临时签名、未经公证，首次打开会被 Gatekeeper 拦截，
右键选择“打开”或在系统设置的“隐私与安全性”中允许即可。

架构：单 Swift Package 的模块化单体。`LLMeterDomain` 是纯模型、
规则与协议，`LLMeterData` 按提供方分片并独占全部 I/O，
`LLMeterPresentation` 是 SwiftUI 视图与 ViewModel（只依赖 Domain），
应用 target 只负责组装注入。细节见
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。

已知限制：额度百分比为手动填写；Antigravity 旧版加密的 `.pb` 对话
不统计；DeepSeek token 只覆盖本机 CC Switch 或 Claude 代理日志中
有记录的用量。
