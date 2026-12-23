# Reads Swift source for the UI guard (ui-guard.sh) and the static gates (static-gates.sh). Comments (line and
# block, nested) are cut and string literals emptied first (a `//` inside a string is not a comment, a declaration inside
# a string or comment is no declaration; interpolations are code again), one output line per input line.
#   awk -v mode=clean -f swift-scan.awk File.swift...          the cleaned code, line for line
#   awk -v mode=scan [-v dir=Sources] -f swift-scan.awk Sources/*.swift
#         prints `type <dir>/File.swift Name` for each view type and `file <dir>/File.swift` for each file that imports
#         SwiftUI. A view type is a struct, class, enum, extension, actor or protocol with a view parent: a SwiftUI View,
#         ViewModifier, Shape, Layout, Scene or one of its style protocols, an NSViewRepresentable, an AppKit view, panel, window, button, control,
#         slider ..., a CALayer; or a parent that is itself a view type found in this run and visible from the subclass
#         (to a fixed point: `final class X: SomeBaseView`, a local `protocol P: View` and its conformers). Visible means
#         top level, or declared in a type around the subclass (`class C { class Base: NSView {}; class Sub: Base {} }`
#         flags both; a top-level `enum Kind: Anchor` is not a view because some type nests an `Anchor`). (The baseline
#         always equals the tree, so the types found here are the baseline's.) A declaration's header may run over lines
#         up to its `{`, and a declaration may follow a `{`, `;` or `}` on a line. The same name twice in one file (nested
#         types) is Name, Name#2, Name#3. Raw strings (#"..."#) are read as such.

function clean(s,   out, i, n, k, c, c2, c3) {
  out = ""; n = length(s)
  for (i = 1; i <= n; i++) {
    c = substr(s, i, 1); c2 = substr(s, i, 2); c3 = substr(s, i, 3)
    if (blk > 0) {
      if (c2 == "*/") { blk--; i++ } else if (c2 == "/*") { blk++; i++ }
      continue
    }
    if (instr) {
      # a raw string #"..."# (hn hashes): a backslash is an escape, and \( an interpolation, only with hn hashes after it;
      # it closes only on a quote with hn hashes after it
      if (c == "\\" && (hn == 0 || substr(s, i + 1, hn) == hs)) {
        i += hn
        if (substr(s, i + 1, 1) == "(") { nst++; saved[nst] = instr; savedh[nst] = hn; saveds[nst] = hs; pd[nst] = 0; instr = 0; i++ }
        else i++
        continue
      }
      if (instr == 1 && c == "\"" && substr(s, i + 1, hn) == hs) { instr = 0; out = out "\""; i += hn; continue }
      if (instr == 2 && c3 == "\"\"\"" && substr(s, i + 3, hn) == hs) { instr = 0; out = out "\"\"\""; i += 2 + hn; continue }
      continue
    }
    if (c2 == "//") break
    if (c2 == "/*") { blk++; i++; continue }
    if (c == "#") {
      # #"..."#, ##"..."##, #"""...""" : count the hashes
      for (k = 0; substr(s, i + k, 1) == "#"; k++) {}
      if (substr(s, i + k, 1) == "\"") {
        hn = k; hs = substr(s, i, k)
        if (substr(s, i + k, 3) == "\"\"\"") { instr = 2; out = out "\"\"\""; i += k + 2 } else { instr = 1; out = out "\""; i += k }
        continue
      }
    }
    if (c3 == "\"\"\"") { hn = 0; hs = ""; instr = 2; out = out "\"\"\""; i += 2; continue }
    if (c == "\"") { hn = 0; hs = ""; instr = 1; out = out "\""; continue }
    if (nst > 0) {
      if (c == "(") pd[nst]++
      else if (c == ")") { if (pd[nst] == 0) { instr = saved[nst]; hn = savedh[nst]; hs = saveds[nst]; nst--; continue } pd[nst]-- }
    }
    out = out c
  }
  if (instr == 1) { instr = 0; nst = 0; hn = 0; hs = "" }
  return out
}

# the part of a declaration line after its attributes and modifiers
function strip_mods(line) {
  sub(/^[[:space:]]+/, "", line)
  while (1) {
    if (match(line, /^@[A-Za-z_][A-Za-z0-9_]*(\([^)]*\))?[[:space:]]+/)) { line = substr(line, RLENGTH + 1); continue }
    if (match(line, /^(public|private|fileprivate|internal|package|open|final|indirect|nonisolated|distributed)[[:space:]]+/)) { line = substr(line, RLENGTH + 1); continue }
    break
  }
  return line
}

# a parent that makes a type a view type by itself
function seed(p) {
  if (p ~ /^(View|ViewModifier|Shape|InsettableShape|Layout|GeometryEffect|Transition|Scene|Commands|ToolbarContent|PreviewProvider|NSViewRepresentable|NSViewControllerRepresentable|NSHostingView|NSHostingController|NSSlider|NSStepper|NSSwitch|NSPopover|NSMenu)$/) return 1
  # SwiftUI's own style protocols, by name (a generic *Style also catches Foundation's FormatStyle, ShapeStyle and the like)
  if (p ~ /^(ButtonStyle|PrimitiveButtonStyle|ToggleStyle|LabelStyle|MenuStyle|PickerStyle|TextFieldStyle|ListStyle|GroupBoxStyle|ProgressViewStyle|GaugeStyle|FormStyle|LabeledContentStyle|DatePickerStyle|ControlGroupStyle|DisclosureGroupStyle|TableStyle)$/) return 1
  if (p ~ /^NS[A-Za-z]*(View|Panel|Window|Button|Control|TextField|Cell|ViewController|WindowController)$/) return 1
  if (p ~ /^CA[A-Za-z]*Layer$/) return 1
  return 0
}

