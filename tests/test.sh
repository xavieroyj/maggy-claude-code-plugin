#!/bin/sh
# Tests of scripts/maggy-hook.sh. One line per check (ok / FAIL), exit 1 if any failed. Needs only sh and the tools the hook itself uses;
# the part that talks to a stand-in for Maggy also needs python3 and openssl (and is skipped without them).
#   sh tests/test.sh
cd "$(dirname "$0")/.." || exit 2
HOOK=$PWD/scripts/maggy-hook.sh
TMP=$(mktemp -d "${TMPDIR:-/tmp}/maggy-hook-test.XXXXXX")
trap '{ [ -n "$SRV" ] && kill "$SRV" && wait "$SRV"; } 2>/dev/null; rm -rf "$TMP"' EXIT
SRV=
fail=0
ok() { echo "ok    $1"; }
bad() { echo "FAIL  $1"; fail=1; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (wanted '$2', got '$3')"; fi; }

PIN=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA= # 43 letters and an =: the form of a pin
TOKEN=0123456789abcdef0123456789abcdef
# code HOST PLUGIN TOKEN [PIN]: a setup code, made the way the app makes it (compact JSON, base64url without padding)
code() {
  python3 - "$@" <<'EOF'
import base64, json, sys
a = sys.argv[1:]
d = {"host": a[0], "plugin": a[1], "token": a[2]}
if len(a) > 3 and a[3]:
    d["pin"] = a[3]
print("maggy1:" + base64.urlsafe_b64encode(json.dumps(d, separators=(",", ":")).encode()).rstrip(b"=").decode())
EOF
}
# run CODE EVENT [SESSION]: the hook with that setup code and a post of that event, dry run; its output
post_for() { printf '{"session_id":"%s","hook_event_name":"%s","tool_name":"Bash","tool_input":{"command":"ls"}}' "${3:-s1}" "$2"; }
dry() { post_for "$1" "$2" "$3" | CLAUDE_PLUGIN_OPTION_SETUP_CODE="$1" MAGGY_HOOK_DRYRUN=1 sh "$HOOK"; }
HAVE_PY=1
command -v python3 >/dev/null || HAVE_PY=0

echo "== the setup code"
if [ $HAVE_PY = 1 ]; then
  C=$(code maggy-8695.local @maggy/claude-code-plugin "$TOKEN" "$PIN")
  OUT=$(dry "$C" PermissionRequest)
  case $OUT in *'"https://maggy-8695.local/v1/push/@maggy/claude-code-plugin"'*) ok "a code with a pin: HTTPS to host and plugin" ;; *) bad "url: $OUT" ;; esac
  case $OUT in *"-k --pinnedpubkey sha256//$PIN"*) ok "-k with --pinnedpubkey sha256//<pin>" ;; *) bad "pin args: $OUT" ;; esac
  case $OUT in curl\ -4\ -sS\ --max-time\ 55\ --config\ TMP/cfg\ --data-binary\ @TMP/body\ -o\ TMP/resp\ -w\ %\{http_code\}\ -k*) ok "the curl arguments: -4 -sS, --max-time 55 for a question, the body and the config from files" ;; *) bad "args: $OUT" ;; esac
  case $OUT in *"$TOKEN"*) bad "the token is on the command line or in the dry run" ;; *) ok "the token is not in the arguments (it is in a config file, shown as <token>)" ;; esac
  case $OUT in *'Authorization: Bearer <token>'*) ok "the Authorization header is in the config file" ;; *) bad "no Authorization header: $OUT" ;; esac
  for t in AskUserQuestion ExitPlanMode; do
    check "a PermissionRequest for $t is skipped (an allow would need updatedInput)" "" "$(printf '{"session_id":"s","hook_event_name":"PermissionRequest","tool_name":"%s","tool_input":{}}' "$t" | CLAUDE_PLUGIN_OPTION_SETUP_CODE="$C" MAGGY_HOOK_DRYRUN=1 sh "$HOOK")"
  done
  OUT=$(dry "$C" Stop)
  case $OUT in curl\ -4\ -sS\ --max-time\ 8\ *) ok "another event waits 8 s at most" ;; *) bad "stop: $OUT" ;; esac
  # a base64url body whose length needs padding of 1, 2 and 0 characters all read
  for h in a.b a.bc abc.def abc.defg; do
    C=$(code "$h" @maggy/claude-code-plugin "$TOKEN" "$PIN")
    case $(dry "$C" Stop) in *"https://$h/v1/push/"*) ok "padding: host $h reads" ;; *) bad "padding: host $h" ;; esac
  done
  # no pin: PermissionRequest is skipped (a card with buttons needs HTTPS), the rest goes over plain HTTP
  C=$(code maggy-8695.local @maggy/claude-code-plugin "$TOKEN")
  check "no pin: a PermissionRequest is skipped, silently" "" "$(dry "$C" PermissionRequest)"
  OUT=$(dry "$C" Stop)
  case $OUT in *'"http://maggy-8695.local/v1/push/@maggy/claude-code-plugin"'*) ok "no pin: the other events go over plain HTTP" ;; *) bad "http: $OUT" ;; esac
  case $OUT in *pinnedpubkey* | *' -k'*) bad "no pin: -k/--pinnedpubkey given to a plain HTTP post" ;; *) ok "no pin: no -k and no --pinnedpubkey" ;; esac
  # a newer code with more fields still reads (the writer may add fields)
  NEWER=maggy1:$(printf '%s' '{"host":"a.local","plugin":"@maggy/claude-code-plugin","token":"'$TOKEN'","pin":"'$PIN'","extra":{"x":1},"v":2}' | base64 | tr '+/' '-_' | tr -d '=\n')
  case $(dry "$NEWER" Stop) in *'https://a.local/'*) ok "a code with fields it does not know still reads" ;; *) bad "newer code" ;; esac
  # a code with white space or a line break around it (pasted)
  case $(dry " $C
" Stop) in *'http://maggy-8695.local/'*) ok "white space around the code is ignored" ;; *) bad "whitespace" ;; esac
else
  echo "skip  the setup code checks (no python3 to make codes)"
fi

echo "== silence: anything wrong prints nothing and exits 0"
silent() { # silent NAME CODE EVENT
  OUT=$(post_for "$2" "$3" | CLAUDE_PLUGIN_OPTION_SETUP_CODE="$2" sh "$HOOK" 2>&1)
  RC=$?
  if [ "$RC" = 0 ] && [ -z "$OUT" ]; then ok "$1"; else bad "$1 (exit $RC, output '$OUT')"; fi
}
silent "no setup code at all" "" PermissionRequest
silent "garbage" "hello world" PermissionRequest
silent "maggy2: (a newer format)" "maggy2:eyJob3N0IjoiYSJ9" PermissionRequest
silent "maggy1: with nothing after it" "maggy1:" Stop
silent "characters that are not base64url" "maggy1:%%%%" Stop
silent "base64url of something that is not JSON" "maggy1:aGVsbG8gd29ybGQ" Stop
silent "a length that is no base64 length" "maggy1:abcde" Stop
if [ $HAVE_PY = 1 ]; then
  for bad_host in 'a b' 'a;b' '-x' '.x' 'a"b' 'a$(id)'; do
    BC=$(python3 -c 'import base64,json,sys;print("maggy1:"+base64.urlsafe_b64encode(json.dumps({"host":sys.argv[1],"plugin":"@maggy/claude-code-plugin","token":"0123456789abcdef0123456789abcdef"},separators=(",",":")).encode()).rstrip(b"=").decode())' "$bad_host")
    silent "a host that is not a name ($bad_host)" "$BC" Stop
  done
  silent "a token that is not 32 hex digits" "$(code a.local @maggy/claude-code-plugin 0123)" Stop
  silent "a plugin that is not an id" "$(code a.local 'claude-code' "$TOKEN")" Stop
  silent "a plugin id with a path in it" "$(code a.local '@maggy/../x' "$TOKEN")" Stop
  silent "a pin of the wrong length" "$(code a.local @maggy/claude-code-plugin "$TOKEN" abc=)" Stop
  # an unreachable Maggy: nothing listens on this port
  C=$(code 127.0.0.1 @maggy/claude-code-plugin "$TOKEN" "$PIN")
  OUT=$(post_for x PermissionRequest | CLAUDE_PLUGIN_OPTION_SETUP_CODE="$C" MAGGY_HOOK_HTTPS_PORT=9 sh "$HOOK" 2>&1)
  RC=$?
  if [ "$RC" = 0 ] && [ -z "$OUT" ]; then ok "Maggy away (connection refused): silent, exit 0"; else bad "away: exit $RC, '$OUT'"; fi
fi

echo "== against a stand-in for Maggy (HTTPS with a certificate of its own, the pin checked)"
if [ $HAVE_PY = 1 ] && command -v openssl >/dev/null; then
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -days 2 -subj /CN=maggy-test >/dev/null 2>&1
  REAL_PIN=$(openssl x509 -in "$TMP/cert.pem" -pubkey -noout | openssl pkey -pubin -outform der | openssl dgst -sha256 -binary | openssl base64)
  python3 tests/standin.py "$TMP/cert.pem" "$TMP/key.pem" "$TMP/port" &
  SRV=$!
  i=0
  while [ ! -f "$TMP/port.http" ] && [ $i -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
  if [ ! -f "$TMP/port.http" ]; then
    bad "the stand-in did not start"
  else
    HPORT=$(cat "$TMP/port")
    PPORT=$(cat "$TMP/port.http")
    run() { # run CODE SESSION EVENT: the hook for real against the stand-in; its stdout
      post_for "$1" "$3" "$2" | CLAUDE_PLUGIN_OPTION_SETUP_CODE="$1" MAGGY_HOOK_HTTPS_PORT=$HPORT MAGGY_HOOK_HTTP_PORT=$PPORT sh "$HOOK" 2>"$TMP/err"
    }
    GOOD=$(code 127.0.0.1 @maggy/claude-code-plugin "$TOKEN" "$REAL_PIN")
    ALLOW='{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}'
    check "Allow: the answer is printed exactly" "$ALLOW" "$(run "$GOOD" allow PermissionRequest)"
    case $(run "$GOOD" deny PermissionRequest) in *'"behavior":"deny","message":"Denied on Maggy"'*) ok "Deny: the answer is printed" ;; *) bad "deny" ;; esac
    check "timeout (200, empty): nothing is printed" "" "$(run "$GOOD" timeout PermissionRequest)"
    check "dismissed (200, empty): nothing is printed" "" "$(run "$GOOD" dismissed PermissionRequest)"
    check "403: nothing is printed" "" "$(run "$GOOD" refuse PermissionRequest)"
    check "a post that is not a question: nothing is printed" "" "$(run "$GOOD" x Stop)"
    # what was sent
    LAST=$(tail -n 1 "$TMP/port.log")
    case $LAST in *'"auth": "Bearer '$TOKEN'"'*) ok "the Authorization header carried the token" ;; *) bad "auth: $LAST" ;; esac
    case $LAST in *'"path": "/v1/push/@maggy/claude-code-plugin"'*) ok "the path is /v1/push/@maggy/claude-code-plugin" ;; *) bad "path: $LAST" ;; esac
    case $LAST in *'"type": "application/json"'*) ok "Content-Type: application/json" ;; *) bad "type: $LAST" ;; esac
    case $LAST in *'\"hook_event_name\":\"Stop\"'*'"tls": true'*) ok "the hook's input was the body, over TLS" ;; *) bad "body: $LAST" ;; esac
    WRONG=$(code 127.0.0.1 @maggy/claude-code-plugin "$TOKEN" "$PIN")
    N=$(wc -l <"$TMP/port.log" | tr -d ' ')
    check "a wrong pin: nothing is printed" "" "$(run "$WRONG" allow PermissionRequest)"
    check "a wrong pin: nothing reached the server's handler" "$N" "$(wc -l <"$TMP/port.log" | tr -d ' ')"
    # no pin: plain HTTP for the events without a question
    NOPIN=$(code 127.0.0.1 @maggy/claude-code-plugin "$TOKEN")
    run "$NOPIN" x PostToolUse >/dev/null
    case $(tail -n 1 "$TMP/port.log") in *'"tls": false'*) ok "no pin: a PostToolUse went over plain HTTP" ;; *) bad "plain http" ;; esac
    N=$(wc -l <"$TMP/port.log" | tr -d ' ')
    check "no pin: a PermissionRequest is not sent at all" "" "$(run "$NOPIN" allow PermissionRequest)"
    check "no pin: ... nothing reached the server" "$N" "$(wc -l <"$TMP/port.log" | tr -d ' ')"
    # what is sent is what Maggy's routes read, not the whole input: a 300 KB tool_response and a long prompt stay on this computer
    BIG=$(python3 -c 'import json;print(json.dumps({"session_id":"s-big","transcript_path":"/x/y.jsonl","cwd":"/work","permission_mode":"default","hook_event_name":"PostToolUse","tool_name":"Read","tool_input":{"file_path":"/work/a.txt","limit":2000},"tool_response":{"file":{"content":"x"*300000,"url":"https://wrong.example","command":"nope"}},"tool_use_id":"t1","prompt":"my secret prompt"}))')
    printf '%s' "$BIG" | CLAUDE_PLUGIN_OPTION_SETUP_CODE="$GOOD" MAGGY_HOOK_HTTPS_PORT=$HPORT sh "$HOOK" >/dev/null 2>&1
    LAST=$(tail -n 1 "$TMP/port.log")
    LEN=$(printf '%s' "$LAST" | wc -c | tr -d ' ')
    [ "$LEN" -lt 1000 ] && ok "a PostToolUse with a 300 KB tool_response is sent as a small post (${LEN} bytes in the log line)" || bad "the post is ${LEN} bytes"
    case $LAST in *'s-big'*'PostToolUse'*'Read'*'/work/a.txt'*) ok "... with the session, event, tool and file path" ;; *) bad "fields: $LAST" ;; esac
    case $LAST in *'secret prompt'* | *'wrong.example'* | *'nope'* | *'transcript'*) bad "something that Maggy does not need was sent: $LAST" ;; *) ok "... and not the prompt, the output, nor nested fields of other names" ;; esac
    # a long Bash command (with quotes, backslashes, a newline and non-ASCII characters) arrives as valid JSON, cut at 450 characters
    python3 - >"$TMP/perm.json" <<'EOF2'
