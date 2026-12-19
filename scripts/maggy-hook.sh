#!/bin/sh
# Posts a Claude Code hook event to your Maggy desk pet (https://github.com/xavieroyj/maggy-claude-code-plugin).
#
#   stdin    the hook's JSON input, sent to Maggy as it is
#   stdout   only for a PermissionRequest that you answered on Maggy: the Allow / Deny JSON that Claude Code reads
#   exit     always 0, and nothing is printed when anything is wrong (no setup code, a damaged one, Maggy away, a refusal):
#            Claude Code then decides nothing and its normal prompt applies. Maggy can never block or break a session.
#
# The setup code comes from the plugin's option (Claude Code hands it over as $CLAUDE_PLUGIN_OPTION_SETUP_CODE):
#   maggy1:<base64url of the compact JSON {"host","plugin","token","pin"}>
# POSIX sh and tools every Mac and Linux has: sed, tr, base64, curl, mktemp. No jq, python or node.
#
# For tests and for looking: MAGGY_HOOK_DRYRUN=1 prints what would be run (the token hidden) instead of running curl;
# MAGGY_HOOK_DEBUG=1 lets curl's errors through on stderr. MAGGY_HOOK_HTTPS_PORT / MAGGY_HOOK_HTTP_PORT replace 443 / 80 (the tests' stand-in).

umask 077

quiet() { exit 0; }

code=${CLAUDE_PLUGIN_OPTION_SETUP_CODE:-}
# only the first line, no white space
code=$(printf '%s' "$code" | tr -d ' \t\r\n')
case $code in
maggy1:?*) ;;
*) quiet ;; # none, another version (maggy2: ...), or not a code
esac
b64=${code#maggy1:}
case $b64 in
*[!A-Za-z0-9_-]*) quiet ;;
esac
b64=$(printf '%s' "$b64" | tr '_-' '/+')
case $((${#b64} % 4)) in
0) ;;
2) b64="$b64==" ;;
3) b64="$b64=" ;;
*) quiet ;;
esac

# GNU and recent macOS: -d; older macOS: -D
json=$(printf '%s' "$b64" | base64 -d 2>/dev/null) || json=$(printf '%s' "$b64" | base64 -D 2>/dev/null) || quiet
[ -n "$json" ] || quiet

field() { printf '%s' "$json" | sed -n 's/.*"'"$1"'" *: *"\([^"\\]*\)".*/\1/p' | head -n 1; }
host=$(field host)
plugin=$(field plugin)
token=$(field token)
pin=$(field pin)

