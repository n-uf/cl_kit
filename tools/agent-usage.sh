#!/usr/bin/env bash
# agent-usage's C library, and the two modules that call it (AgentUsageExchange, AgentUsageDirect). The kit holds the library's headers
# and never the library: a manifest may name neither a folder outside the package nor a linker's search path, so this passes them.
#
#   agent-usage.sh split                    needs no library: AgentUsageExchange calls nothing but what agent_usage.h declares, a direct read
#                                           can't be named through CAgentUsageV2, and the two copies of agent_usage.h are one text
#   agent-usage.sh link                     real programs: one on AgentUsageExchange links with the minimal library alone and holds no
#                                           direct read, and the same with the providers library when the folder has it; one on
#                                           AgentUsageDirect links with the consumer library and not with the minimal
#   agent-usage.sh test [ARGUMENT...]       `swift test` with the tests of both modules in it, each linked with its own variant
#
# `link` and `test` take the library from the folder AGENT_USAGE_LOCAL names: a release's assets (libagent_usage-mac-minimal.a,
# libagent_usage-mac-consumer.a, the headers) or a checkout's dist/ (mac-minimal/ and mac-consumer/, each with its own). Both must be
# there; the providers variant (libagent_usage-mac-providers.a or mac-providers/) may be. Its headers must be the ones here: a library of
# another version is refused.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
kit="$(cd "$here/.." && pwd)"
links="$kit/.build/agent-usage"
work=""; red=0
usage() { sed -n '/^#   agent-usage.sh/,/^#$/p' "$0" | cut -c5- >&2; exit 64; }
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; red=1; }

# what only the direct read has, by the header that declares it
declared() { clang -E -P -x c "$1" | grep -oE '\bau_[a-z0-9_]+\(' | tr -d '(' | sort -u; }      # (a comment names functions too: -E drops them)
exchange_names() { declared "$kit/CAgentUsageV2/agent_usage.h"; }
direct_names() { comm -23 <(declared "$kit/CAgentUsageDirect/agent_usage_direct.h") <(exchange_names); }

# the variants under names of their own in $links, whichever way the folder has them; providers only when it is there
find_library() {
  local from="${AGENT_USAGE_LOCAL:-}" v lib headers
  [ -n "$from" ] || { echo "agent-usage.sh: set AGENT_USAGE_LOCAL to the folder with agent-usage's libraries" >&2; exit 64; }
  from="$(cd "$from" && pwd)"
  rm -rf "$links"; mkdir -p "$links"
  for v in minimal providers consumer; do
    lib="$from/libagent_usage-mac-$v.a"; headers="$from"
    [ -f "$lib" ] || { lib="$from/mac-$v/libagent_usage.a"; headers="$from/mac-$v"; }
    if [ "$v" = providers ] && [ ! -f "$lib" ]; then continue; fi
    [ -f "$lib" ] || { echo "agent-usage.sh: no $v library in the folder" >&2; exit 66; }
    cmp -s "$headers/agent_usage.h" "$kit/CAgentUsageV2/agent_usage.h" || { echo "agent-usage.sh: the $v library's agent_usage.h isn't the one here" >&2; exit 65; }
    [ "$v" != consumer ] || cmp -s "$headers/agent_usage_direct.h" "$kit/CAgentUsageDirect/agent_usage_direct.h" ||
      { echo "agent-usage.sh: the library's agent_usage_direct.h isn't the one here" >&2; exit 65; }
    ln -s "$lib" "$links/libagent_usage-mac-$v.a"
  done
}

modules() {
  . "$kit/scripts/modules.sh"
  work="$(mktemp -d "${TMPDIR:-/tmp}/cl_kit-agent-usage.XXXXXX")"
  trap 'rm -rf "$work"' EXIT
  kit_build "$work/m" -Onone && kit_build_exchange "$work/m" -Onone && kit_build_direct "$work/m" -Onone
}