import json
cmd = 'echo "héllo" \\ && printf \'%s\\n\' ' + 'x' * 700
print(json.dumps({"session_id": "s-cmd", "hook_event_name": "PermissionRequest", "tool_name": "Bash", "tool_input": {"command": cmd, "description": "Say \"hi\"", "timeout": 5}}))
EOF2
    CLAUDE_PLUGIN_OPTION_SETUP_CODE="$GOOD" MAGGY_HOOK_HTTPS_PORT=$HPORT sh "$HOOK" <"$TMP/perm.json" >/dev/null 2>&1
    python3 - "$TMP/port.log" <<'EOF2' && ok "a Bash command with quotes, a backslash and é arrives as valid JSON, cut at about 450 characters, with its description" || bad "the command post"
import json, sys
e = json.loads(open(sys.argv[1]).read().strip().splitlines()[-1])
b = json.loads(e["body"])
assert b["session_id"] == "s-cmd" and b["hook_event_name"] == "PermissionRequest" and b["tool_name"] == "Bash", b
assert b["tool_input"]["command"].startswith('echo "héllo" \\ && printf'), b
assert 440 <= len(b["tool_input"]["command"]) <= 450, len(b["tool_input"]["command"])
assert b["tool_input"]["description"] == 'Say "hi"', b
assert "timeout" not in b["tool_input"]
EOF2
    printf '{"hook_event_name":"Notification","notification_type":"idle_prompt","session_id":"n1","message":"waiting"}' | CLAUDE_PLUGIN_OPTION_SETUP_CODE="$GOOD" MAGGY_HOOK_HTTPS_PORT=$HPORT sh "$HOOK" >/dev/null 2>&1
    case $(tail -n 1 "$TMP/port.log") in *'notification_type\":\"idle_prompt\"'*'n1'* | *'n1'*'notification_type\":\"idle_prompt\"'*) ok "a Notification carries its type" ;; *) bad "notification: $(tail -n 1 "$TMP/port.log")" ;; esac
    printf '{"session_id":"e1","hook_event_name":"StopFailure","error":"rate_limit","error_details":"429","last_assistant_message":"API Error"}' | CLAUDE_PLUGIN_OPTION_SETUP_CODE="$GOOD" MAGGY_HOOK_HTTPS_PORT=$HPORT sh "$HOOK" >/dev/null 2>&1
    case $(tail -n 1 "$TMP/port.log") in *'error\":\"rate_limit\"'*) ok "a StopFailure carries its error type" ;; *) bad "stopfailure" ;; esac
    printf 'not json at all' | CLAUDE_PLUGIN_OPTION_SETUP_CODE="$GOOD" MAGGY_HOOK_HTTPS_PORT=$HPORT sh "$HOOK" >/dev/null 2>&1
    check "an input that is not JSON posts an empty object, harmlessly" '{}' "$(tail -n 1 "$TMP/port.log" | python3 -c 'import json,sys;print(json.loads(json.loads(sys.stdin.read())["body"]) and "x" or "{}")')"
    # a slow Maggy does not hold an ordinary event past its limit (8 s) ... the stand-in waits 5 s, so this one still answers: time it
    START=$(date +%s)
    run "$GOOD" slow Stop >/dev/null
    EL=$(($(date +%s) - START))
    if [ "$EL" -ge 4 ] && [ "$EL" -le 8 ]; then ok "a slow answer is waited for (${EL} s, the limit is 8 s)"; else bad "the slow post took ${EL} s"; fi
    # the temporary files are gone
    LEFT=$(ls -d "${TMPDIR:-/tmp}"/maggy-hook.* 2>/dev/null | wc -l | tr -d ' ')
    check "no temporary files are left behind (the token was in one)" 0 "$LEFT"
  fi
