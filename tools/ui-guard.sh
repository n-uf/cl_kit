#!/usr/bin/env bash
# The UI guard, for any app here: new UI goes in the app's UI module, not in its Sources/. It lists every view type in the
# source folder's *.swift (a SwiftUI View, ViewModifier, Shape, Layout, Scene, one of SwiftUI's style protocols or
# NSViewRepresentable; an AppKit NSView, NSPanel, NSWindow, NSMenu, NSButton ... subclass, a CALayer; a subclass of any of those
# that is itself a view type found here; declared or in an extension; swift-scan.awk, beside this file, does the reading) and
# every file that imports SwiftUI, and compares them with the app's committed baseline. Anything not in the baseline fails, and
# so does a baseline entry that is no longer in the source folder (a stale entry is a free slot). The baseline only ever
# shrinks: a line the copy at the merge-base with main lacks fails too, so a type moved or split goes into the UI module.
#
#   ui-guard.sh --root APP --module NAME [--module-dir DIR] [--sources DIR] [--baseline FILE] [--update-baseline | --list]
#
#   --root APP          the app's checkout
#   --module NAME       its UI module, as it is imported; --module-dir: where it is (default Modules/NAME)
#   --sources DIR       the folder that takes no new UI (default Sources)
#   --baseline FILE     today's entries (default scripts/ui-legacy.txt); no file: an empty one, nothing is allowed
#   --update-baseline   drops the entries that are gone; it never adds one
#   --list              prints what the folder holds now, without the baseline's `type`/`file`, so it can't be pasted in as one
#   UI_GUARD_MAIN=<ref> the baseline is compared with that ref's (its merge-base with HEAD; in a clone of one commit, the
#                       ref's own), and the run fails when it can't be. Without it main, then origin/main, is used where there is one
#
# Baseline lines: `type Sources/File.swift TypeName` and `file Sources/File.swift` (a file that imports SwiftUI); # comments.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="" module="" module_dir="" sources="Sources" legacy_file="scripts/ui-legacy.txt" update=0 list=0
usage() { sed -n '/^#   ui-guard.sh/p' "$0" | cut -c5- >&2; exit 64; }
while [ $# -gt 0 ]; do
  case "$1" in
    --update-baseline) update=1; shift; continue ;;
    --list) list=1; shift; continue ;;
    --root|--module|--module-dir|--sources|--baseline) [ $# -ge 2 ] || usage ;;
    *) usage ;;
  esac
  case "$1" in
    --root) root="$(cd "$2" && pwd -P)" ;;
    --module) module="$2" ;;
    --module-dir) module_dir="$2" ;;
    --sources) sources="$2" ;;
    --baseline) legacy_file="$2" ;;
  esac
  shift 2
done
[ -n "$root" ] && [ -n "$module" ] || usage
module_dir="${module_dir:-Modules/$module}"
baseline="$root/$legacy_file"
export LC_ALL=C

# every view type and SwiftUI-importing file, as baseline lines, sorted
found() {
  local files=("$root/$sources"/*.swift)
  [ -e "${files[0]}" ] || return 0
  awk -v mode=scan -v dir="$sources" -f "$here/swift-scan.awk" "${files[@]}" | sort -u
}
body() { grep -v '^[[:space:]]*#' | grep -v '^[[:space:]]*$' | sort -u || true; }
count() { if [ -n "$1" ]; then printf '%s\n' "$1" | wc -l | tr -d ' '; else echo 0; fi; }
only_first() { comm -23 <(printf '%s\n' "$1") <(printf '%s\n' "$2") | grep -v '^$' || true; }

[ -d "$root/$sources" ] || { echo "ui-guard: no $sources in $root" >&2; exit 1; }
current="$(found)"
[ "$list" = 1 ] && { printf '%s\n' "$current" | cut -d' ' -f2-; exit 0; }
legacy=""; [ ! -f "$baseline" ] || legacy="$(body < "$baseline")"

# whether the baseline grew against main's
grown="" main_ref="${UI_GUARD_MAIN:-}"
if [ "$(git -C "$root" rev-parse --show-toplevel 2>/dev/null)" = "$root" ]; then
  if [ -z "$main_ref" ]; then
    for r in main origin/main; do git -C "$root" rev-parse -q --verify "$r^{commit}" >/dev/null 2>&1 && { main_ref="$r"; break; }; done
  fi
  mb="$(git -C "$root" merge-base HEAD "${main_ref:-main}" 2>/dev/null)" || mb=""
  # (a clone of one commit holds no merge-base: then main's newest copy, which can only be smaller)
  [ -n "$mb" ] || [ -z "${UI_GUARD_MAIN:-}" ] || mb="$UI_GUARD_MAIN"
  if [ -n "$mb" ] && mainbase="$(git -C "$root" show "$mb:$legacy_file" 2>/dev/null)"; then
    grown="$(only_first "$legacy" "$(printf '%s\n' "$mainbase" | body)")"
  elif [ -n "${UI_GUARD_MAIN:-}" ]; then
    echo "ui-guard: $UI_GUARD_MAIN has no $legacy_file here: whether the baseline grew can't be judged" >&2; exit 1
  fi
elif [ -n "$main_ref" ]; then
  echo "ui-guard: UI_GUARD_MAIN is set, but $root is no git checkout of its own: whether the baseline grew can't be judged" >&2; exit 1
fi

new="$(only_first "$current" "$legacy")"
gone="$(only_first "$legacy" "$current")"

if [ "$update" = 1 ]; then
  if [ -n "$gone" ]; then
    { grep '^[[:space:]]*#' "$baseline" || true; comm -12 <(printf '%s\n' "$legacy") <(printf '%s\n' "$current") | grep -v '^$' || true; } > "$baseline.tmp"
    mv "$baseline.tmp" "$baseline"
    echo "ui-guard: dropped $(count "$gone") entries that are gone from $sources/:"
    printf '%s\n' "$gone" | sed 's/^/  /'
  else
    echo "ui-guard: nothing to drop; the baseline is as small as $sources/ allows"
  fi
fi

if [ -n "$grown" ]; then
  echo "ui-guard: $legacy_file has $(count "$grown") lines that main's copy (at the merge-base) lacks: the baseline only shrinks." >&2
  printf '%s\n' "$grown" | sed 's/^/  /' >&2
  echo "  (a type moved or split in $sources/ is a new line: move it into $module_dir/ instead)" >&2
  exit 1
fi
if [ -n "$new" ]; then
  echo "ui-guard: new UI goes in $module_dir/ (module $module), not $sources/." >&2
  while read -r kind file name; do
    case "$kind" in
      type) echo "  view type $name in $file is not in $legacy_file" >&2 ;;
      file) echo "  $file imports SwiftUI and is not in $legacy_file (SwiftUI belongs in $module_dir/)" >&2 ;;
    esac
  done <<< "$new"
  exit 1
fi
if [ -n "$gone" ] && [ "$update" = 0 ]; then
  echo "ui-guard: $legacy_file lists $(count "$gone") entries that are no longer in $sources/: run --update-baseline (it only removes)." >&2
  printf '%s\n' "$gone" | sed 's/^/  /' >&2
  exit 1
fi
[ "$update" = 1 ] || echo "ui-guard: ok ($(grep -c '^type ' <<< "$current" || true) legacy view types, $(grep -c '^file ' <<< "$current" || true) SwiftUI files, none new)"
