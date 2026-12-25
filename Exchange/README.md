# AgentUsageExchange

The readings that this user's programs share, through [agent-usage](https://github.com/n-uf/agent-usage)'s v2 exchange: each program
writes what it measured in a folder of its own and reads the others', so all of them show the same numbers and Claude Code is asked
once for them. Both apps use it. New in 2.0; it takes the place of each app's own bridge.

**It can't read with a sign-in.** It is compiled against `CAgentUsageV2`, a copy of the library's `agent_usage.h`, which declares no such
call, and links with the library's minimal variant, which has none. `tools/static-gates.py` and `tools/agent-usage.sh` hold that.

**It needs no ClaudeAuth.** A Claude Code folder and account are ProfileCore's plain values (`ClaudeCodeFolder`, `ClaudeCodeAccount`); in
an app that has ClaudeAuth they are its `AuthFolder` and `SignedInAccount`, and its `FolderRecordReader` goes in as `records:`. Without
one the exchange reads the records itself (`RecordedAccounts`).

| File | What it holds |
| --- | --- |
| `UsageExchange.swift` | the actor: `peek`, `publish`, `refresh`, `peerSeats`, `providers`, `discover`, `seatKey(for:)`, `seat(of:)`, the locks, `changes`, `close()` |
| `AccountBracket.swift` | whose a measurement is: the three looks, and the `SeatProof` that only they (or the provider's own reply) give |
| `RecordedAccounts.swift` | who a folder's record names, for an app that hands in no reader of its own |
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

## Threads, and ending

Calls to the library block, so they run on two serial queues of the exchange's own (files; asking a source), never on Swift's threads
or the main one. `close()` ends in order: nothing more begins, what is under way ends and tells, the streams end. Writes also go through
the app's `LifecycleGate` when it gave one, so draining that stops them too. A `claude` already started ends by its `timeout`.

## Locks

`signInLocks()` is the folder to give `ClaudeSignIn` as `locks:`. It is the library's own lock folder, under the temporary folder the
system names (`SafeFS.TempFolder`, never `$TMPDIR`), so every program of the user finds the same one. Two programs keep out of each
other's sign-ins only when both use it: move the apps together. `holdRefreshes(of:)` keeps every program from asking about a seat.
