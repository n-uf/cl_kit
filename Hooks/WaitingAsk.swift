// ClaudeHooks · Waiting on you, "ask": answering a Claude Code permission prompt from an app's buttons. A piece of its own,
// next to the shared Waiting entries and not part of them: one PermissionRequest hook entry and the helper it runs. Only an
// app that shows the buttons (cl_quick) installs or removes it; an app that only lists what waits (cl_audit) never does,
// and installing or removing the shared entries (WaitingHooks.swift) never adds or takes out this one.
//
// What Claude Code does, as tried live (2.1.326 to 2.1.335): a PermissionRequest hook gets the request as JSON on its
// input while the session draws its own dialog at once, so a hook that waits blocks nothing. No output (exit 0) changes
// nothing: the normal dialog stays. After a wait, `{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":
// {"behavior":"allow"}}}` stands in for the dialog and the tool runs; `"deny"` with a `message` denies it. A person who
// answers in the terminal first: a No or Esc sends the hook SIGTERM; a Yes sends it nothing, so left alone the hook goes on
// until its timeout or until claude exits (the helper's `moved()` is what notices that answer: see below).
// A question (the AskUserQuestion tool) is answered the same way with one more field: allow, and `updatedInput` = the tool's
// input plus `answers` (each question's text -> the chosen option's label, several labels joined with ", ", a typed answer
// as its own text). Tried live on 2.1.335 with a hook that waited 8 s: the question dialog was drawn in the terminal first,
// closed by itself when the answer came, and Claude went on with it. Not tried live: a typed answer, several choices,
// several questions in one call, and a person answering in the terminal first (the status-file look below is the one for
// permissions: it is not known to see a question dialog the same way). A plan (ExitPlanMode) is still never asked.
//
// So the helper answers only when somebody is there to ask, and leaves the moment its answer would be useless:
//   - nobody listening (no fresh heartbeat of a live app in the app's ask folder): no output, at once;
//   - otherwise it writes the request into the ask folder and waits for an answer file with its id: `allow` and `deny`
//     are the two decisions for a permission, the answer form (`answerForm`) the only one for a question, anything else (or
//     a malformed answer) prints nothing;
//   - it stops and prints nothing when the app stops beating, claude exits, the person answered elsewhere (the transcript
//     grew a user line past the request, or the session's own status file says busy or idle since), or its cap runs out
//     (a cap of 0, `noDeadline`, has no deadline of the app's: the other signals and SIGTERM end it, so the buttons stay as
//     long as Claude Code's own dialog is open; SIGTERM is Claude Code's word for a No or Esc, while a Yes in the terminal
//     sends nothing and is caught by `moved()`; as a last resort the helper itself ends at `noDeadlineHelperLimit`, before
//     the entry's `timeout` of 3600);
//   - it always removes its request and answer, SIGTERM included, and leaves a one-word mark (`answered`, `elsewhere`,
//     `gone`, `timeout`, `ignored`) in `end/` for the app, which reads it once.
// The channel's app side is in WaitingAskChannel.swift. There is exactly one entry per Claude Code folder, whichever app
// wrote it: it is known by `Ask.mark`, not by the helper's path, so an older or foreign copy is replaced, never joined by
// a second. Two entries that both answer would leave open which one wins; this never makes two.

import ClaudeAuth
import Foundation
import Runs

extension Waiting {
    public enum Ask {
        /// The start of the entry's command: how a copy of it is known again, whoever wrote it and wherever its helper is.
        public static let mark = ": cl_kit_ask;"

        /// The hook event the entry is under.
        public static let event = "PermissionRequest"

        /// How long the helper waits for an answer, in seconds, unless the install says otherwise (0: no deadline).
        public static let defaultCap = 120
        /// What an install may ask for (anything else is brought into it), besides `noDeadline`.
        public static let capRange = 5...900
        /// A cap of 0: no deadline. The helper then ends only on its real signals (the app stops beating, claude exits, the
        /// person answered elsewhere, which `moved()` notices for a Yes in the terminal, or SIGTERM, which Claude Code sends
        /// for a No or Esc), so the app's buttons stay answerable as long as Claude Code's own dialog is open. Only a
        /// last-resort limit (`noDeadlineHelperLimit`) bounds it by time. Never the default, always asked for.
        public static let noDeadline = 0
        /// What Claude Code's `timeout` for the entry adds to the cap, in seconds: the helper ends first, by itself.
        public static let margin = 15
        /// Claude Code's `timeout` for an entry with no deadline: finite always, the last backstop, never unlimited.
        public static let noDeadlineTimeout = 3600
        /// How long a helper with no deadline waits at most, in seconds: it ends (`timeout`) by itself before Claude Code's
        /// backstop does.
        public static let noDeadlineHelperLimit = noDeadlineTimeout - margin
        /// How long past its time the listener keeps a request whose helper pid still looks alive, in seconds: a request
        /// file left by a killed helper (SIGKILL, power loss) whose pid was reused is never an answerable phantom for long.
        public static let staleGrace = 30