# one declaration that starts `text` (line i of the file, or what follows a `{` or `;` on it); its header may run on
function decl(text, i, depth,   j, name, rest, np, k, parts, p, hit) {
  # (j, k, p are reused below for the scope; the parent loop is done by then)
  text = strip_mods(text)
  if (!match(text, /^(struct|class|enum|extension|actor|protocol)[[:space:]]+/)) return
  for (j = i; text !~ /\{/ && j < i + 10 && j < n; j++) text = text " " strip_mods(cl[j + 1])
  sub(/^(struct|class|enum|extension|actor|protocol)[[:space:]]+/, "", text)
  if (!match(text, /^[A-Za-z_][A-Za-z0-9_.]*/)) return
  name = substr(text, 1, RLENGTH); rest = substr(text, RLENGTH + 1)
  if (name ~ /^(func|var|let|init|subscript|deinit|typealias|associatedtype)$/) return
  pend = name; pend_depth = depth          # its scope opens at the next `{` of this depth (finish_file)
  while (sub(/<[^<>]*>/, "", rest)) {}
  sub(/[[:space:]]+where[[:space:]].*$/, "", rest); sub(/\{.*$/, "", rest)
  if (rest !~ /^[[:space:]]*:/) return
  sub(/^[[:space:]]*:/, "", rest)
  gsub(/&/, ",", rest)                                   # `View & Equatable`: each is a parent
  np = split(rest, parts, ",")
  hit = 0; dn++
  dpar[dn] = ""
  for (k = 1; k <= np; k++) {
    p = parts[k]
    while (sub(/^[[:space:]]*@[A-Za-z_][A-Za-z0-9_]*(\([^)]*\))?[[:space:]]*/, "", p)) {}   # `@MainActor View`: the attribute is not the parent
    gsub(/[[:space:]]/, "", p); sub(/^(SwiftUI|AppKit|QuartzCore|Foundation)\./, "", p)
    if (p == "") continue
    dpar[dn] = dpar[dn] "," p
    if (seed(p)) hit = 1
  }
  dfile[dn] = rel; dname[dn] = name; dview[dn] = hit
  # where it is declared: the type it sits in (its last name part), and every type name around it. A parent name is
  # looked up from there, as Swift does: top level, or a type that sits in one of the types around the declaration.
  dscope[dn] = ""; dchain[dn] = "|"
  if (sp > 0) { k = split(sname[sp], parts, "."); dscope[dn] = parts[k] }
  for (j = 1; j <= sp; j++) { k = split(sname[j], parts, "."); for (p = 1; p <= k; p++) dchain[dn] = dchain[dn] parts[p] "|" }
}

function finish_file(   i, p, line, ch, depth) {
  depth = 0; sp = 0; pend = ""
  for (i = 1; i <= n; i++) {
    line = cl[i]
    if (line ~ /(^|[;{])[[:space:]]*(@[A-Za-z_][A-Za-z0-9_]*[[:space:]]+)*import[[:space:]]+((struct|class|enum|protocol|typealias|func|var|let)[[:space:]]+)?SwiftUI([^A-Za-z0-9_]|$)/) files[rel] = 1
    decl(line, i, depth)
    for (p = 1; p <= length(line); p++) {
      ch = substr(line, p, 1)
      if (ch == "}") {
        depth--
        while (sp > 0 && sdepth[sp] > depth) sp--
        decl(substr(line, p + 1), i, depth)
      } else if (ch == "{" || ch == ";") {
        if (ch == "{") {
          if (pend != "" && depth == pend_depth) { sp++; sname[sp] = pend; sdepth[sp] = depth + 1 }
          pend = ""; depth++
        }
        decl(substr(line, p + 1), i, depth)
      }
    }
  }
}

# can the parent name p be meant by declaration d: a view type at top level, or one declared in a type around d
function resolves(p, d,   cs, nc, c) {
  if ((p SUBSEP "") in vis) return 1
  nc = split(dchain[d], cs, "|")
  for (c = 1; c <= nc; c++) if (cs[c] != "" && (p SUBSEP cs[c]) in vis) return 1
  return 0
}

FNR == 1 {
  if (mode == "scan" && NR > 1) finish_file()
  blk = 0; instr = 0; nst = 0; n = 0; hn = 0; hs = ""
  m = split(FILENAME, fa, "/"); rel = (dir == "" ? "Sources" : dir) "/" fa[m]
}
mode == "clean" { print clean($0); next }
{ cl[++n] = clean($0) }
END {
  if (mode != "scan") exit
  finish_file()
  # a parent is a view type the scan found and the subclass can see (resolves): a top-level one, or one in a type around the
  # subclass. A nested `Anchor` is no `: Anchor` at top level, but is for a sibling class of the same type.
  for (d = 1; d <= dn; d++) if (dview[d]) vis[dname[d] SUBSEP dscope[d]] = 1
  do {
    changed = 0
    for (d = 1; d <= dn; d++) {
      if (dview[d]) continue
      np = split(dpar[d], ps, ",")
      for (k = 2; k <= np; k++) if (resolves(ps[k], d)) { dview[d] = 1; vis[dname[d] SUBSEP dscope[d]] = 1; changed = 1; break }
    }
  } while (changed)
  for (d = 1; d <= dn; d++) {
    if (!dview[d]) continue
    c = ++seen[dfile[d] SUBSEP dname[d]]
    print "type " dfile[d] " " dname[d] (c > 1 ? "#" c : "")
  }
  for (r in files) print "file " r
}