# program NAME SOURCE [link flags...]: 0 when it compiles and links; its log in $work/log
program() {
  local name="$1" flags=() f; printf '%s\n' "$2" > "$work/$name.swift"; shift 2
  while IFS= read -r f; do flags+=("$f"); done < <(kit_link "$work/m")
  swiftc -swift-version 6 -parse-as-library -target "$kit_target" -package-name probe -I "$work/m" -o "$work/$name" "$work/$name.swift" "$@" "${flags[@]}" > "$work/log" 2>&1
}

# security_calls ARCHIVE...: what they call of the Security framework, one a line; not 0 when their symbols can't be read. nm's word is
# taken whole, then searched: under pipefail a `nm | grep -q` that finds one early breaks nm's pipe, and that would read as "none"
security_calls() {
  local undefined
  undefined="$(nm -u "$@" 2>/dev/null)" && [ -n "$undefined" ] || return 1
  grep -E '_(OBJC_CLASS_\$_)?(Sec[A-Z]|kSec)' <<<"$undefined" || [ $? -eq 1 ]
}

# an archive that calls it, the name before more others than a pipe holds
plant_security_call() {
  local n; n="$(seq 10000 14000)"
  { echo 'void SecItemCopyMatching(void);'; sed 's/.*/void zz_a_name_that_only_fills_the_pipe_&(void);/' <<<"$n"
    echo 'void planted(void) { SecItemCopyMatching();'; sed 's/.*/zz_a_name_that_only_fills_the_pipe_&();/' <<<"$n"; echo '}'; } > "$work/planted.c"
  clang -c -o "$work/planted.o" "$work/planted.c" && ar rcs "$work/planted.a" "$work/planted.o"
}

split() {
  local extra calls security
  if cmp -s "$kit/CAgentUsageV2/agent_usage.h" "$kit/CAgentUsageDirect/agent_usage.h"; then pass "headers: one agent_usage.h"; else fail "headers: two versions of agent_usage.h"; fi
  [ "$(direct_names | grep -c '^au_reader_')" -ge 5 ] || fail "headers: the direct read's functions couldn't be read"
  # captured whole, then searched: an early end of a pipe must not read as "nothing found"
  calls="$(nm -u "$work/m/libAgentUsageExchange.a" 2>/dev/null | grep -oE '\b_au_[a-z0-9_]+' | cut -c2- | sort -u)"
  extra="$(comm -23 <(printf '%s\n' "$calls") <(exchange_names))"
  if [ -n "$calls" ] && [ -z "$extra" ]; then pass "AgentUsageExchange calls $(wc -l <<<"$calls" | tr -d ' ') functions, all of agent_usage.h"; else fail "AgentUsageExchange calls what agent_usage.h doesn't have: ${extra:-nothing found}"; fi
  # first that the look can fail: a call planted early in a long list is found, and an archive that isn't there is no "none"
  if plant_security_call && security="$(security_calls "$work/planted.a")" && [ "$security" = _SecItemCopyMatching ] && ! security_calls "$work/planted.a" "$work/none.a" > /dev/null
  then pass "a planted call of the Security framework is found"; else fail "a planted call of the Security framework isn't found"; fi
  if ! security="$(security_calls "$work/m/libAgentUsageExchange.a" "$work/m/libAgentUsageDirect.a")"; then fail "the modules' symbols couldn't be read"
  elif [ -n "$security" ]; then fail "a module calls the Security framework: $(sort -u <<<"$security" | tr '\n' ' ')"
  else pass "neither module calls the Security framework"; fi
  if program named 'import CAgentUsageV2
@main enum P { static func main() { print(au_claude_read(nil, nil) as Any) } }' -c; then fail "a direct read can be named through CAgentUsageV2"
  elif grep -q "cannot find 'au_claude_read' in scope" "$work/log"; then pass "a direct read can't be named through CAgentUsageV2"
  else fail "the program that names a direct read failed for another reason"; cat "$work/log"; fi
}