else
  echo "skip  the stand-in checks (needs python3 and openssl)"
fi

echo "== the plugin files"
if command -v python3 >/dev/null; then
  python3 - <<'EOF' && ok "plugin.json, marketplace.json and hooks.json are JSON; the hooks name the script and every event once" || bad "plugin files"
import json
for f in (".claude-plugin/plugin.json", ".claude-plugin/marketplace.json", "hooks/hooks.json"):
    json.load(open(f))
h = json.load(open("hooks/hooks.json"))["hooks"]
want = {"PermissionRequest", "PostToolUse", "PostToolUseFailure", "UserPromptSubmit", "Stop", "StopFailure", "Notification"}
assert set(h) == want, set(h) ^ want
for ev, groups in h.items():
    (g,) = groups
    (c,) = g["hooks"]
    assert c["command"].endswith("scripts/maggy-hook.sh"), c
    assert c["onFailure"] == "continue", ev
    if ev == "PermissionRequest":
        assert c["timeout"] == 60 and not c.get("async"), c
    else:
        assert c["async"] is True and c["timeout"] == 10, (ev, c)
assert h["Notification"][0]["matcher"] == "idle_prompt"
p = json.load(open(".claude-plugin/plugin.json"))
assert p["userConfig"]["setup_code"]["sensitive"] is True and p["name"] == "maggy-claude-code-plugin"
EOF
fi
[ -x scripts/maggy-hook.sh ] && ok "the script is executable" || bad "the script is not executable"
if command -v shellcheck >/dev/null; then
  shellcheck -s sh scripts/maggy-hook.sh tests/test.sh && ok "shellcheck is clean" || bad "shellcheck"
else
  echo "skip  shellcheck (not installed)"
fi
if command -v claude >/dev/null && claude plugin validate --help >/dev/null 2>&1; then
  claude plugin validate . >"$TMP/validate" 2>&1 && ok "claude plugin validate passes" || { bad "claude plugin validate"; cat "$TMP/validate"; }
else
  echo "skip  claude plugin validate (the claude command is not here)"
fi
exit $fail
