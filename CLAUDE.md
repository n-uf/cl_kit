cl_kit: the Tier 1 (Core Swift) and Tier 2 (Providers) Swift modules shared by `cl_audit`, `cl_quick`, and future `cl_*`
apps (planned higher tiers: `cl_shell`, `cl_devkit`). See `README.md`.

- **T1 (Core Swift):** `ProfileCore` (`Core/`), `SafeFS` (`SafeFS/`), `Runs` (`Run/`), `SafeNet` (`Net/`),
  `AppLifecycle` (`Lifecycle/`), `AddressPrivacy` (`Privacy/`), and `MenuRows` (`MenuRows/`).
- **T2 (Providers):** `AgentUsageExchange` (`Exchange/`, provider-neutral, zero `ClaudeAuth` import), `ClaudeAuth`
  (`Auth/`), `ClaudeHooks` (`Hooks/`), and `AgentUsageDirect` (`Direct/`, direct-auth hosts only — `cl_quick` never links
  it).
- **Admission rule:** Any domain-neutral mechanism, provider-neutral schema, or pure primitive with zero app-specific
  policy belongs in the shared tier on first creation — provided it ships as an isolated, single-purpose SwiftPM product
  whose link graph adds zero bloat, zero credential authority, and zero unwanted frameworks to non-consumers. Heavy
  single-consumer engines remain internal to their owning app until a second consumer needs them.
- **Source only:** A SwiftPM package used by path (`Package.swift`), and the same folders built with `swiftc`
  (`scripts/modules.sh`) until all apps have moved to the package. No Xcode project, no prebuilt binaries, no third-party
  package.
- **Swift 6 & concurrency:** Swift 6 language mode everywhere, macOS 13. Shared state is behind `OSAllocatedUnfairLock`,
  an actor, or `@MainActor`: no `NSLock`, no `nonisolated(unsafe)`. An `@unchecked Sendable` says in its comment what
  makes it so. Closures an app hands in are `@Sendable` and `@preconcurrency`.
- **No `Data` hashing:** Static ban across all modules (macOS ≤ 26 `Data.hash(into:)` 80-byte bug, enforced by
  `tools/static-gates.py`'s `unsafe` gate); use `CryptoKit.SHA256` or exact byte/hex helpers.
- **`Package.swift` & extension/Linux safety:** `Package.swift` holds no `unsafeFlags`; `tools/package-mac.sh` passes
  `-application-extension`. `ProfileCore`, `SafeFS`, and `AddressPrivacy` stay app-extension-safe; `ProfileCore` and
  `SafeFS` stay Linux-portable.
- **Layers:** `ProfileCore`, `SafeFS`, `Runs`, and `SafeNet` import nothing of ours; `ClaudeAuth` imports `ProfileCore`
  and `Runs`; `ClaudeHooks` imports `ClaudeAuth`, `Runs`, and `SafeFS`; `AppLifecycle` imports `SafeFS` and `SafeNet`;
  `AgentUsageExchange` imports `ProfileCore`, `SafeFS`, and `AppLifecycle` (never `ClaudeAuth` and never hardcoding a
  vendor); `AgentUsageDirect` imports those, `ClaudeAuth`, and `AgentUsageExchange`. No AppKit or SwiftUI in T1/T2 core
  or provider modules, no app paths/names or global state, no logging. `AddressPrivacy` may use Apple's UI frameworks,
  imports nothing of ours, names no app, never logs, and no layer imports it. `MenuRows` imports `AddressPrivacy` and
  AppKit only, holds no rule of its own, names no app, never logs, and nothing of ours imports it. `tools/static-gates.py`
  and suite lints enforce these boundaries; keep them passing, never weaken them.
- **`SafeNet` (`Net/`):** Ephemeral, non-caching HTTP transport (`PublicClient`, `AuthenticatedClient`, `RedirectPolicy`,
  bounded response body, `urlCache = nil`, `urlCredentialStorage = nil`, `httpCookieStorage = nil`). Static ban on
  `URLSession.shared`, `URLSessionConfiguration.default`, and `URLCache.shared` everywhere except the single
  process-disable line (`URLCache.shared = URLCache(memoryCapacity: 0, diskCapacity: 0, directory: nil)`) in
  `Net/SafeNet.swift`. Apps call `hardenProcessCaches` (`disableSharedURLCache` + `purgeLegacyURLCaches`) on startup to
  purge legacy `Cache.db*` files without following symlinks.
- **Usage & projection rules:** Usage rules live in `agent-usage-model`. Legacy `ProfileCore` calculators (`Freshness`,
  `AtLimit`, `Pace`, `Credits.parse`) are deprecated — add no new rules there. `SurfaceSnapshot.degraded(at:)` only takes
  away. `FreshnessPolicy` (5 s clock skew, strict `age < maxAge`, unified display age ladder, authoritative 100% retention
  until `resetAt`) and `PrimaryLimits` (deterministic 2-slot compact projection) govern surface presentation only.
- **Credentials & headers:** The kit never reads the Keychain: an app that does passes its own `StoredSignInReader`.
  `Auth/Folder.swift` only names the item. No type carries a raw token or key (`SignInMetadata` holds 8 hex characters of
  its hash), with the sole exception of `DirectCredential` in `Direct/Credential.swift` (nothing outside `Direct/` may
  name it, direct reads, or direct C calls). `agent-usage`'s library is never tracked here — only copied headers
  (`CAgentUsageV2/`, `CAgentUsageDirect/`) from a release. `AgentUsageExchange` must link with the minimal variant: run
  `tools/agent-usage.sh split`, plus `link` and `test` with `AGENT_USAGE_LOCAL` set after changes in `Exchange/` or
  `Direct/`. Neither traps on any library answer.
- **Checks & `$0` offload:**
  - Local Mac checks run serially via `~/.claude/bin/heavy.sh`: `python3 tools/static-gates.py`, `Checks/run.sh <suite>`,
    and `swift test`. New rules get a property test in `Tests/`. Suites use `example.com`, throwaway homes, and stand-ins;
    never the real Keychain, Terminal preferences, or Claude Code folders. After editing `tools/`, run
    `tools/static-gates.py --update-sums`.
  - Remote `$0` offload (`nuf.yaml`): Linux static gates (`quick`, `full`) via `~/.claude/bin/nuf-run --by <stream> <set>`,
    and macOS sets (`mac-package`, `mac-checks`) via `~/.claude/bin/nuf-run --macos --by <stream> <set>`.
- **PRs, `## Unreleased`, & boundary releases:** Changes are pull requests with CI green and an independent review; merge
  with `--rebase`. Regular PRs may record notable changes under `## Unreleased` in `CHANGELOG.md` and never bump `VERSION`
  or tag mid-wave. Releases are cut cleanly at wave boundaries via a release PR that sets `VERSION` and finalizes the
  `CHANGELOG.md` section, then `main` is tagged `v<VERSION>`. Tags are never moved or reused.
- **Vendoring:** Apps vendor a tag (`scripts/vendor.sh <tag>` in the app) and never edit their copy.
- **Plain names:** This is not a UI library.
