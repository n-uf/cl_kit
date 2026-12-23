# AppLifecycle

What an app does around its own coming and going, in one Swift module: noticing it was moved to the Trash, stopping its writers
before it removes what they write, saying that a newer release is out, and telling what is wrong with it. Foundation and
SafeFS only, no app's paths, names or words: everything of the app is a parameter. New in 2.0.

| File | What it holds |
| --- | --- |
| `TrashWatch.swift` | `TrashWatch` (the wait as a value) and `TrashWatcher` (the wait at work): an app missing from its place is asked about only after 5 seconds of awake time (`CLOCK_UPTIME_RAW`: the clock, the time zone and sleep move nothing), and the wait ends by itself when it is back, as after an update |
| `LifecycleGate.swift` | `LifecycleGate`: every background write goes through `write { … }`; `drain()` lets no more begin, cancels the ones under way and returns when the last has ended |
| `DataRemoval.swift` | `DataRemoval([steps]).run(gate:)`: drains the gate, then runs the app's steps in order, and says what was done, failed or was skipped after a required one failed |
| `UpdateChecker.swift` | `UpdateChecker(repository: .init("owner/name")!, …)`: once a day, whether GitHub has a newer release. Anonymous, nothing kept by the session, nothing downloaded, opened or installed; off, it asks nothing |
| `Doctor.swift` | `Doctor.examine` runs the app's read-only looks into a `Report`; `Report.export()` and `exportJSON()` are the only way to text or JSON (a report isn't `Encodable`), and always redact (`Redactor`: addresses, ids, keys, home folders, the user's name, names the app adds) |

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
