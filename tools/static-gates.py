#!/usr/bin/env python3
"""What cl_kit promises about its own source, checked by reading it: no compiler, nothing of macOS (CI's free Linux runner, a Mac).

  static-gates.py [GATE...]        every gate, or the ones named; 1 when one is red
  static-gates.py --self-test      plants a breach of each source gate and proves that gate says so
  static-gates.py --update-sums    writes tools/SHA256SUMS anew (after a change to a tool)

  keychain   no module reads the Keychain: no Security framework, no Sec… call, no `security` tool
  tokens     no module can carry a raw token or key: no case, property or parameter of that kind. One file may: AgentUsageDirect's
             credential (Direct/Credential.swift). And no other module's code names that one, the direct read or its C calls
  apps       no module's code names an app (comments may say which one a part came from, but for AddressPrivacy)
  unsafe     no nonisolated(unsafe), no NSLock; RunningProgram waits on nothing (no semaphore, no sleep); the two modules that call
             agent-usage's library trap on nothing it answers, wait on no semaphore and hold no untyped JSON
  network    ClaudeAuth, ClaudeHooks, AgentUsageExchange and AgentUsageDirect ask nothing of the network: no URLSession, no request
  imports    each module imports only what its layer may
  library    agent-usage's headers: CAgentUsageV2 declares no direct read, both copies of agent_usage.h are one; and no library or
             other built file is tracked
  package    Package.swift: no unsafeFlags, no package from elsewhere, Swift 6 everywhere
  tools      the shared tools are the ones SHA256SUMS lists
  secrets    secret-scan.py's self-test, then its scan of the tracked files

It needs Python 3.8 and, for `library` and `secrets`, git.
"""
import hashlib
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
APPLE = {"Foundation", "os"}
# folder: (module, what it may import)
MODULES = {
    "Core": ("ProfileCore", {"Foundation", "Combine"}),
    "SafeFS": ("SafeFS", APPLE | {"Glibc", "Musl"}),
    "Run": ("Runs", APPLE),
    "Auth": ("ClaudeAuth", APPLE | {"CryptoKit", "ProfileCore", "Runs"}),
    "Hooks": ("ClaudeHooks", APPLE | {"CryptoKit", "ClaudeAuth", "Runs", "SafeFS"}),
    "Lifecycle": ("AppLifecycle", APPLE | {"SafeFS"}),
    "Privacy": ("AddressPrivacy", {"Foundation", "AppKit", "CoreImage", "Combine", "SwiftUI"}),
    "MenuRows": ("MenuRows", {"Foundation", "AppKit", "AddressPrivacy"}),
    "Exchange": ("AgentUsageExchange", APPLE | {"CAgentUsageV2", "ProfileCore", "SafeFS", "ClaudeAuth", "AppLifecycle"}),
    "Direct": ("AgentUsageDirect", APPLE | {"CAgentUsageDirect", "AgentUsageExchange", "ProfileCore", "SafeFS", "ClaudeAuth", "AppLifecycle"}),
}
KEYCHAIN = re.compile(r"\bimport\s+(Security|LocalAuthentication)\b|\bSec(Item|Keychain|Access|Trust|Key|Certificate|Identity)[A-Z]\w*"
                      r"|\bkSec[A-Z]\w*|find-generic-password|/usr/bin/security\b|KeychainSignIn")
SECRET = r"(?:\w*[tT]oken|\w*[aA]piKey|\w*[aA]ccessKey|\w*[pP]assword|\w*[sS]ecret|\w*[cC]redential)"
TOKENS = re.compile(rf"\bcase\s+{SECRET}\s*\(|\b(?:var|let)\s+{SECRET}\s*:\s*(?:String|Data|Substring)|[(,]\s*(?:\w+\s+)?{SECRET}\s*:\s*(?:String|Data|Substring)"
                    r"|\b(?:accessToken|refreshToken)\b")
NETWORK = re.compile(r"\b(?:NS)?URL(?:Session|Connection|Request)\w*|\bNSMutableURLRequest\b")
OFFLINE = ("Auth", "Hooks", "Exchange", "Direct")
# the one file that may hold a token, and the names of everything that leads to it
CREDENTIAL = "Direct/Credential.swift"
DIRECT = re.compile(r"\bC?AgentUsageDirect\b|\bagent_usage_direct\b|\bau_(?:claude_(?:read|ask)|cache_read|find_claude|eval|credential_\w+|reader_\w+|http_\w+)\b"
                    r"|\bAu(?:Host|Reader|Credential\w*|Http\w*)\b|\bDirect(?:Credential|SignIn|Reader|HTTP\w*)\b|\bCredentialSource\b")
