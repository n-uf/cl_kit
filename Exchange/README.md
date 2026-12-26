# AgentUsageExchange

The readings that this user's programs share, through [agent-usage](https://github.com/n-uf/agent-usage)'s v2 exchange: each program
writes what it measured in a folder of its own and reads the others', so all of them show the same numbers and Claude Code is asked
once for them. Both apps use it. New in 2.0; it takes the place of each app's own bridge.

**It can't read with a sign-in.** It is compiled against `CAgentUsageV2`, a copy of the library's `agent_usage.h`, which declares no such
call, and links with the library's minimal variant, or its providers one, which have none. `tools/static-gates.py` and `tools/agent-usage.sh` hold that.

**It needs no ClaudeAuth.** A Claude Code folder and account are ProfileCore's plain values (`ClaudeCodeFolder`, `ClaudeCodeAccount`); in
an app that has ClaudeAuth they are its `AuthFolder` and `SignedInAccount`, and its `FolderRecordReader` goes in as `records:`. Without
one the exchange reads the records itself (`RecordedAccounts`), and takes only a record file this user owns, as agent-usage does.

| File | What it holds |
| --- | --- |
| `UsageExchange.swift` | the actor: `peek`, `publish`, `refresh`, `peerSeats`, `providers`, `discover`, `seatKey(for:)`, `localSeatKey(vendor:product:profile:machineId:)`, `seat(of:)`, the locks, `changes`, `close()` |
| `AccountBracket.swift` | whose a measurement is: the three looks, and the `SeatProof` that only they (or the provider's own reply) give |
| `RecordedAccounts.swift` | who a folder's record names, for an app that hands in no reader of its own |
| `PeerStores.swift` | the other programs' store roots under `<applicationSupport>/n-uf/`, found and not listed: `PeerStores.discover`, and `Discovery` for `Configuration.peerDiscovery` |
| `Requests.swift` | what is asked: a seat's subject, and `RefreshRequest` with its source (`claudeCode`, `codexSessions`, `antigravity(agy:home:)`, whose `home` is the exchange's unless given) |
| `UsageRecord.swift`, `UsageResult.swift` | what is written and what is known, as types: amounts are `ExactDecimal`, times `UTCInstant`, and what the numbers mean (`level`, `pace`, `blocker`) is the library's |
| `ChangeNotices.swift` | "look again" between programs, under the app's own prefix |
| `SeatLock.swift` | the lock a refresh holds, held by this program instead |
| `Wire.swift`, `BlockingIO.swift` | the one way over to the library and back; the queue blocking calls run on |

## Use

```swift
let exchange = UsageExchange(.init(owner: data, peers: [other, UsageExchange.Configuration.commandFolder].compactMap { $0 },
                                   notificationPrefix: "local.n-uf", gate: gate, records: records))

let r = try await exchange.peek(seat)                         // files only
r.window(UsageWindow.weekly)?.level                            // .amber: worked out by the library, never here
r.blocker                                                      // the limit that stops the seat now

for await seat in exchange.changes { … }                       // some program wrote a new record of it
```

A measurement the app heard itself is published with a proof:

```swift
let bracket = try await exchange.bracket(folder)               // right before `claude` starts (or AccountBracket(opening:), at once)
…                                                              // it answered, and said whose account it is on
if case .proven(let proof) = try await exchange.verify(bracket, said: word, others: folders),
   let record = UsageRecord.claude(proof.seat, meters: meters, at: Date()) {
    _ = try await exchange.publish(record, verifiedBy: proof)   // the library looks at the folder once more as it writes
}
```

- A folder that switched, a process on another account (`mismatch`), or two folders whose accounts go by the same words (`ambiguous`)
  give no proof, and there is no other way to get one.
- `refresh` asks Claude Code once among all programs of the user. It needs no bracket: the library makes the same check.
- Every call throws `AgentUsageError` and nothing else; an answer that isn't one is `undecodable`, never a trap.
- `verifiedIdentity` on a record and a result is optional and says how the writer knew whose the numbers are: `"bracketed"` (the
  account's stable ids were read before and after the measurement and were the same) or `"claimed"` (it was told, or read them
  once). nil is not said; take a word you don't know as that. It is the writer's own word: nothing is selected by it. The kit doesn't
  fill it in: an app that wants it said passes it to `UsageRecord`. The contract is agent-usage's `contract/v2/README.md`.

## Peers

```swift
let exchange = UsageExchange(.init(owner: support.appendingPathComponent("n-uf/my-app"), peers: [legacy],
                                   peerDiscovery: .init(applicationSupport: support, ownSlug: "my-app"), notificationPrefix: "local.n-uf"))
```

- **`owner` and every peer are store roots**: the library adds `readings/v2/<product>/<vendor>/` itself. Give it `n-uf/my-app`, never
  `n-uf/my-app/readings/v2`, or the records land where nobody looks.
- With `peerDiscovery` each call looks again, so a program that begins to publish later is found without a restart. It finds
  `n-uf/<slug>` once `readings/v2/` is in it, at most 16 of them, then come `peers`, each store once. The rules for a folder are
  SafeFS's (`PeerFolders`). Without it `peers` is the whole list, as before.
- The exchange's own `owner` is never its peer, whether or not `ownSlug` is given.

## Threads, and ending

Calls to the library block, so they run on two serial queues of the exchange's own (files; asking a source), never on Swift's threads
or the main one. `close()` ends in order: nothing more begins, what is under way ends and tells, the streams end. Writes also go through
the app's `LifecycleGate` when it gave one, so draining that stops them too. A `claude` already started ends by its `timeout`.

## Locks

`signInLocks()` is the folder to give `ClaudeSignIn` as `locks:`. It is the library's own lock folder, under the temporary folder the
system names (`SafeFS.TempFolder`, never `$TMPDIR`), so every program of the user finds the same one. Two programs keep out of each
other's sign-ins only when both use it: move the apps together. `holdRefreshes(of:)` keeps every program from asking about a seat.