        /// The words of a denial, which Claude shows the model: fixed, plain, JSON-safe, naming no app.
        public static let denyMessage = "Denied by the person"

        /// The most input the helper takes (more, and it prints nothing: the normal dialog stays; a request is shown whole
        /// or not at all).
        public static let maxInput = 256 << 10

        /// A heartbeat younger than this (seconds) counts as an app listening; `Listener` beats every `Listener.beat`.
        public static let fresh = 10

        // MARK: answering a question

        /// The word that starts the answer form of a question: `answer <digest>`, then one line for each question.
        public static let answerWord = "answer"
        /// The most questions one AskUserQuestion holds (Claude Code's own limit, 1 to 4).
        public static let maxQuestions = 4
        /// The most one answer holds, in UTF-8 bytes (a typed answer, or the chosen labels joined).
        public static let maxAnswerBytes = 2000
        /// The most an answer file holds, in bytes: the first line (`answer` and the 64-character digest) and, for each of
        /// `maxQuestions` questions, an answer of `maxAnswerBytes` in base64, with room to spare. The 80-byte limit of
        /// `allow` and `deny` is a limit of those forms, not of this one.
        public static let maxAnswerFile = 16384
        /// How long the helper waits for the tool that builds the JSON, in seconds, before it gives that answer up (nothing is
        /// printed, `ignored`).
        public static let buildLimit = 15
        /// What the build leaves unused before Claude Code's own timeout for the entry (counted from the helper's start), in
        /// seconds: room for the looks after the build and for the print.
        public static let buildSlack = 3

