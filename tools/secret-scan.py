#!/usr/bin/env python3
"""Finds words that must never be in a public repository, without naming them: the list holds only salted hashes.

  secret-scan.py --list FILE [PATH...]        scan files or folders (default: the files git tracks here); 1 when a word is found
  secret-scan.py --add --list FILE            read words from standard input, one a line, and add their hashes (never shown)
  secret-scan.py --self-test                  prove it finds a planted word, in every spelling it should

A word is one or more parts ("acme", "acme payroll"): a text is cut into runs of letters and digits, camelCase apart, in lower
case, and every run of 1 to MAX_PARTS neighbours, joined, is hashed and looked up. So "acme payroll", "ACME-Payroll", "acme_payroll",
"acmePayroll" and "acmepayroll" are one word. A finding names the file and the line, never the word.

The list (`--list FILE`, kept outside the public repository) is `salt <hex>` and then one SHA-256 a line, of the salt's bytes and the
word. The salt keeps the hashes from being looked up in a ready-made table; it does not keep a short, guessable word from
being tried against them. So put nothing here that would do harm once guessed: a password or a key is rotated, not listed.

It needs Python 3.8 and nothing else.
"""
import argparse
import hashlib
import os
import re
import secrets
import subprocess
import sys
import tempfile

MAX_PARTS = 4
MAX_FILE = 16 << 20
RUN = re.compile(r"[^\W_]+")
# a camelCase or letter-digit border inside a run
PIECE = re.compile(r"[A-Z]+(?![a-z])|[A-Z]?[^\WA-Z\d_]+|\d+")


def parts(text):
    """The text's parts in order, lower case."""
    out = []
    for run in RUN.findall(text):
        out += [p.lower() for p in PIECE.findall(run)] or [run.lower()]
    return out


def digest(salt, word):
    return hashlib.sha256(salt + word.encode("utf-8")).hexdigest()


def read_list(path):
    salt, hashes = None, set()
    with open(path, encoding="utf-8") as f:
        for n, line in enumerate(f, 1):
            line = line.split("#")[0].strip()
            if not line:
                continue
            m = re.fullmatch(r"salt ([0-9a-f]{32,})", line)
            if m and salt is None:
                salt = bytes.fromhex(m.group(1))
            elif re.fullmatch(r"[0-9a-f]{64}", line):
                hashes.add(line)
            else:
                sys.exit(f"{path}:{n}: neither the salt nor a hash (a word written here in the clear would be public)")
    if salt is None:
        sys.exit(f"{path}: no salt")
    return salt, hashes


def words_in(text):
    """Every word the text could be saying."""
    ps = parts(text)
    for i in range(len(ps)):
        for n in range(1, MAX_PARTS + 1):
            if i + n <= len(ps):
                yield "".join(ps[i:i + n])
    # and each run whole, however many pieces its spelling has
    for run in RUN.findall(text):
        yield run.lower()


def scan_text(name, text, salt, hashes, seen):
    found = []
    lines = text.splitlines()
    for n, line in enumerate(lines, 1):
        for w in set(words_in(line)):
            hit = seen.get(w)
            if hit is None:
                hit = seen[w] = digest(salt, w) in hashes
            if hit:
                found.append(f"{name}:{n}")
                break
    return found


def files_of(paths):
    if not paths:
        out = subprocess.run(["git", "ls-files", "-z"], check=True, stdout=subprocess.PIPE).stdout
        return [p for p in out.decode("utf-8", "surrogateescape").split("\0") if p]
    out = []
    for p in paths:
        if os.path.isdir(p):
            for folder, dirs, names in os.walk(p):
                dirs[:] = sorted(d for d in dirs if d not in (".git", ".build", "build", ".work"))
                out += [os.path.join(folder, n) for n in sorted(names)]
        elif os.path.exists(p):
            out.append(p)
        else:
            sys.exit(f"no such file: {p}")
    return out


def scan(paths, salt, hashes):
    found, seen, looked = [], {}, 0
    for p in files_of(paths):
        if os.path.islink(p) or not os.path.isfile(p):
            continue
        looked += 1
        found += [f"{f} (its name)" for f in scan_text(p, p, salt, hashes, seen)[:1]]
        if os.path.getsize(p) > MAX_FILE:
            found.append(f"{p}: too large to scan")
            continue
        with open(p, "rb") as f:
            data = f.read()
        # a binary is read too, as the text in it
        found += scan_text(p, data.decode("utf-8", "replace"), salt, hashes, seen)
    return looked, found


