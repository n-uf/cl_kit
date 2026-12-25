#!/usr/bin/env python3
"""What cl_kit promises about its own source, checked by reading it: no compiler, nothing of macOS (CI's free Linux runner, a Mac).

  static-gates.py [GATE...]        every gate, or the ones named; 1 when one is red
  static-gates.py --self-test      plants a breach of each source gate and proves that gate says so
  static-gates.py --update-sums    writes tools/SHA256SUMS anew (after a change to a tool)

  keychain   no module reads the Keychain: no Security framework, no Sec… call, no `security` tool
  tokens     no module can carry a raw token or key: no case, property or parameter of that kind. One file may: AgentUsageDirect's
             credential (Direct/Credential.swift). And no other module's code names that one, the direct read or its C calls
  apps       no module's code names an app (comments may say which one a part came from, but for AddressPrivacy)
  unsafe     no nonisolated(unsafe), no NSLock, no Data hashing (macOS <=26 80-byte bug); RunningProgram waits on nothing (no
             semaphore, no sleep); the two modules that call agent-usage's library trap on nothing it answers, wait on no semaphore
             and hold no untyped JSON
  network    ClaudeAuth, ClaudeHooks, AgentUsageExchange and AgentUsageDirect ask nothing of the network: no URLSession, no request. And no
             module uses what may keep a request on the disk: the shared session, the default configuration, the shared URL cache
             (but for the one line of Net/SafeNet.swift that turns that cache off)
  imports    each module imports only what its layer may
  library    agent-usage's headers: CAgentUsageV2 declares no direct read, both copies of agent_usage.h are one; and no library or
             other built file is tracked
  package    Package.swift: no unsafeFlags, no package from elsewhere, Swift 6 everywhere
  tools      the shared tools are the ones SHA256SUMS lists
  secrets    fail-closed repo-wide scan of every tracked file for key shapes, non-placeholder email addresses and /Users/<name>/ paths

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
    "Lifecycle": ("AppLifecycle", APPLE | {"SafeFS", "SafeNet"}),
    "Net": ("SafeNet", APPLE | {"Darwin"}),
    "Privacy": ("AddressPrivacy", {"Foundation", "AppKit", "CoreImage", "Combine", "SwiftUI"}),
    "MenuRows": ("MenuRows", {"Foundation", "AppKit", "AddressPrivacy"}),
    "Exchange": ("AgentUsageExchange", APPLE | {"CAgentUsageV2", "ProfileCore", "SafeFS", "AppLifecycle"}),
    "Direct": ("AgentUsageDirect", APPLE | {"CAgentUsageDirect", "AgentUsageExchange", "ProfileCore", "SafeFS", "ClaudeAuth", "AppLifecycle"}),
}
KEYCHAIN = re.compile(r"\bimport\s+(Security|LocalAuthentication)\b|\bSec(Item|Keychain|Access|Trust|Key|Certificate|Identity)[A-Z]\w*"
                      r"|\bkSec[A-Z]\w*|find-generic-password|/usr/bin/security\b|KeychainSignIn")
SECRET = r"(?:\w*[tT]oken|\w*[aA]piKey|\w*[aA]ccessKey|\w*[pP]assword|\w*[sS]ecret|\w*[cC]redential)"
TOKENS = re.compile(rf"\bcase\s+{SECRET}\s*\(|\b(?:var|let)\s+{SECRET}\s*:\s*(?:String|Data|Substring)|[(,]\s*(?:\w+\s+)?{SECRET}\s*:\s*(?:String|Data|Substring)"
                    r"|\b(?:accessToken|refreshToken)\b")
NETWORK = re.compile(r"\b(?:NS)?URL(?:Session|Connection|Request)\w*|\bNSMutableURLRequest\b")
OFFLINE = ("Auth", "Hooks", "Exchange", "Direct")
# what may keep a request, and what it carries, on the disk (written out, or as `.shared` and `.default` where the type is told, or
# `.default` handed to anything as its `configuration:`; backticked `shared` and `default` are the same names)
KEEPS = re.compile(r"\b(?:NS)?URLSession[?!]?\s*(?:=\s*)?\.\s*(?:shared\b|`shared`)"
                   r"|(?:\b(?:NS)?URLSessionConfiguration[?!]?\s*(?:=\s*)?|configuration\s*:\s*)\.\s*(?:default\b|`default`)")
SHARED_CACHE = re.compile(r"\b(?:(?:NS)?URLCache|urlCache)[?!]?\s*(?:=\s*)?\.\s*(?:shared\b|`shared`)")
# the one file that may name the shared URL cache, and the one line it may do it with
CACHE_OFF_FILE = "Net/SafeNet.swift"
CACHE_OFF = re.compile(r"^[ \t]*URLCache\.shared = URLCache\(memoryCapacity: 0, diskCapacity: 0, directory: nil\)[ \t]*$", re.M)
# the one file that may hold a token, and the names of everything that leads to it
CREDENTIAL = "Direct/Credential.swift"
DIRECT = re.compile(r"\bC?AgentUsageDirect\b|\bagent_usage_direct\b|\bau_(?:claude_(?:read|ask)|cache_read|find_claude|eval|credential_\w+|reader_\w+|http_\w+)\b"
                    r"|\bAu(?:Host|Reader|Credential\w*|Http\w*)\b|\bDirect(?:Credential|SignIn|Reader|HTTP\w*)\b|\bCredentialSource\b")
# the modules that call agent-usage's library, and what none of them does with what it answers
BRIDGES = ("Exchange", "Direct")
TRAPS = re.compile(r"\b(?:fatalError|preconditionFailure|assertionFailure|precondition|assert)\(|\btry!|\bas!|\bunsafeBitCast\b|\bDispatchSemaphore\b"
                   r"|\b(?:usleep|nanosleep)\(|\bmain\.sync\b|\bJSONSerialization\b|\[\s*String\s*:\s*Any\s*\]|\bau_reader_restore\b")
# macOS <=26 Foundation Data.hash(into:) only hashes the first 80 bytes; ban Data hashing in all kit modules
DATA_HASH = re.compile(
    r"\.combine\(\s*(?!bytes\s*:)(?:Data\b|(?:[a-z_]\w*\.)*(?:data|bytes|body|payload|raw|blob|buffer|chunk|content|output|errors|input|[a-z_]\w*Data)\b(?!\s*\.\s*count\b))"
    r"|\bData\([^)]*\)\.hashValue\b"
    r"|\b(?:data|[a-z_]\w*Data|bytes|body|payload|raw|blob|buffer)\.hashValue\b"
    r"|\b(?:Data\([^)]*\)|data|[a-z_]\w*Data)\.hash\(\s*into\s*:"
    r"|\bSet\s*<\s*Data\s*>|\bDictionary\s*<\s*Data\s*,|\[\s*Data\s*:"
)
APPS = re.compile(r"cl[_-]?audit|cl[_-]?quick|UsageDock|usage-n-uf", re.I)

# Repo-wide fail-closed leak patterns (`secrets` gate)
MAX_SECRET_SCAN_FILE = 16 << 20
KEY_SHAPES = (
    ("key shape", re.compile(r"\b(?:sk-ant-|sk-proj-|sk-live-|sk-test-|sk_live_|sk_test_|pk_live_|pk_test_|rk_live_|rk_test_)[A-Za-z0-9_\-]{12,}")),
    ("key shape", re.compile(r"\bsk-[A-Za-z0-9]{20,}")),
    ("key shape", re.compile(r"\b(?:ghp|gho|ghs|ghu|ghr)_[A-Za-z0-9]{12,}")),
    ("key shape", re.compile(r"\bgithub_pat_[A-Za-z0-9_]{20,}")),
    ("key shape", re.compile(r"\bxox[baprs]-[A-Za-z0-9\-]{16,}")),
    ("key shape", re.compile(r"\b(?:AKIA|ASIA|ABIA|ACCA)[0-9A-Z]{16}\b")),
    ("private key", re.compile(r"-----BEGIN (?:RSA |EC |DSA |OPENSSH |PGP |ENCRYPTED )?PRIVATE KEY(?: BLOCK)?-----")),
    ("signed token", re.compile(r"\beyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}")),
)
EMAIL_RE = re.compile(r"(?<![A-Za-z0-9._%+\-])([A-Za-z0-9._%+\-]+)@([A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,})\b")
SAFE_EMAIL_DOMAIN = re.compile(r"(?:^|\.)example\.(?:com|org|net)$|\.(?:example|test|invalid|localhost)$|^users\.noreply\.github\.com$", re.I)
SAFE_EMAIL_LOCAL = {"noreply", "no-reply", "git"}
SAFE_EMAIL_EXACT = {"abcdefghijkl@mnopqrst.com"}
USER_PATH_RE = re.compile(r"/Users/([A-Za-z0-9._-]+(?: [A-Za-z0-9._-]+){1,3}(?=/)|[A-Za-z0-9._-]+(?![A-Za-z0-9._-]))")
SAFE_USERS = {"sample", "kim.sample", "someone.else", "sample user", "ann", "shared"}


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


def network(files):
    bad = grep([f for f in files if f[0] in OFFLINE], NETWORK, "asks the network")
    for _, p, t in files:
        # (the whole text, not line by line: `URLSession` and `.shared` may stand on two)
        body = code(t)
        if p == CACHE_OFF_FILE: body = CACHE_OFF.sub("", body, count=1)
        for pattern, what in ((KEEPS, "may keep a request on the disk"), (SHARED_CACHE, "uses the shared URL cache")):
            bad += [f"{p}:{body.count(chr(10), 0, m.start()) + 1} {what}: {' '.join(m.group(0).split())}" for m in pattern.finditer(body)]
    return bad


def unsafe(files):
    bad = (grep(files, re.compile(r"nonisolated\(unsafe\)"), "nonisolated(unsafe)")
           + grep(files, re.compile(r"\bNSLock\b|\bNSRecursiveLock\b"), "NSLock")
           + grep(files, DATA_HASH, "hashes Data (macOS <=26 80-byte bug)"))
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


def scan_secrets_text(path, text):
    """Scan one text (never echoes the matched value)."""
    bad = []
    for i, line in enumerate(text.splitlines(), 1):
        for kind, pat in KEY_SHAPES:
            if pat.search(line):
                bad.append(f"{path}:{i} {kind}")
        for m in EMAIL_RE.finditer(line):
            local, domain = m.group(1), m.group(2)
            addr = f"{local}@{domain}".lower()
            if addr in SAFE_EMAIL_EXACT or local.lower() in SAFE_EMAIL_LOCAL or SAFE_EMAIL_DOMAIN.search(domain):
                continue
            bad.append(f"{path}:{i} email address")
        for m in USER_PATH_RE.finditer(line):
            if m.group(1).lower() not in SAFE_USERS:
                bad.append(f"{path}:{i} personal path")
    return bad


def secrets(items=None):
    """Fail-closed repo-wide scan of every tracked file for key shapes, non-placeholder emails, and /Users/<name>/ paths."""
    if not KEY_SHAPES:
        return ["KEY_SHAPES is empty"]
    if items is not None:
        bad = []
        for path, text in items:
            bad += scan_secrets_text(path, path)
            bad += scan_secrets_text(path, text)
        return bad
    bad = []
    scanner = os.path.join(HERE, "secret-scan.py")
    try:
        sr = subprocess.run([sys.executable, "-I", "-B", scanner, "--self-test"],
                            cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True)
    except OSError as e:
        bad.append(f"secret-scan.py --self-test failed: {e}")
    else:
        if sr.returncode:
            bad.append("secret-scan.py --self-test failed: " + sr.stdout.strip())
    try:
        r = subprocess.run(["git", "ls-files", "-z"], cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    except OSError as e:
        return bad + [f"git ls-files failed: {e}"]
    if r.returncode:
        return bad + ["git ls-files failed: " + r.stderr.decode("utf-8", "replace").strip()]
    tracked = [p for p in r.stdout.decode("utf-8", "surrogateescape").split("\0") if p]
    if not tracked:
        return bad + ["git ls-files returned no tracked files"]
    for p in tracked:
        bad += scan_secrets_text(p, p)
        full = os.path.join(ROOT, p)
        if os.path.islink(full):
            try:
                bad += scan_secrets_text(p, os.readlink(full))
            except OSError as e:
                bad.append(f"{p}: cannot read symlink ({e})")
            continue
        if not os.path.isfile(full):
            bad.append(f"{p}: tracked file missing or unreadable")
            continue
        try:
            size = os.path.getsize(full)
        except OSError as e:
            bad.append(f"{p}: stat failed ({e})")
            continue
        if size > MAX_SECRET_SCAN_FILE:
            bad.append(f"{p}: too large to scan ({size} bytes)")
            continue
        try:
            with open(full, "rb") as f:
                data = f.read()
        except OSError as e:
            bad.append(f"{p}: read failed ({e})")
            continue
        bad += scan_secrets_text(p, data.decode("utf-8", "replace"))
    return bad


SOURCE = {"keychain": keychain, "tokens": tokens, "apps": apps, "unsafe": unsafe, "network": network, "imports": imports}
OTHER = {"library": library, "package": package, "tools": tools, "secrets": secrets}


def self_test():
    plant = {
        "keychain": [(d, f"{d}/X.swift", s) for d in ("Auth", "Net") for s in ("import Security", "let a = SecItemCopyMatching(q, &r)", 'run("/usr/bin/security")', "q[kSecClass]")],
        "tokens": [(d, f"{d}/X.swift", s) for d in ("Auth", "Net") for s in ("case token(String, expiresAt: Date?)", "public let token: String", "var accessToken = x",
                                                         "func f(_ apiKey: String)", "init(token: String)")]
                  + [("Direct", "Direct/Host.swift", "let bearerToken: String")]
                  + [("Exchange", "Exchange/X.swift", s) for s in ("internal import CAgentUsageDirect", "import AgentUsageDirect", "au_claude_read(r, &h)", "au_eval(op, i)", "var h = AuHost()",
                                                                   "au_credential_provide(s, 0, t, nil, 0, nil)", "au_reader_new(c, nil)", "let c: DirectCredential", "any CredentialSource")],
        "apps": [("Net", "Net/X.swift", 'let id = "usage-n-uf"'), ("Hooks", "Hooks/X.swift", 'let m = "Denied from cl_quick"'), ("Run", "Run/X.swift", "enum UsageDock {}"), ("Privacy", "Privacy/X.swift", "// cl_audit's")],
        "unsafe": [("Net", "Net/X.swift", "nonisolated(unsafe) var x = 1"), ("Net", "Net/X.swift", "let l = NSLock()"), ("Net", "Net/X.swift", "h.combine(body)"),
                   ("Core", "Core/X.swift", "nonisolated(unsafe) var x = 1"), ("Run", "Run/X.swift", "let l = NSLock()"),
                   ("Run", "Run/Running.swift", "usleep(5)"), ("Run", "Run/Running.swift", "DispatchSemaphore(value: 0)"),
                   ("Core", "Core/X.swift", "hasher.combine(data)"), ("Core", "Core/X.swift", "h.combine(self.rawData)"),
                   ("Core", "Core/X.swift", "h.combine(a.b.data)"),
                   ("Core", "Core/X.swift", "h.combine(Data(x))"), ("Core", "Core/X.swift", "let h = data.hashValue"),
                   ("Core", "Core/X.swift", "let h = Data(x).hashValue"), ("Core", "Core/X.swift", "let h = myData.hashValue"),
                   ("Core", "Core/X.swift", "var s = Set<Data>()"), ("Core", "Core/X.swift", "var d: [Data: Int] = [:]"),
                   ("Core", "Core/X.swift", "var d = Dictionary<Data, String>()"), ("Core", "Core/X.swift", "data.hash(into: &h)")]
                  + [(d, f"{d}/X.swift", s) for d in BRIDGES for s in ('fatalError("no reader")', "try! f()", "let o = x as! Y", "JSONSerialization.data(withJSONObject: o)", "var o: [String: Any]",
                                                                       "DispatchSemaphore(value: 0)", "usleep(5)", "DispatchQueue.main.sync { }", "precondition(x)", "au_reader_restore(s, nil)")],
        "network": [(d, f"{d}/X.swift", s) for d in OFFLINE for s in ("let s = URLSession.shared", "URLSession(configuration: c)", "let c = URLSessionConfiguration.ephemeral",
                                                                                "var r = URLRequest(url: u)", "NSURLConnection()")]
                   + [(d, f"{d}/X.swift", s) for d in MODULES for s in ("let s = URLSession.shared", "URLSession\n    .shared.dataTask(with: r)", "let s: URLSession = .shared",
                                                                        "let s = URLSession.`shared`", "URLSession\n    . `shared`.dataTask(with: r)", "let s: URLSession = .`shared`",
                                                                        "let c = URLSessionConfiguration.default", "let c: URLSessionConfiguration = .default",
                                                                        "URLSession(configuration: .default)", "URLSession.init(configuration: .default)",
                                                                        "AuthenticatedClient.send(r, configuration: .default)", "PublicClient.send(r, configuration: .default)",
                                                                        "PublicClient.send(r, configuration : . `default`)", "let c = URLSessionConfiguration.`default`",
                                                                        "let c: URLSessionConfiguration = .`default`", "let c = URLCache.shared", "c.urlCache = .shared",
                                                                        "let c = URLCache.`shared`", "c.urlCache = .`shared`",
                                                                        "URLCache.shared = URLCache(memoryCapacity: 0, diskCapacity: 0, directory: nil)")]
                   + [("Net", "Net/SafeNet.swift", s) for s in ("URLCache.shared.removeAllCachedResponses()", "let s = URLSession.shared",
                                                                "URLCache.shared = URLCache(memoryCapacity: 0, diskCapacity: 1, directory: nil)",
                                                                "let c = URLCache.shared; URLCache.shared = URLCache(memoryCapacity: 0, diskCapacity: 0, directory: nil)",
                                                                "URLCache.shared = URLCache(memoryCapacity: 0, diskCapacity: 0, directory: nil)\nURLCache.shared.diskCapacity = 9")],
        "imports": [("Exchange", "Exchange/X.swift", "import ClaudeAuth"), ("Net", "Net/X.swift", "import ClaudeAuth"), ("Net", "Net/X.swift", "import Security"),
                    ("Net", "Net/X.swift", "import CryptoKit"),
                    ("Core", "Core/X.swift", "import AppKit"), ("Run", "Run/X.swift", "import ProfileCore"), ("Privacy", "Privacy/X.swift", "@testable import Runs"),
                    ("Hooks", "Hooks/X.swift", "@_exported import ClaudeAuth"), ("SafeFS", "SafeFS/X.swift", "import struct AppKit.NSColor"),
                    ("Exchange", "Exchange/X.swift", "internal import CAgentUsageDirect"), ("Exchange", "Exchange/X.swift", "import AgentUsageDirect"), ("Exchange", "Exchange/X.swift", "import Security"),
                    ("Direct", "Direct/X.swift", "import Security"), ("Direct", "Direct/X.swift", "internal import CAgentUsageV2"), ("Auth", "Auth/X.swift", "import AgentUsageExchange")],
    }
    clean = [("Auth", "Auth/X.swift", '/* import Security */ // case token(String)\nlet s = "a // b" // cl_quick\n// no URLSession here\nlet keyHash8: String\nimport Foundation'),
             ("Core", "Core/X.swift", "h.combine(bytes: rawBuffer)\nh.combine(seconds)\nh.combine(data.count)\nh.combine(a.b.data.count)\nlet n = data.count"),
             ("Lifecycle", "Lifecycle/X.swift", "let s = URLSession(configuration: c)"),
             ("Net", "Net/X.swift", "import Darwin\nimport os\n// never URLSession.shared, URLSessionConfiguration.default or URLCache.shared\n"
                                    "let c = URLSessionConfiguration.ephemeral\nc.urlCache = nil\nfunc send(_ request: URLRequest, maxBytes: Int = defaultMaxBytes)\n"
                                    "PublicClient.send(r, configuration: .ephemeral)\nf(configuration: .defaults)"),
             ("Net", "Net/SafeNet.swift", "func off() {\n    URLCache.shared = URLCache(memoryCapacity: 0, diskCapacity: 0, directory: nil)\n}"),
             ("Direct", "Direct/Credential.swift", "private let accessToken: String"),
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
    secret_hits = [
        ("t.swift", "sk-ant-" + "api03-ABCDEF1234567890"),
        ("t.swift", "sk-" + "AbCdEf0123456789GhIjKl"),
        ("t.swift", "AKIA" + "0123456789ABCDEF"),
        ("t.swift", "ghp_" + "0123456789abcdef1234"),
        ("t.swift", "ghr_" + "0123456789abcdef1234"),
        ("t.swift", "-----BEGIN " + "PRIVATE KEY-----"),
        ("t.swift", "-----BEGIN " + "ENCRYPTED PRIVATE KEY-----"),
        ("t.swift", "-----BEGIN " + "PGP PRIVATE KEY BLOCK-----"),
        ("t.swift", "eyJhbGciOiJIUzI1NiJ9" + ".eyJzdWIiOiIxMjM0NTY3ODkwIn0." + "SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV"),
        ("t.swift", "person" + "@realcorp.io"),
        ("t.swift", "https://person" + "@realcorp.io/x"),
        ("t.swift", "/Users/" + "alice/projects"),
        ("t.swift", "/Users/" + "alice]"),
        ("t.swift", "/Users/" + "Jane Doe/Documents"),
    ]
    for path, text in secret_hits:
        found = secrets([(path, text)])
        if not found:
            bad.append(f"secrets misses: {path} ({len(text)} chars)")
        elif any(text in f for f in found):
            bad.append("secrets echoes matched value")
    secret_clean = [
        ("t.swift", "\n".join(["wu@example.com", "q@e.test", "alex@sub.example.net", "noreply@github.com",
                               "git@github.com:owner/repo.git", "123+bot@users.noreply.github.com", "abcdefghijkl@mnopqrst.com"])),
        ("t.swift", "\n".join(["/Users/sample/my-app", "/Users/kim.sample/.claude", "/Users/Sample User/docs",
                               "/Users/<name>/", "/Users/\\(n)"])),
    ]
    for f in secrets(secret_clean):
        bad.append(f"secrets finds what isn't there: {f}")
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