# the modules that call agent-usage's library, and what none of them does with what it answers
BRIDGES = ("Exchange", "Direct")
TRAPS = re.compile(r"\b(?:fatalError|preconditionFailure|assertionFailure|precondition|assert)\(|\btry!|\bas!|\bunsafeBitCast\b|\bDispatchSemaphore\b"
                   r"|\b(?:usleep|nanosleep)\(|\bmain\.sync\b|\bJSONSerialization\b|\[\s*String\s*:\s*Any\s*\]|\bau_reader_restore\b")
APPS = re.compile(r"cl[_-]?audit|cl[_-]?quick|UsageDock|usage-n-uf", re.I)


def code(text):
    """Swift source with its comments blanked, line for line; strings stay (a name or a path in one counts)."""
    out, i, n, depth, quote, hashes = [], 0, len(text), 0, None, 0
    while i < n:
        c = text[i]
        if depth:
            if text.startswith("/*", i): depth += 1; i += 2; continue
            if text.startswith("*/", i): depth -= 1; i += 2; continue
            if c == "\n": out.append(c)
            i += 1; continue
        if quote:
            end = quote + "#" * hashes
            if text.startswith(end, i): out.append(end); i += len(end); quote = None; continue
            if c == "\\" and hashes == 0: out.append(text[i:i + 2]); i += 2; continue
            if c == "\n" and quote == '"': quote = None
            out.append(c); i += 1; continue
        if text.startswith("//", i):
            while i < n and text[i] != "\n": i += 1
            continue
        if text.startswith("/*", i): depth = 1; i += 2; continue
        m = re.compile(r'(#*)("""|")').match(text, i)
        if m: hashes, quote = len(m.group(1)), m.group(2); out.append(m.group(0)); i = m.end(); continue
        out.append(c); i += 1
    return "".join(out)


def sources():
    """Every module's files: folder, path, text."""
    out = []
    for folder in MODULES:
        names = sorted(n for n in os.listdir(os.path.join(ROOT, folder)) if n.endswith(".swift"))
        if not names: out.append((folder, folder, None))
        for n in names:
            with open(os.path.join(ROOT, folder, n), encoding="utf-8") as f: out.append((folder, f"{folder}/{n}", f.read()))
    return out


def lines(text, pattern):
    return [(i, l.strip()) for i, l in enumerate(text.split("\n"), 1) if pattern.search(l)]


def grep(files, pattern, what, comments=()):
    return [f"{p}:{i} {what}: {l[:120]}" for folder, p, t in files for i, l in lines(t if folder in comments else code(t), pattern)]


def keychain(files): return grep(files, KEYCHAIN, "reads the Keychain")
def tokens(files):
    return (grep([f for f in files if f[1] != CREDENTIAL], TOKENS, "can carry a token or a key")
            + grep([f for f in files if f[0] != "Direct"], DIRECT, "reaches the direct read"))
def apps(files): return grep(files, APPS, "names an app", comments=("Privacy",))
def network(files): return grep([f for f in files if f[0] in OFFLINE], NETWORK, "asks the network")


def unsafe(files):
    bad = grep(files, re.compile(r"nonisolated\(unsafe\)"), "nonisolated(unsafe)") + grep(files, re.compile(r"\bNSLock\b|\bNSRecursiveLock\b"), "NSLock")
    running = [f for f in files if f[1] == "Run/Running.swift"]
    bad += grep(running, re.compile(r"DispatchSemaphore|\b(?:usleep|nanosleep|sleep)\(|waitUntilExit|waitQuietly"), "waits on a thread")
    return bad + grep([f for f in files if f[0] in BRIDGES], TRAPS, "traps, waits or is untyped")


def imports(files):
    bad = []
    for folder, p, t in files:
        allowed = MODULES[folder][1]
        for i, l in enumerate(code(t).split("\n"), 1):
            m = re.match(r"\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:public|package|internal|private|fileprivate)\s+)?import\s+"
                         r"(?:(?:struct|class|enum|protocol|typealias|func|var|let)\s+)?(\w+)", l)
            if m and m.group(1) not in allowed: bad.append(f"{p}:{i} {MODULES[folder][0]} may not import {m.group(1)}")
            if m and "@_exported" in l: bad.append(f"{p}:{i} re-exports a module")
    return bad


def package(text=None):
    if text is None:
        with open(os.path.join(ROOT, "Package.swift"), encoding="utf-8") as f: text = f.read()
    head, body = text.split("\n", 1)[0], code(text)
    bad = [f"Package.swift:{i} {what}: {l}" for pattern, what in ((r"unsafeFlags", "an unsafe flag"), (r"\.package\(", "a package from elsewhere"),
           (r"swiftLanguageMode\(\.v5\)|\.v5\b", "Swift 5")) for i, l in lines(body, re.compile(pattern))]
    if not re.match(r"// swift-tools-version: ?6\.", head): bad.append("Package.swift:1 not a Swift 6 manifest")
    if "swiftLanguageModes: [.v6]" not in body: bad.append("Package.swift: no swiftLanguageModes: [.v6]")
    return bad


