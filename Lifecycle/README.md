# AppLifecycle

What an app does around its own coming and going, in one Swift module: noticing it was moved to the Trash, stopping its writers
before it removes what they write, saying that a newer release is out, and telling what is wrong with it. Foundation, SafeFS and
SafeNet only, no app's paths, names or words: everything of the app is a parameter. New in 2.0.

| File | What it holds |
| --- | --- |
| `TrashWatch.swift` | `TrashWatch` (the wait as a value) and `TrashWatcher` (the wait at work): an app missing from its place is asked about only after 5 seconds of awake time (`CLOCK_UPTIME_RAW`: the clock, the time zone and sleep move nothing), and the wait ends by itself when it is back, as after an update |
| `LifecycleGate.swift` | `LifecycleGate`: every background write goes through `write { … }`; `drain()` lets no more begin, cancels the ones under way and returns when the last has ended |
| `DataRemoval.swift` | `DataRemoval([steps]).run(gate:)`: drains the gate, then runs the app's steps in order, and says what was done, failed or was skipped after a required one failed |
| `UpdateChecker.swift` | `UpdateChecker(repository: .init("owner/name")!, …)`: once a day, whether GitHub has a newer release. Fetches anonymously over `SafeNet.PublicClient` with a `1 MiB` streaming cap (`responseMaxBytes`), strict same-origin HTTPS redirects (`.sameOrigin`), and zero shared `URLCache`, cookies, or credential storage; nothing downloaded, opened, or installed; off, it asks nothing |
| `Doctor.swift` | `Doctor.examine` runs the app's read-only looks into a `Report`; `Report.export()` and `exportJSON()` are the only way to text or JSON (a report isn't `Encodable`), and always redact via `Redactor` |
| `RedactorCore.swift` | `Redactor`: linear, zero-regex, 3-phase UTF-8 byte pipeline (structure, entities, and a pass over JSON/URL-unescaped slices mapped back to source bytes), span union by precedence, and step-counted linear-time bounds |
| `RedactorSecrets.swift` | Phase 1 secrets: prefixed keys (including AWS `AKIA`/`ASIA`/`ABIA`/`ACCA`, `sk-`/`pk-`/`rk-`, GitHub/Slack tokens, JWTs, PEM blocks), named values and passphrases, secret flags (e.g. `--api-key`), `Authorization` / `Cookie` / `Set-Cookie` headers, and URL credentials |
| `RedactorPaths.swift` | Phase 1 paths: home folders (including spaced names like `/Users/Sample User/`), `/Volumes/`, and `/opt/projects/`, keeping only known shared top-level names under `~` and failing closed on unknown dotfiles and deeper paths (except the name of a file directly in `~/.claude`) |
| `RedactorEntities.swift` | Phase 2 entities: emails and credentialed hosts, IPv4 addresses, UUIDs, configured names, and long high-entropy IDs while preserving only explicitly labeled 40/64-char hex digests (`sha256`, `sha1`, `commit`, etc.) |

## Stopping before removing

```swift
try await gate.write { try store.save(reading) }          // every writer, everywhere; Closed once the gate closes
let report = await DataRemoval([
    .init("Hooks", isRequired: true) { try hooks.removeAll() },     // before the helper they run goes
    .init("Data") { try trash(folder) },
]).run(gate: gate)
```

- After `drain()` returned, nothing is written any more: a property test runs writers of every kind against it.
- A write is over when its closure returns, so it leaves no task or queue of its own behind.
- Never `drain()` from inside a `write` of the same gate: it would wait for itself.
- The gate doesn't open again. An app that goes on after a removal makes a new one.
- An update check that ends after the removal doesn't make the folder again: it writes only where a folder is.