# What goes into a URL and a curl config must be exactly what Maggy makes: nothing else gets through.
case $host in
'' | *[!A-Za-z0-9.-]* | .* | -*) quiet ;;
esac
case $plugin in
@?*/?* ) ;;
*) quiet ;;
esac
case $plugin in
*[!A-Za-z0-9@/-]* | */*/*) quiet ;;
esac
case $token in
*[!0-9a-f]*) quiet ;;
esac
[ ${#token} -eq 32 ] || quiet
if [ -n "$pin" ]; then
  case $pin in
  *[!A-Za-z0-9+/=]*) quiet ;;
  esac
  [ ${#pin} -eq 44 ] || quiet
fi

tmp=$(mktemp -d "${TMPDIR:-/tmp}/maggy-hook.XXXXXX" 2>/dev/null) || quiet
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
# What is sent is not the hook's whole input: a PostToolUse carries the tool's whole output and a Write the whole file, and Maggy takes posts of
# 8 KB at most (it would answer 413 and the card would never be dismissed). Only what Maggy's routes read goes: the session, the event, the tool, the
# error or notification type, and the few tool_input fields that say what is being asked (cut to what a card shows). Values stay as Claude Code
# wrote them (still JSON-escaped), so the result is valid JSON by construction. Your prompts and the tools' output never leave this computer.
tr '\n\r' '  ' | awk '
function str(s, key, max,    i, n, c, out, k, rest) { # the first "key": "value" in s: the value as written, at most max characters, "" if none
  k = index(s, "\"" key "\"")
  while (k > 0) {
    rest = substr(s, k + length(key) + 2)
    if (match(rest, /^ *: *"/)) break
    s = substr(s, k + 1)
    k = index(s, "\"" key "\"")
    rest = ""
  }
  if (k == 0 || rest == "") return ""
  rest = substr(rest, RLENGTH + 1)
  out = ""; n = 0
  for (i = 1; i <= length(rest) && n < max; i++) {
    c = substr(rest, i, 1)
    if (c == "\"") break
    if (c == "\\") { out = out c substr(rest, i + 1, 1); i++ } else out = out c
    n++
  }
  return out
}
function obj(s,    i, c, d, q, n) { # the {...} that starts after the next "{" in s (strings and their escapes skipped); "" if there is none
  i = index(s, "{")
  if (i == 0 || substr(s, 1, i - 1) !~ /^ *: *$/) return ""
  d = 0; q = 0; n = length(s)
  for (; i <= n; i++) {
    c = substr(s, i, 1)
    if (q) { if (c == "\\") i++; else if (c == "\"") q = 0; continue }
    if (c == "\"") q = 1
    else if (c == "{") d++
    else if (c == "}") { d--; if (d == 0) return substr(s, 1, i) }
  }
  return substr(s, 1, 4000)
}
function put(key, v) { if (v != "") body = body (body == "" ? "" : ",") "\"" key "\":\"" v "\"" }
{ all = all $0 }
END {
  ti = index(all, "\"tool_input\"")
  inp = ti > 0 ? obj(substr(all, ti + 12)) : "" # the tool_input object only: tool_response has fields of the same names
  head = ti > 0 ? substr(all, 1, ti - 1) : all # (before tool_input: the top-level fields come first in Claude Code'"'"'s JSON)
  body = ""
  put("session_id", str(all, "session_id", 200))
  put("hook_event_name", str(all, "hook_event_name", 40))
  put("tool_name", str(head, "tool_name", 100) != "" ? str(head, "tool_name", 100) : str(all, "tool_name", 100))
  put("notification_type", str(all, "notification_type", 40))
  put("error", str(all, "error", 60))
  tin = ""
  v = str(inp, "command", 450);       if (v != "") tin = tin (tin == "" ? "" : ",") "\"command\":\"" v "\""
  v = str(inp, "description", 200);   if (v != "") tin = tin (tin == "" ? "" : ",") "\"description\":\"" v "\""
  v = str(inp, "file_path", 300);     if (v != "") tin = tin (tin == "" ? "" : ",") "\"file_path\":\"" v "\""
  v = str(inp, "notebook_path", 300); if (v != "") tin = tin (tin == "" ? "" : ",") "\"notebook_path\":\"" v "\""
  v = str(inp, "url", 300);           if (v != "") tin = tin (tin == "" ? "" : ",") "\"url\":\"" v "\""
  v = str(inp, "pattern", 200);       if (v != "") tin = tin (tin == "" ? "" : ",") "\"pattern\":\"" v "\""
  if (tin != "") body = body (body == "" ? "" : ",") "\"tool_input\":{" tin "}"
  print "{" body "}"
}' >"$tmp/body" 2>/dev/null

# The event, to decide what to do about a Maggy that cannot take a card with buttons (a code without a pin: no HTTPS)
event=$(sed -n 's/.*"hook_event_name":"\([A-Za-z]*\)".*/\1/p' "$tmp/body" | head -n 1)
# Claude Code ignores an "allow" for these two unless it carries the tool's input back (updatedInput), and a card could not answer AskUserQuestion at all:
# their own prompts in the terminal decide.
if [ "$event" = PermissionRequest ]; then
  case $(sed -n 's/.*"tool_name":"\([^"]*\)".*/\1/p' "$tmp/body" | head -n 1) in
  AskUserQuestion | ExitPlanMode) quiet ;;
  esac
fi
if [ -n "$pin" ]; then
  scheme=https
else
  scheme=http
  [ "$event" = PermissionRequest ] && quiet # a card with buttons needs HTTPS: Claude Code's own prompt decides
fi
if [ "$event" = PermissionRequest ]; then wait_s=55; else wait_s=8; fi

port=
case $scheme in
https) p=${MAGGY_HOOK_HTTPS_PORT:-} ;;
*) p=${MAGGY_HOOK_HTTP_PORT:-} ;;
esac
case $p in
'') ;;
*[!0-9]*) quiet ;;
*) port=":$p" ;;
esac

# The token goes in a file only this user can read, never on a command line (ps shows those)
{
  printf 'url = "%s://%s%s/v1/push/%s"\n' "$scheme" "$host" "$port" "$plugin"
  printf 'header = "Authorization: Bearer %s"\n' "$token"
  printf 'header = "Content-Type: application/json"\n'
} >"$tmp/cfg"

# curl -4: Maggy has no IPv6 address, and a Mac waits 5 s for an answer to that question.
# -k with --pinnedpubkey: Maggy's certificate is its own; the pin is what is checked (a wrong one fails with curl error 90).
set -- -4 -sS --max-time "$wait_s" --config "$tmp/cfg" --data-binary "@$tmp/body" -o "$tmp/resp" -w '%{http_code}'
[ -n "$pin" ] && set -- "$@" -k --pinnedpubkey "sha256//$pin"

if [ -n "${MAGGY_HOOK_DRYRUN:-}" ]; then
  printf 'curl'
  for a in "$@"; do printf ' %s' "$a" | sed "s#$tmp#TMP#g"; done
  printf '\n'
  sed 's/Bearer .*/Bearer <token>"/' "$tmp/cfg" | sed 's/^/  /'
  exit 0
fi

if [ -n "${MAGGY_HOOK_DEBUG:-}" ]; then
  status=$(curl "$@")
else
  status=$(curl "$@" 2>/dev/null)
fi
# the answer to a question you tapped: 200 with a JSON body. Everything else (timeout, dismissed, refused, away) says nothing.
if [ "$status" = 200 ] && [ -s "$tmp/resp" ]; then
  cat "$tmp/resp"
fi
exit 0