def library(headers=None, tracked=None):
    if headers is None:
        headers = {}
        for m in ("CAgentUsageV2", "CAgentUsageDirect"):
            for n in sorted(os.listdir(os.path.join(ROOT, m))):
                with open(os.path.join(ROOT, m, n), encoding="utf-8") as f: headers[f"{m}/{n}"] = f.read()
    if tracked is None:
        r = subprocess.run(["git", "ls-files", "-z"], cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True)
        if r.returncode: return ["git ls-files failed: " + r.stderr.strip()]
        tracked = [p for p in r.stdout.split("\0") if p]
    bad = [f"{p}:{i} declares a direct read: {l}" for p, t in headers.items() if p.startswith("CAgentUsageV2/") for i, l in lines(code(t), DIRECT)]
    if sorted(p for p in headers if p.startswith("CAgentUsageV2/")) != ["CAgentUsageV2/agent_usage.h", "CAgentUsageV2/module.modulemap"]:
        bad.append("CAgentUsageV2 holds more or less than agent_usage.h and its module map")
    if headers.get("CAgentUsageV2/agent_usage.h") != headers.get("CAgentUsageDirect/agent_usage.h"): bad.append("the two copies of agent_usage.h differ")
    return bad + [f"{p} is a built file" for p in tracked if re.search(r"\.(?:a|o|dylib|so|tbd|swiftmodule)$|\.(?:xcframework|artifactbundle|framework)/", p)]


def sums():
    out = []
    for n in sorted(os.listdir(HERE)):
        p = os.path.join(HERE, n)
        if n == "SHA256SUMS" or n.startswith(".") or not os.path.isfile(p): continue
        with open(p, "rb") as f: out.append(f"{hashlib.sha256(f.read()).hexdigest()}  {n}\n")
    return "".join(out)


def tools():
    with open(os.path.join(HERE, "SHA256SUMS"), encoding="utf-8") as f: listed = f.read()
    return [f"tools/SHA256SUMS: {l.split()[1]} isn't as listed (static-gates.py --update-sums after a change)"
            for l in sorted(set(sums().splitlines()) ^ set(listed.splitlines()))]


def secrets():
    bad = []
    for args in (["--self-test"], []):
        r = subprocess.run([sys.executable, "-I", "-B", os.path.join(HERE, "secret-scan.py")] + args, cwd=ROOT, stdout=subprocess.PIPE,
                           stderr=subprocess.STDOUT, universal_newlines=True)
        print(r.stdout, end="")
        if r.returncode: bad.append("secret-scan.py " + " ".join(args) + f"ended with {r.returncode}")
    return bad


SOURCE = {"keychain": keychain, "tokens": tokens, "apps": apps, "unsafe": unsafe, "network": network, "imports": imports}
OTHER = {"library": library, "package": package, "tools": tools, "secrets": secrets}


