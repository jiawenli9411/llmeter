# Architecture

LLMeter is a modular monolith: one Swift Package, one app, split into
targets with a deliberate dependency direction. Inside the Data layer,
code is organized as vertical slices per provider, so everything about
one data source sits in one folder.

## Why this shape

The app is one popover plus a settings window, roughly two thousand
lines. It needs boundaries that keep provider-specific parsing (JSONL
logs, an undocumented protobuf schema, a balance API) from leaking
into the UI, and it needs those boundaries to be cheap to keep.

- **Modular monolith with light layering** (chosen): a pure Domain, a
  Data layer that owns all I/O, a Presentation layer of views and view
  models, and the app target as composition root. SwiftPM target
  boundaries make the compiler enforce who may import whom, so the
  layering cannot quietly rot.
- **Full Clean Architecture** (four layers per context, use-case
  interactors, mappers between every layer) would add ceremony this
  app does not need: there is one screen, no business workflows, and
  the domain rules fit in a few pure functions.
- **TCA** (The Composable Architecture) would add a third-party
  dependency and a reducer/effect model sized for much larger apps.
  Plain MVVM with injected protocols covers the state here.
- **Microservices / separate processes** make no sense for a local
  menu-bar utility that reads local files.

Two smaller decisions worth recording:

- Number formatting (`UsageFormatting`) lives in Domain. It is a pure
  function of a number, it is unit-tested with the domain rules, and
  both the popover and the menu-bar label use it.
- The protobuf wire decoder lives in the Antigravity slice, not in a
  shared folder. Only that provider needs it; if a second provider
  ever does, it can move then.

## Targets and dependency rules

```
                    LLMeter (app, composition root)
                   /          |              \
        LLMeterPresentation   |        LLMeterData
                   \          |           /        \
                    LLMeterDomain        CSQLite3 (system)
```

- `LLMeterDomain` depends on nothing. Pure Swift + Foundation:
  models (`CountableProvider`, `TokenTotals`, `UsageRecord`,
  `UsagePeriod`, `DailyTotals`, `ManualSettings`, `QuotaValue`),
  pure rules (aggregation, archive merge, share/cache-hit, ring
  fraction and warning logic, formatting), and the contracts
  (`UsageRepository`, `QuotaProviding`, `BalanceProviding`,
  `SettingsRepository`, `LaunchAtLoginProviding`).
  No SwiftUI, AppKit, SQLite, network, or file I/O.
- `LLMeterData` depends on Domain and `CSQLite3`. It is the only I/O
  layer. No Data type (SQLite handle, URLSession, UserDefaults,
  Keychain query) appears in a Domain signature.
- `LLMeterPresentation` depends on Domain only. Views and view models
  never import `LLMeterData` or `CSQLite3`, and never read files,
  UserDefaults, or the Keychain directly. Dependencies arrive through
  view-model initializers as Domain protocols.
- `LLMeter` (executable) depends on all three and does one job:
  construct the concrete Data implementations, inject them into the
  view models, and declare the `MenuBarExtra` and `Settings` scenes.
- `CSQLite3` is a system-library target (module map + shim header)
  used only by the Antigravity and CC Switch slices.

Injection is explicit initializer injection throughout. There is no
DI container, no service locator, and no global mutable state.

## Layout

```
Sources/
  LLMeterDomain/          models, pure rules, contracts
  LLMeterData/
    Providers/
      DeepSeek/           Claude agent JSONL scanner/parser
      CCSwitch/           CC Switch request-record scanner (SQLite)
      Antigravity/        SQLite scanner, protobuf usage decoding
      DeepSeekBalance/    balance API client, Keychain key store
    Archive/              archive.json daily-totals store
    Settings/             UserDefaults settings, manual quota
                          provider, launch-at-login
    Usage/                LocalUsageRepository composing the slices
  LLMeterPresentation/
    Usage/                PopoverView, TokenRowView, RingView,
                          UsageViewModel
    Settings/             SettingsView, SettingsViewModel
    DesignTokens.swift    the single accent and warning colors
  LLMeter/                composition root (LLMeterApp.swift)
  CSQLite3/               system library shim
Tests/
  LLMeterDomainTests/     aggregation, merge, formatting, ring logic
  LLMeterDataTests/       parser/protobuf fixtures, archive
                          round-trip, balance parsing, settings
```

One file, one purpose; files stay small; at most three levels under
`Sources/<Target>/`.

## Data flow for a refresh

1. `UsageViewModel` (Presentation, `@MainActor`) starts a refresh on
   launch, every 5 minutes, and from the popover's refresh button.