def add(path, words):
    salt, hashes = read_list(path)
    new = set()
    for w in words:
        joined = "".join(parts(w))
        if len(joined) < 4:
            sys.exit("a word of fewer than 4 letters would be found everywhere")
        if len(parts(w)) > MAX_PARTS and not re.fullmatch(RUN, w.strip()):
            sys.exit(f"a word has more than {MAX_PARTS} parts")
        new.add(digest(salt, joined))
    new -= hashes
    with open(path, "a", encoding="utf-8") as f:
        f.writelines(h + "\n" for h in sorted(new))
    print(f"{len(new)} added, {len(hashes) + len(new)} in the list")


def self_test():
    salt = secrets.token_bytes(16)
    hashes = {digest(salt, "quuxcorpledger")}
    hit = ["quuxcorp ledger", "Quuxcorp-Ledger", "quuxcorp_ledger.swift", "let quuxcorpLedger = 1", "QUUXCORPLEDGER", "x quuxcorpledger.y",
           "https://quuxcorp.ledger/", "QuuxcorpLedger"]
    miss = ["quuxcorp", "ledger", "quuxcorp the ledger", "quuxcorpledgers", "an ordinary line", ""]
    bad = [f"missed: case {i}" for i, t in enumerate(hit) if not scan_text("t", t, salt, hashes, {})]
    bad += [f"false find: case {i}" for i, t in enumerate(miss) if scan_text("t", t, salt, hashes, {})]
    with tempfile.TemporaryDirectory() as d:
        listed, planted = os.path.join(d, "list.txt"), os.path.join(d, "planted.txt")
        with open(listed, "w", encoding="utf-8") as f:
            f.write("# a list\nsalt " + salt.hex() + "\n")
        with open(planted, "w", encoding="utf-8") as f:
            f.write("nothing here\nbut Quuxcorp Ledger\n")
        run = [sys.executable, "-I", "-B", os.path.abspath(__file__), "--list", listed]
        ask = lambda *a, **k: subprocess.run(run + list(a), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True, **k)
        if ask(planted).returncode != 0:
            bad.append("an empty list finds something")
        if ask("--add", input="quuxcorp ledger\n").returncode != 0 or "quux" in open(listed, encoding="utf-8").read():
            bad.append("--add failed, or wrote the word")
        r = ask(planted)
        if r.returncode != 1 or "planted.txt:2" not in r.stdout or "uuxcorp" in r.stdout.lower():
            bad.append("the planted word isn't found by file and line, or is shown")
        with open(listed, "a", encoding="utf-8") as f:
            f.write("quuxcorp\n")
        if ask(planted).returncode == 0:
            bad.append("a word in the clear in the list is accepted")
        r_no_list = subprocess.run([sys.executable, "-I", "-B", os.path.abspath(__file__), planted],
                                   stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True)
        if r_no_list.returncode == 0:
            bad.append("missing --list is accepted")
    for b in bad:
        print("FAIL secret-scan: " + b)
    if not bad:
        print(f"secret-scan: self-test passed ({len(hit)} spellings found, {len(miss)} left alone)")
    return 1 if bad else 0


def main():
    a = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    a.add_argument("--list", default=None)
    a.add_argument("--add", action="store_true")
    a.add_argument("--self-test", action="store_true")
    a.add_argument("paths", nargs="*")
    o = a.parse_args()
    if o.self_test:
        return self_test()
    if not o.list:
        a.error("--list is required")
    if o.add:
        add(o.list, [w for w in sys.stdin.read().splitlines() if w.strip()])
        return 0
    salt, hashes = read_list(o.list)
    looked, found = scan(o.paths, salt, hashes)
    for f in found:
        print("FAIL secret-scan: a listed word in " + f)
    if not found:
        note = "" if hashes else ": the list is empty, so nothing was looked for"
        print(f"secret-scan: {looked} files, {len(hashes)} words listed, none found{note}")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