def self_test():
    plant = {
        "keychain": [("Auth", "Auth/X.swift", s) for s in ("import Security", "let a = SecItemCopyMatching(q, &r)", 'run("/usr/bin/security")', "q[kSecClass]")],
        "tokens": [("Auth", "Auth/X.swift", s) for s in ("case token(String, expiresAt: Date?)", "public let token: String", "var accessToken = x",
                                                         "func f(_ apiKey: String)", "init(token: String)")]
                  + [("Direct", "Direct/Host.swift", "let bearerToken: String")]
                  + [("Exchange", "Exchange/X.swift", s) for s in ("internal import CAgentUsageDirect", "import AgentUsageDirect", "au_claude_read(r, &h)", "au_eval(op, i)", "var h = AuHost()",
                                                                   "au_credential_provide(s, 0, t, nil, 0, nil)", "au_reader_new(c, nil)", "let c: DirectCredential", "any CredentialSource")],
        "apps": [("Hooks", "Hooks/X.swift", 'let m = "Denied from cl_quick"'), ("Run", "Run/X.swift", "enum UsageDock {}"), ("Privacy", "Privacy/X.swift", "// cl_audit's")],
        "unsafe": [("Core", "Core/X.swift", "nonisolated(unsafe) var x = 1"), ("Run", "Run/X.swift", "let l = NSLock()"),
                   ("Run", "Run/Running.swift", "usleep(5)"), ("Run", "Run/Running.swift", "DispatchSemaphore(value: 0)")]
                  + [(d, f"{d}/X.swift", s) for d in BRIDGES for s in ('fatalError("no reader")', "try! f()", "let o = x as! Y", "JSONSerialization.data(withJSONObject: o)", "var o: [String: Any]",
                                                                       "DispatchSemaphore(value: 0)", "usleep(5)", "DispatchQueue.main.sync { }", "precondition(x)", "au_reader_restore(s, nil)")],
        "network": [(d, f"{d}/X.swift", s) for d in OFFLINE for s in ("let s = URLSession.shared", "URLSession(configuration: c)", "let c = URLSessionConfiguration.ephemeral",
                                                                                "var r = URLRequest(url: u)", "NSURLConnection()")],
        "imports": [("Core", "Core/X.swift", "import AppKit"), ("Run", "Run/X.swift", "import ProfileCore"), ("Privacy", "Privacy/X.swift", "@testable import Runs"),
                    ("Hooks", "Hooks/X.swift", "@_exported import ClaudeAuth"), ("SafeFS", "SafeFS/X.swift", "import struct AppKit.NSColor"),
                    ("Exchange", "Exchange/X.swift", "internal import CAgentUsageDirect"), ("Exchange", "Exchange/X.swift", "import AgentUsageDirect"), ("Exchange", "Exchange/X.swift", "import Security"),
                    ("Direct", "Direct/X.swift", "import Security"), ("Direct", "Direct/X.swift", "internal import CAgentUsageV2"), ("Auth", "Auth/X.swift", "import AgentUsageExchange")],
    }
    clean = [("Auth", "Auth/X.swift", '/* import Security */ // case token(String)\nlet s = "a // b" // cl_quick\n// no URLSession here\nlet keyHash8: String\nimport Foundation'),
             ("Lifecycle", "Lifecycle/X.swift", "let s = URLSession(configuration: c)"), ("Direct", "Direct/Credential.swift", "private let accessToken: String"),
             ("Direct", "Direct/X.swift", "internal import CAgentUsageDirect\nvar host = AuHost()\nlet c: DirectCredential?"),
             ("Exchange", "Exchange/X.swift", "// au_claude_read is AgentUsageDirect's\ninternal import CAgentUsageV2\nau_v2_peek(r)\ntry await Task.sleep(for: d)")]
    bad = []
    for gate, cases in plant.items():
        bad += [f"{gate} misses: {c[2]}" for c in cases if not SOURCE[gate]([c])]
        bad += [f"{gate} finds what isn't there: {f}" for f in SOURCE[gate](clean)]
    ok = "// swift-tools-version: 6.0\nlet p = Package(swiftLanguageModes: [.v6])"
    bad += [f"package misses: {t}" for t in (ok + "\n.unsafeFlags([])", ok + '\n.package(url: "x")', ok.replace("6.0", "5.9"), ok.replace("[.v6]", "[.v5]")) if not package(t)]
    if package(ok): bad.append("package finds what isn't there")
    h = {"CAgentUsageV2/agent_usage.h": "char *au_v2_peek(const char *r);", "CAgentUsageV2/module.modulemap": "", "CAgentUsageDirect/agent_usage.h": "char *au_v2_peek(const char *r);"}
    v2 = "CAgentUsageV2/agent_usage.h"
    for headers, tracked in (({**h, v2: h[v2] + "\nchar *au_eval(const char *op);"}, []), ({**h, v2: h[v2] + " "}, []), ({**h, "CAgentUsageV2/agent_usage_direct.h": ""}, []),
                             (h, ["Vendor/libagent_usage.a"]), (h, ["x.xcframework/Info.plist"])):
        if not library(headers, tracked): bad.append(f"library misses: {tracked or headers}")
    if library(h, ["Core/Exact.swift"]): bad.append("library finds what isn't there")
    for b in bad: print("FAIL static-gates self-test: " + b)
    if not bad: print("static-gates: self-test passed")
    return 1 if bad else 0


def main(args):
    if args == ["--self-test"]: return self_test()
    if args == ["--update-sums"]:
        with open(os.path.join(HERE, "SHA256SUMS"), "w", encoding="utf-8") as f: f.write(sums())
        return 0
    every = {**SOURCE, **OTHER}
    for a in args:
        if a not in every: sys.exit(f"unknown gate: {a} ({', '.join(every)})")
    files, red = sources(), 0
    empty = [p for _, p, t in files if t is None]
    if empty: sys.exit("no source in " + ", ".join(empty))
    for g in args or every:
        bad = every[g](files) if g in SOURCE else every[g]()
        for b in bad: print(f"FAIL {g}: {b}")
        if not bad: print(f"ok {g}")
        red |= bool(bad)
    return int(red)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