        /// The text of an answer file for a question: `answer <digest>` and then, in the order of the request's questions
        /// (`Request.questions`), one line each with the answer as UTF-8 in base64 (standard alphabet, padded, no line
        /// breaks); every line ends with a line break. nil when it can't be one: no digest of 64 lowercase hex characters,
        /// no answer or more than `maxQuestions`, an answer that is empty or only white space, longer than `maxAnswerBytes`
        /// or holding a control character (an answer is one line: a typed one with a line break is refused, not changed).
        public static func answerForm(digest: String, answers: [String]) -> String? {
            guard digest.utf8.count == 64, digest.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }),
                  (1...maxQuestions).contains(answers.count), answers.allSatisfy(validAnswer) else { return nil }
            return ([answerWord + " " + digest] + answers.map { Data($0.utf8).base64EncodedString() }).joined(separator: "\n") + "\n"
        }

        /// One answer the helper would take: at most `maxAnswerBytes` bytes; not empty, and not only white space and format
        /// characters (zero-width and bidi marks: they show nothing); no control character (the C0 and C1 ones and DEL) and
        /// no U+FEFF (a byte order mark, which a text decoder drops without a word).
        public static func validAnswer(_ a: String) -> Bool {
            let s = a.unicodeScalars
            return a.utf8.count <= maxAnswerBytes
                && !s.contains { $0.properties.generalCategory == .control || $0.value == 0xFEFF }
                && s.contains { !$0.properties.isWhitespace && $0.properties.generalCategory != .format }
        }

        /// Claude Code's `timeout` for an entry with this cap: always set, never the 600 s default.
        /// For `noDeadline` it is `noDeadlineTimeout` (3600), for any other cap the cap, clamped, plus `margin`.
        public static func timeout(cap: Int) -> Int {
            let c = clamp(cap)
            return c == noDeadline ? noDeadlineTimeout : c + margin
        }

        /// `noDeadline` (0) stays 0; any other cap is brought into `capRange` (a negative one included: never into 0).
        public static func clamp(_ cap: Int) -> Int {
            cap == noDeadline ? noDeadline : Swift.min(Swift.max(cap, capRange.lowerBound), capRange.upperBound)
        }

        // MARK: the helper

        /// `helper <ask folder> <claude folder> <cap>`, the hook's JSON on its input. The ask folder is the app's, owner only,
        /// with `req/`, `ans/` and `end/` in it and a `heartbeat` file (its pid, touched every few seconds); the helper
        /// checks each is a real owner-only folder or file of this user (never a link, never another user's) before it
        /// trusts it. The request file `req/<id>` is one header line (`a1`, id, time in ms, the helper's pid, claude's pid,
        /// its tty, the cap, tab-separated; a cap of 0 means no deadline) and then the hook's JSON as it came; claude's pid
        /// is CLAUDE_PID, else the first ancestor that isn't a shell. Asked only for a session of the terminal CLI: its entrypoint (CLAUDE_CODE_ENTRYPOINT,
        /// else `entrypoint` in `<claude folder>/sessions/<pid>.json`) must be `cli` and claude must have a tty; the
        /// desktop app's Code tab, `claude -p` (told by claude's own arguments: `-p` or `--print` as a separate word) and
        /// SDK runs were never tried live and are deliberately out. A tool called ExitPlanMode (a plan: not tried live), a
        /// tool name with a control character or over 200 bytes, and input over 256 KB are never asked. AskUserQuestion is
        /// asked, as a question (see `answerForm`).
        /// The answer is `ans/<id>`, one of three forms, the digest the SHA-256 (hex) of the request file the helper
        /// published; anything else (no digest, another one, any other word) prints nothing:
        ///   - `allow <digest>` or `deny <digest>`, for a permission; for a question both are ignored (`ignored`);
        ///   - `answer <digest>` and then one base64 line (the answer as UTF-8) for each of the question's questions, in the
        ///     order of `tool_input.questions`, for AskUserQuestion only; for any other tool it is ignored. The file may be
        ///     `maxAnswerFile` bytes (the other forms stay as small as ever); each answer at most `maxAnswerBytes`.
        /// For a question the helper prints `allow` with `updatedInput`: the tool's input as it came, plus `answers`
        /// {question text: answer}. The keys come from the request's own questions, never from the app; every question must
        /// have an answer (not empty, no control character), and two questions with one text are refused. Anything
        /// malformed prints nothing and the dialog stays usable in the terminal.
        /// Prints a decision or nothing; exits 0 always; kept nowhere: not logged, the tool's input only in the request
        /// file (and, for a question's answer, a copy of it next to it) until the helper ends.
        public static let helperScript = #"""
            #!/bin/zsh -f
            # Ask: answers one Claude Code permission request from an app's buttons, or leaves it to the normal dialog. It
            # prints a decision only when the person chose one in the app; every other end prints nothing and exits 0.
            # The request (with the tool's input) lives in the app's ask folder until this ends; nothing is logged.
            exec 2>/dev/null
            umask 077
            export LC_ALL=C
            bail() { cat >/dev/null; exit 0 }
            zmodload zsh/datetime zsh/zselect 2>/dev/null
            zmodload -F zsh/stat b:zstat 2>/dev/null
            zmodload -F zsh/files b:zf_rm b:zf_mv 2>/dev/null || { zf_rm() { /bin/rm "$@" }; zf_mv() { /bin/mv "$@" } }
            (( $+builtins[zstat] && $+builtins[zselect] && $+EPOCHREALTIME )) || bail
            # the moment this started: Claude Code's timeout for the entry runs from its spawn, so every "before the timeout"
            # bound counts from here, not from `ms` (taken after the startup's forks, which a loaded machine slows)
            typeset -F t0=$EPOCHREALTIME
            trap '' PIPE
            typeset -i ms published=0
            typeset -A s
            ask=${1-} folder=${2-} cap=${3-}
            [[ $ask == /* ]] || bail
            # 0: no deadline (an explicit 0 only); anything else that isn't 1 to 900 is the default. Written plainly (007: 7).
            [[ $cap == (0|<1-900>) ]] && cap=$(( 10#$cap )) || cap=120
            dir_ok() { local -A d; zstat -L -H d -- $1 && (( (d[mode] & 8#170000) == 8#040000 && d[uid] == EUID && (d[mode] & 8#077) == 0 )) }
            file_ok() { zstat -L -H s -- $1 && (( (s[mode] & 8#170000) == 8#100000 && s[uid] == EUID && s[size] <= $2 )) }
            # somebody listening: a heartbeat of this user's, fresh, naming a live process
            stamp() {
              local pid
              file_ok $1 16 || return 1
              (( EPOCHSECONDS - s[mtime] <= \#(fresh) && s[mtime] - EPOCHSECONDS <= \#(fresh) )) || return 1
              pid=$(<$1); [[ $pid == <1-> ]] && kill -0 $pid
            }
            beating() { stamp $ask/heartbeat }
            # the app takes questions: its `questions` file is a stamp like the heartbeat (fresh, a live pid) and names the
            # heartbeat's own pid. An app that doesn't opt in (or that stopped, or quit, or hung) has none that passes, and a
            # question is then left to Claude Code's dialog, as before this form existed.
            asking() { local q; stamp $ask/questions && q=$(<$ask/questions) && stamp $ask/heartbeat && [[ $q == $(<$ask/heartbeat) ]] }
            dir_ok $ask && dir_ok $ask/req && dir_ok $ask/ans && dir_ok $ask/end && beating || bail
            # the terminal CLI only (the entrypoint Claude Code names; another one named: nothing, at once)
            ep=${CLAUDE_CODE_ENTRYPOINT-}
            [[ -z $ep || $ep == cli ]] || bail
            payload=$(head -c \#(maxInput + 1)); cat >/dev/null
            (( ${#payload} <= \#(maxInput) )) || exit 0
            field() { print -rn -- $payload | /usr/bin/plutil -extract $1 raw -o - - }
            [[ $(field hook_event_name) == PermissionRequest ]] || exit 0
            tool=$(field tool_name)
            [[ -n $tool && ${#tool} -le 200 && $tool != *[[:cntrl:]]* && $tool != ExitPlanMode ]] || exit 0
            # a question only for an app that said it takes them: nothing at once otherwise
            [[ $tool == AskUserQuestion ]] && { asking || exit 0 }
            # the transcript's size now: what is written past it is the session going on
            tp=$(field transcript_path); tsize=0
            if [[ $tp == /* && $tp != *$'\n'* ]] && file_ok $tp 1099511627776; then tsize=$s[size]; else tp=; fi
            tscan=$tsize
            # claude: CLAUDE_PID, else the first ancestor that isn't a shell; its tty is the session's terminal
            claude=${CLAUDE_PID-}; claude=${claude//[^0-9]/}; claude=${claude[1,10]}
            if [[ -z $claude ]] || ! kill -0 $claude; then
              claude=; p=$PPID; n=0
              while (( n++ < 6 && p > 1 )); do
                c=$(/bin/ps -o comm= -p $p); c=${${c:t}#-}
                case $c in sh|bash|zsh|dash|ksh|env|'') ;; *) claude=$p; break ;; esac
                p=$(/bin/ps -o ppid= -p $p); p=${p//[^0-9]/}
              done
            fi
            [[ $claude == <1-> ]] || exit 0
            tty=$(/bin/ps -o tty= -p $claude); tty=${tty//[^A-Za-z0-9\/]/}
            # a session of the terminal CLI, on a terminal: the entrypoint from the environment, else the session's own
            # status file; anything else (the desktop app, -p, the SDK) is out until tried live
            [[ -z $ep && -n $folder ]] && file_ok $folder/sessions/$claude.json 65536 &&
              ep=$(print -rn -- $(<$folder/sessions/$claude.json) | /usr/bin/plutil -extract entrypoint raw -o - -)
            [[ $ep == cli && -n $tty ]] || exit 0
            # not `claude -p` / `--print` (a one-shot run from a terminal: never tried live), by claude's own arguments
            args=" $(/bin/ps -o args= -p $claude) "
            [[ $args == *' -p '* || $args == *' --print '* ]] && exit 0
            (( ms = EPOCHREALTIME * 1000 ))
            self=$$ id=$ms-$self-$RANDOM
            req=$ask/req/$id ans=$ask/ans/$id mark=$ask/end/$id end=gone out=
            # an answer to a question is built from a copy of the request (jsin) and left in jsout, both removed at the end
            jsin=$ask/ans/.p-$id jsout=$ask/ans/.o-$id jp=
            typeset -i cleaned=0 building=0
            # a process that is this shell's own child and the osascript of a build: the only kind that is ever killed
            ours() {
              local l
              l=$(/bin/ps -o ppid=,args= -p $1)
              l=${l#"${l%%[! ]*}"}
              [[ $l == "$$ /usr/bin/osascript "* ]]
            }
            cleanup() {
              (( cleaned++ )) && return
              trap '' TERM HUP INT
              trap - EXIT
              # a build of an answer still running (a signal came in the middle of it, even between its start and `jp`):
              # stopped, by its pid
              if (( building )); then
                p=${jp:-$!}
                [[ $p == <1-> ]] && ours $p && kill -9 $p
              fi
              zf_rm -f -- $ask/req/.t$id
              if (( published )); then
                print -r -- $end >| $ask/end/.t$id && zf_mv -f $ask/end/.t$id $mark
                zf_rm -f -- $req $ans $ask/end/.t$id $jsin $jsout
              fi
            }
            trap cleanup EXIT
            trap 'exit 0' TERM HUP INT
            # the request appears whole or not at all, and the helper keeps the digest of exactly the bytes it wrote: hashed
            # from memory, never from the file read back, so a file rewritten after it was written (before the hash or
            # after the rename) can't be one an answer matches
            hdr=a1$'\t'$id$'\t'$ms$'\t'$self$'\t'$claude$'\t'$tty$'\t'$cap
            body() { print -r -- $hdr; print -rn -- $payload }
            body >| $ask/req/.t$id || exit 0
            digest=$(body | /usr/bin/shasum -a 256); digest=${digest%% *}
            [[ $digest =~ '^[0-9a-f]{64}$' ]] || exit 0
            zf_mv -f $ask/req/.t$id $req || exit 0
            published=1
            # the session went on without this request: 0 when it did. The session's status file is the signal (every
            # pass, no fork unless its text changed to busy or idle). Once `waiting` has been seen, any change from it to
            # busy or idle ends the request, whatever statusUpdatedAt says (a terminal answer within 1.5 s of the dialog
            # included); while it has not been seen, busy or idle counts only when set more than 1.5 s after the request.
            # The transcript is a hint: a tool_result line or a user line, either only once the status isn't waiting (a
            # tool_result with no status file at all counts; parallel tools and subagents write both while the dialog is
            # open). Only new complete lines are read, from where the last read ended (a partly written line is read again,
            # whole; a chunk of 4 MB with no line end is scanned and skipped to the next one); a pass where the size hasn't
            # changed since the last read reads nothing. Claude Code gives the hook no tool_use_id, so nothing here can be
            # matched to this request's own tool.
            jprev= sthint= up=
            typeset -i seen=0 tlast=0 tskip=0
            hinted() {
              if [[ $1 =~ '"type": ?"tool_result"' ]]; then [[ $sthint != waiting ]] && return 0; fi
              [[ $1 =~ '"type": ?"user"' && -n $sthint && $sthint != waiting ]] && return 0
              return 1
            }
            moved() {
              local j st chunk partial complete lead n
              if [[ -n $folder ]] && file_ok $folder/sessions/$claude.json 65536; then
                j=$(<$folder/sessions/$claude.json)
                if [[ $j != $jprev ]]; then
                  jprev=$j sthint=
                  [[ $j =~ '"status": ?"([a-z]+)"' ]] && sthint=$match[1]
                  [[ $sthint == waiting ]] && seen=1
                  if [[ $sthint == (busy|idle) ]]; then
                    (( seen )) && return 0
                    st=$(print -rn -- $j | /usr/bin/plutil -extract status raw -o - -)
                    up=$(print -rn -- $j | /usr/bin/plutil -extract statusUpdatedAt raw -o - -)
                    [[ $st == (busy|idle) && $up == <-> ]] && (( up > ms + 1500 )) && return 0
                  fi
                fi
              fi
              if [[ -n $tp ]] && zstat -L -H s -- $tp && (( s[size] > tscan && s[size] != tlast )); then
                tlast=$s[size]
                chunk=$(/usr/bin/tail -c +$(( tscan + 1 )) -- $tp | head -c 4194304; print -n x); chunk=${chunk%x}
                n=${#chunk}
                if (( tskip )); then
                  # inside a line that was too long to hold: on to the one after its end
                  if [[ $chunk == *$'\n'* ]]; then
                    lead=${chunk%%$'\n'*}; (( tscan += ${#lead} + 1 )); chunk=${chunk[$(( ${#lead} + 2 )),-1]}; n=${#chunk}; tskip=0
                  else
                    (( tscan += n )); return 1
                  fi
                fi
                partial=${chunk##*$'\n'}
                complete=${chunk%"$partial"}
                if [[ $chunk != *$'\n'* && $n -ge 4194304 ]]; then
                  # a full chunk with no line end: scanned as it is, passed over, and the rest of that line skipped
                  hinted $chunk && return 0
                  (( tscan += n )); tskip=1; return 1
                fi
                (( tscan += ${#chunk} - ${#partial} ))
                hinted $complete && return 0
              fi
              return 1
            }
            # the answer to a question (AskUserQuestion): `answer <digest>`, then one base64 line (the answer as UTF-8) for each
            # question, in the order of tool_input.questions. The decision is Claude Code's own form for these tools: allow,
            # with updatedInput = the tool's input as it came plus `answers`, question text -> answer. JSON is built from the
            # request's own questions by JavaScript for Automation (a system tool; a plutil key path breaks on a dot in a
            # key), never from text of the app's, so a key can only be a question the session asked. It prints nothing for
            # anything off: not the digest, a line count that isn't the question count (1 to the limit), a line that isn't
            # plain base64 or isn't UTF-8, an answer that is empty, over the limit or holds a control character, two
            # questions with the same text, a tool input that isn't the shape. Output is plain ASCII (non-ASCII as \u escapes),
            # so the locale can't spoil it. A build that hangs is stopped after the limit.
            js='ObjC.import("Foundation");
            function run(argv) {
              try {
                var data = $.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile;
                var str = ObjC.unwrap($.NSString.alloc.initWithDataEncoding(data, 4));
                if (typeof str !== "string") return "";
                var p = JSON.parse(str);
                if (p.hook_event_name !== "PermissionRequest" || p.tool_name !== "AskUserQuestion") return "";
                var input = p.tool_input;
                if (input === null || typeof input !== "object" || Array.isArray(input)) return "";
                var qs = input.questions;
                if (!Array.isArray(qs) || qs.length < 1 || qs.length > \#(maxQuestions) || qs.length !== argv.length) return "";
                var answers = {}, seen = [];
                for (var i = 0; i < qs.length; i++) {
                  var q = qs[i];
                  if (q === null || typeof q !== "object" || typeof q.question !== "string" || q.question.length === 0 || seen.indexOf(q.question) >= 0) return "";
                  seen.push(q.question);
                  var nd = $.NSData.alloc.initWithBase64EncodedStringOptions(argv[i], 0);
                  if (nd.isNil() || nd.length > \#(maxAnswerBytes)) return "";
                  if (argv[i].indexOf("77u/") === 0) return "";   // a leading BOM, which NSString would drop without a word
                  var a = ObjC.unwrap($.NSString.alloc.initWithDataEncoding(nd, 4));
                  if (typeof a !== "string" || /^[\s\p{Cf}]*$/u.test(a) || a.indexOf(String.fromCharCode(65279)) >= 0 || /[\u0000-\u001f\u007f-\u009f]/.test(a)) return "";
                  Object.defineProperty(answers, q.question, {value: a, enumerable: true, writable: true, configurable: true});
                }
                Object.defineProperty(input, "answers", {value: answers, enumerable: true, writable: true, configurable: true});
                var o = {hookSpecificOutput: {hookEventName: "PermissionRequest", decision: {behavior: "allow", updatedInput: input}}};
                return JSON.stringify(o).replace(new RegExp("[\\x7f-" + String.fromCharCode(65535) + "]", "g"), function (c) { return "\\u" + ("0000" + c.charCodeAt(0).toString(16)).slice(-4); });
              } catch (e) { return ""; }
            }'
            # the answer for a question, in `out` (empty: nothing to print); 0 when there is one
            answer_out() {
              local -a lines
              local l r
              typeset -i rc
              out=
              lines=("${(@f)a}")
              (( ${#lines} >= 2 && ${#lines} <= \#(maxQuestions + 1) )) || return 1
              [[ $lines[1] == "answer $digest" ]] || return 1
              shift lines
              for l in "${lines[@]}"; do [[ $l =~ '^[A-Za-z0-9+/=]+$' ]] || return 1; done
              # the build waits at most `buildLimit` s, and never past Claude Code's own timeout for the entry counted from this
              # helper's start (`t0`: the cap plus the margin, or `noDeadlineTimeout` with no deadline), less `buildSlack` s
              # for the looks after it (`moved()` may fork plutil twice and tail) and the print
              # (times are epoch seconds as floats; no math function is used, none is loaded)
              typeset -F tend=$(( EPOCHREALTIME + \#(buildLimit) )) tlast=$(( t0 + (cap > 0 ? cap + \#(margin) : \#(noDeadlineTimeout)) - \#(buildSlack) ))
              (( tend > tlast )) && tend=$tlast
              (( tend - EPOCHREALTIME >= 1 )) || return 1
              print -rn -- $payload >| $jsin || return 1
              building=1
              /usr/bin/osascript -l JavaScript -e "$js" -- "${lines[@]}" <$jsin >| $jsout 2>/dev/null &
              jp=$!
              # watched here, by the clock: a `wait` can't time out. Every twentieth of a second the loop is back between
              # commands (a SIGTERM ends the request at once, its trap killing the build), and past the limit the build is
              # killed, only while that pid is still our own osascript. A build that can't be killed is never waited for and
              # never used: `jp` stays set and the cleanup tries once more.
              while kill -0 $jp; do
                if (( EPOCHREALTIME >= tend )); then
                  ours $jp && kill -9 $jp && { wait $jp; jp=; building=0 }
                  return 1
                fi
                zselect -t 5
              done
              wait $jp; rc=$?
              jp= building=0
              (( rc == 0 )) && file_ok $jsout 400000 || return 1
              r=$(<$jsout)
              [[ $r == '{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow","updatedInput":{'*'}}}}' ]] || return 1
              out=$r
            }
            # a cap of 0 has no deadline of the app's, only the last-resort limit, which ends it before Claude Code's own timeout
            # (a cap's deadline counts from the request's own time, `ms`, which the app shows; with no deadline the last-resort
            # limit counts from the helper's start, `t0`, so it ends before Claude Code's timeout whatever the startup took)
            deadline=$(( cap > 0 ? ms + cap * 1000 : t0 * 1000 + \#(noDeadlineHelperLimit) * 1000 ))
            while :; do
              # the session is gone, or the app: nothing to answer
              kill -0 $claude || { end=gone; break }
              beating || { end=gone; break }
              # a question the app stopped taking (it stopped opting in, quit or hung) is left to Claude Code's dialog
              [[ $tool == AskUserQuestion ]] && ! asking && { end=gone; break }
              moved && { end=elsewhere; break }
              if [[ -e $ans || -L $ans ]]; then
                a=
                if [[ $tool == AskUserQuestion ]]; then
                  # a question takes the answer form only (allow and deny are ignored). The answer is built first, with the
                  # signals still live (a No or Esc in the terminal in the middle of it ends the request as before)
                  file_ok $ans \#(maxAnswerFile) && a=$(<$ans)
                  answer_out
                  trap '' TERM HUP INT
                  [[ -n $out ]] && end=answered || end=ignored
                else
                  # from here the end and the output agree: no signal changes one without the other
                  trap '' TERM HUP INT
                  file_ok $ans 80 && a=$(<$ans)
                  case $a in
                    "allow $digest") end=answered; out='{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}' ;;
                    "deny $digest") end=answered; out='{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"\#(denyMessage)"}}}' ;;
                    *) end=ignored ;;
                  esac
                fi
                # a decision goes to a session still waiting: once more before it is printed, the session and the app
                if [[ -n $out ]]; then
                  if ! kill -0 $claude; then end=gone out=
                  elif ! beating; then end=gone out=
                  elif [[ $tool == AskUserQuestion ]] && ! asking; then end=gone out=
                  elif moved; then end=elsewhere out=
                  fi
                fi
                break
              fi
              (( EPOCHREALTIME * 1000 >= deadline )) && { end=timeout; break }
              zselect -t 30
            done
            trap '' TERM HUP INT
            cleanup
            [[ -n $out ]] && print -rn -- $out
            exit 0

            """#

        /// Writes the helper: made new, owner only, runnable, never through a link. False when it couldn't be.
        public static func writeHelper(to url: URL) -> Bool {
            SignInScript.write(Data(helperScript.utf8), to: url, mode: 0o700)
        }

        // MARK: the entry

        /// The command of the entry: marked, the helper only while it is there to run, and a success always. The cap is
        /// passed clamped (`clamp`): 0 stays 0, no deadline.
        public static func command(helper: String, ask: String, folder: String, cap: Int = defaultCap) -> String {
            "\(mark) [ -x \(SignInScript.q(helper)) ] && \(SignInScript.q(helper)) \(SignInScript.q(ask)) \(SignInScript.q(folder)) \(clamp(cap)); exit 0"
        }

        /// The matcher group added: one command entry, no matcher (every tool), not async (an answer must be waited for),
        /// `timeout` always given, no `onFailure`.
        static func group(helper: String, ask: String, folder: String, cap: Int) -> ClaudeSettings.Value {
            .object([.init("hooks", .array([.object([
                .init("type", .string("command")),
                .init("command", .string(command(helper: helper, ask: ask, folder: folder, cap: cap))),
                .init("timeout", .int(timeout(cap: cap))),
            ])]))])
        }

        /// Exactly what is added to settings.json, as JSON (for an approval's Details, read only).
        public static func details(helper: String, ask: String, folder: AuthFolder, cap: Int = defaultCap) -> String {
            let v = ClaudeSettings.Value.object([.init("hooks", .object([
                .init(event, .array([group(helper: helper, ask: ask, folder: folder.path, cap: cap)]))]))])
            return String(decoding: JSONText.render(v, indent: [], unit: Array("  ".utf8), nl: [0x0A]), as: UTF8.self)
        }

        /// One entry of this piece, whoever wrote it and wherever its helper is.
        static func isOurs(_ entry: Any) -> Bool {
            ((entry as? [String: Any])?["command"] as? String)?.hasPrefix(mark) ?? false
        }

        /// The marked entries now in the file, in every group of the event.
        static func entries(_ o: [String: Any]?) -> [[String: Any]] {
            let groups = ((o?["hooks"] as? [String: Any])?[event] as? [Any]) ?? []
            return groups.flatMap { (($0 as? [String: Any])?["hooks"] as? [Any]) ?? [] }.filter(isOurs).compactMap { $0 as? [String: Any] }
        }

        /// Exactly one entry is there, and it can answer: a command, not async, with a timeout in whole seconds, as a
        /// copy of it by any app or version. False when there are none or two.
        public static func isInstalled(folder: AuthFolder) -> Bool {
            guard let o = try? ClaudeSettings(folder: folder).value() else { return false }
            let all = entries(o)
            guard all.count == 1, let e = all.first, e["type"] as? String == "command" else { return false }
            if let a = e["async"] as? NSNumber, CFGetTypeID(a) == CFBooleanGetTypeID(), a.boolValue { return false }
            guard let t = e["timeout"] as? NSNumber, CFGetTypeID(t) != CFBooleanGetTypeID(), t.intValue >= 1,
                  t.doubleValue == Double(t.intValue) else { return false }
            return true
        }

        /// Exactly the one entry, as it would be added now (compared strictly: true isn't 1).
        public static func installed(helper: String, ask: String, cap: Int = defaultCap, folder: AuthFolder) -> Bool {
            guard let o = try? ClaudeSettings(folder: folder).value(), entries(o).count == 1 else { return false }
            let want = group(helper: helper, ask: ask, folder: folder.path, cap: cap).foundation
            return (((o["hooks"] as? [String: Any])?[event]) as? [Any])?.contains { ClaudeSettings.same(want, $0) } ?? false
        }

        /// The edits that take out every marked entry, in this event only (in groups with someone else's first, their group
        /// kept; then groups of the entry alone; the list and the hooks object pruned when left empty).
        static func removals(_ o: [String: Any]?) -> [ClaudeSettings.Edit] {
            Waiting.removals(matching: isOurs, events: [event], in: o)
        }

        /// The change that makes the one entry (a copy of it by any app, any older one, taken out first), planned, nothing
        /// written. Empty when it is there as it would be added. Refused (`Waiting.Refusal.claudeTooOld`) below
        /// `Waiting.minimumClaude` or with no version known.
        public static func planInstall(helper: String, ask: String, cap: Int = defaultCap, folder: AuthFolder,
                                       claudeVersion: String?) throws -> ClaudeSettings.Change {
            guard Waiting.versionOK(claudeVersion) else { throw Waiting.Refusal.claudeTooOld(found: claudeVersion, minimum: Waiting.minimumClaude) }
            let s = ClaudeSettings(folder: folder)
            if installed(helper: helper, ask: ask, cap: cap, folder: folder) { return try s.plan([]) }
            let add = ClaudeSettings.Edit.append(["hooks", .key(event)], group(helper: helper, ask: ask, folder: folder.path, cap: cap))
            return try s.plan(removals(try s.value()) + [add])
        }

        /// The change that takes out every marked entry, planned, nothing written.
        public static func planRemove(folder: AuthFolder) throws -> ClaudeSettings.Change {
            let s = ClaudeSettings(folder: folder)
            return try s.plan(removals(try s.value()))
        }

        /// Plans and writes the entry (after a backup of the file as it was, when there was one): the change written. Give
        /// install and remove backups of their own. Only an app that shows the buttons calls this.
        @discardableResult
        public static func install(helper: String, ask: String, cap: Int = defaultCap, folder: AuthFolder, backup: URL?,
                                   claudeVersion: String?) throws -> ClaudeSettings.Change {
            let c = try planInstall(helper: helper, ask: ask, cap: cap, folder: folder, claudeVersion: claudeVersion)
            try ClaudeSettings(folder: folder).apply(c, backup: backup)
            return c
        }

        /// Plans and writes the removal of every marked entry: the change written.
        @discardableResult
        public static func remove(folder: AuthFolder, backup: URL?) throws -> ClaudeSettings.Change {
            let c = try planRemove(folder: folder)
            try ClaudeSettings(folder: folder).apply(c, backup: backup)
            return c
        }
    }
}