2. It calls `UsageRepository.scan()` off the main thread.
   `LocalUsageRepository` (Data) runs the DeepSeek slices and the
   Antigravity slice, folds records into daily totals with the Domain
   aggregation rules, merges them with `archive.json` (larger total
   per provider per day wins), saves the archive, and returns a
   `ScanResult`: the merged totals plus `ScanDiagnostics` from the
   same scan. One method returns both, rather than a separate
   diagnostics call, so the diagnostics always describe the scan
   that produced the totals (a second call would rescan, or need
   shared mutable state between calls).

   DeepSeek has two possible local sources, with a precedence rule
   composed in `LocalUsageRepository`: CC Switch's request records
   (`~/.cc-switch/cc-switch.db`, `proxy_request_logs`, read-only)
   win when they contain at least one usable DeepSeek row, and the
   Claude JSONL parser is the fallback. The same generation can
   appear in both sources, so counting both would double it; and
   when DeepSeek runs inside Claude Code through CC Switch, the
   JSONL logs record only the mapped Claude alias
   (`claude-opus-5-5`), while CC Switch records the real upstream
   model. CC Switch is its own slice rather than part of
   `Providers/DeepSeek/` because it is a distinct source with its
   own schema (and could serve other providers later); the
   precedence decision belongs to the repository that composes
   sources, not to either scanner. A CC Switch row counts as
   DeepSeek when its model or provider id contains "deepseek";
   rows with status >= 400, zero tokens, or an implausible
   `created_at` (unit detected by magnitude: seconds, milliseconds,
   or microseconds) are dropped. `error_message` and `session_id`
   are never selected.
3. The view model then asks `BalanceProviding` for the DeepSeek
   balance. With no saved API key this returns nil and the manual
   balance is used; with a key it is the app's only network call.
4. The popover renders period totals from the daily totals and ring
   values from `QuotaProviding` fed with the current
   `ManualSettings` from `SettingsViewModel`. Settings edits persist
   through `SettingsRepository` as they happen. The latest
   `ScanDiagnostics` are shown in Settings (诊断 section) with a
   copy-as-plain-text button, so a zero in the popover can be
   explained: which DeepSeek source was counted (CC Switch, Claude
   logs, or none) and how many CC Switch rows were found/used,
   missing directories, the model names actually present
   in the Claude logs (counted across all lines, top 20 — this is
   how a model-filter miss shows up), `.db` vs `.pb` conversation
   counts, and planner rows examined/decoded/skipped. Diagnostics
   contain counts, home-relative paths, and model names only, never
   conversation content, and they live in Settings, not the popover.

## Adding a new provider

For a provider whose token usage can be counted locally:

1. Create `Sources/LLMeterData/Providers/<Name>/` with a scanner that
   returns `[UsageRecord]` (numbers, timestamps, dedupe keys only —
   never conversation text) plus its slice of `ScanDiagnostics`
   (directories checked, files/rows found, rows skipped).
2. Add the provider to `CountableProvider` in Domain if it should
   appear in the token section, and compose the scanner into
   `LocalUsageRepository.scan()`.
3. Add fixture tests in `LLMeterDataTests` (inline fixtures or a temp
   directory; never the real home directory).

For a quota/balance source that replaces a manual ring value:

1. Implement `QuotaProviding` (or extend `BalanceProviding`) in a new
   slice under `Sources/LLMeterData/Providers/<Name>/`.
2. Wire it in `LLMeterApp` instead of `ManualQuotaProvider`. Views
   and view models do not change.
3. Keep the manual fallback behavior documented in the README until
   the automatic source is proven.

## Invariants

- Only usage numbers, timestamps, model names, and record ids are
  read. Conversation text is never read, stored, or logged; the
  Antigravity `step_payload` column is never selected, and neither
  are CC Switch's `error_message` or `session_id`.
- The CC Switch database is opened read-only. Antigravity
  databases use WAL mode, where a plain read-only open can fail
  when SQLite cannot recover the `-shm`/`-wal` sidecars, so each
  one is copied (with sidecars) to a unique temporary directory,
  the copy is opened read-write for WAL recovery and queried, and
  the copy is deleted immediately after; originals are never
  modified, and a direct read-only open is the fallback if copying
  fails. The copy contains conversation data and lives only for
  the scan; only usage numbers are read from it.
- The DeepSeek API key exists only in the Keychain and in memory
  during the balance request. It is never logged or persisted
  elsewhere.
- The only network call is the optional DeepSeek balance query.
- Muse, Gemini, and Antigravity quota percentages are manual
  entries in v0.1; the UI and README say so plainly.