# on_exchange VARIANT PRODUCTS: a program on AgentUsageExchange links with that library alone, runs, finds just these products in it
# (as Swift prints them) and holds no direct read
on_exchange() {
  local v="$1" products="$2" f flags=() symbols place exchange='import AgentUsageExchange
import Foundation
@main enum P { static func main() async throws {
  let e = UsageExchange(.init(owner: URL(fileURLWithPath: "/nonexistent"), notificationPrefix: "test"))
  print(UsageExchange.libraryVersion, try await e.providers().map(\.product.rawValue), try await e.signInLocks().path)
  await e.close()
} }'
  while IFS= read -r f; do flags+=("$f"); done < <(kit_exchange_link "$work/m" "$links/libagent_usage-mac-$v.a")
  if program "exchange_$v" "$exchange" "${flags[@]}" && place="$("$work/exchange_$v")"; then
    pass "a program on AgentUsageExchange links with the $v library alone, and runs: ${place%%]*}]"
    case "$place" in *" [$products] "*) pass "its providers are $products" ;; *) fail "its providers aren't $products" ;; esac
    # a shell, a launch agent and a check each have an environment of their own, and one lock folder
    if [ "$place" = "$(TMPDIR="$work" HOME="$work" "$work/exchange_$v")" ]; then pass "the locks are in one folder, whatever \$TMPDIR and \$HOME say"; else fail "\$TMPDIR or \$HOME moves the lock folder"; fi
    symbols="$(nm "$work/exchange_$v" | grep -oE '\b_au_[a-z0-9_]+' | cut -c2- | sort -u)"
    if [ -n "$symbols" ] && [ -z "$(comm -12 <(printf '%s\n' "$symbols") <(direct_names))" ]; then pass "it holds none of the direct read's functions"
    else fail "it holds a direct read, or its symbols couldn't be read"; fi
  else fail "a program on AgentUsageExchange doesn't link with the $v library, or doesn't run"; cat "$work/log"; fi
}

link() {
  local f consumer=() mixed=()
  while IFS= read -r f; do consumer+=("$f"); done < <(kit_direct_link "$work/m" "$links/libagent_usage-mac-consumer.a")
  while IFS= read -r f; do mixed+=("$f"); done < <(kit_direct_link "$work/m" "$links/libagent_usage-mac-minimal.a")
  local reader='import AgentUsageDirect
import ClaudeAuth
@main enum P { static func main() throws {
  struct Limit: Encodable { var percent = 100, mode = "display", now = 1_800_000_000 }
  struct Full: Decodable { var rounded100: Bool }
  print(try UsageRules.eval("limit.full", Limit(), as: Full.self).rounded100, StoredCredential.self, DirectReader.self)
} }'
  on_exchange minimal '"claude"'
  if [ -e "$links/libagent_usage-mac-providers.a" ]; then on_exchange providers '"claude", "codex", "antigravity"'; else echo "SKIP the folder has no providers library"; fi
  if program reader "$reader" "${consumer[@]}" && "$work/reader"; then pass "a program on AgentUsageDirect links with the consumer library, and runs"
  else fail "a program on AgentUsageDirect doesn't link with the consumer library"; cat "$work/log"; fi
  if program mixed "$reader" "${mixed[@]}"; then fail "a program on AgentUsageDirect links with the minimal library"
  elif grep -q '_au_eval' "$work/log"; then pass "it doesn't link with the minimal library: there is no direct read in it"
  else fail "linking it with the minimal library failed for another reason"; cat "$work/log"; fi
}

case "${1:-}" in
  split) modules; split; exit "$red" ;;
  link) find_library; modules; link; exit "$red" ;;
  test) shift; find_library; cd "$kit"; exec swift test -Xlinker -L"$links" "$@" ;;
  *) usage ;;
esac
