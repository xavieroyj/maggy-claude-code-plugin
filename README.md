# Maggy for Claude Code

Claude Code asks you before it runs a command or edits a file. With this plugin the question also appears on your
[Maggy](https://github.com/xavieroyj/maggy) desk pet, with **Allow** and **Deny** buttons you can tap, and Maggy shows when Claude is done,
stuck or waiting for you.

It is a Claude Code plugin made of hooks and one small shell script. Maggy and your computer talk directly over your home network: no account,
no server in between.

## What shows on Maggy

| Claude Code | Maggy |
| --- | --- |
| A permission request for a command (Bash) | A card **Allow Bash?** with the command (long ones scroll) and **Allow** / **Deny**. Tapping answers Claude Code. |
| A permission request to edit or write a file | A card **Allow Edit?** (or Write, MultiEdit, NotebookEdit) with the file's path |
| A permission request for any other tool (not AskUserQuestion or ExitPlanMode, which Claude Code only lets a hook answer with the tool's input: their terminal prompts stay) | A card **Allow &lt;tool&gt;?** with what it will do (its description, a path, a URL, ...) |
| You answer in the terminal instead, or Claude carries on | The card goes away (the next event of the session takes it down) |
| Claude finishes | Happy eyes, and Maggy's Claude Code page says *Last: Done* |
| Claude stops with an error (rate limit, ...) | Sad eyes, and the page says *Last: Error* and why |
| Claude has waited for you for a minute | A card **Claude is waiting for you** |

Whatever you do on Maggy, **Claude Code's own prompt is always there too** (it shows at once, and you can answer in the terminal). If Maggy is off, away,
on battery, out of Wi-Fi range or you do not answer within 50 seconds, Claude Code simply asks you as it always does. The plugin can only add a
way to answer; it can never stop a session.

If you run Claude Code in auto mode, it only asks about what it cannot decide itself, so cards will be rare; the status events (done, error, waiting)
matter more then.

## Install

You need a Maggy with the Claude Code plugin set up (the Maggy app: *Plugins*, *Claude Code*, *Install*), the Mac or Linux computer that runs Claude Code
on the same Wi-Fi, and `curl` (every Mac and most Linux systems have it). Maggy has to be on its USB charger to be reachable.

1. In Claude Code, add this repository as a marketplace and install the plugin:

   ```
   /plugin marketplace add xavieroyj/maggy-claude-code-plugin
   /plugin install maggy-claude-code-plugin@maggy
   ```

2. Claude Code asks for the **setup code**. In the Maggy app open *Plugins*, *Claude Code*, the **Connect** section, and copy the setup code (it starts with
   `maggy1:`). Paste it. Claude Code keeps it in its credential store (it is a secret: it holds your Maggy's token).

3. Restart the session (or run `/reload-plugins`) so the hooks are loaded.

That is all. To change the code later, open `/plugin`, pick **maggy** and its settings.

### Requirements

Claude Code 2.1.295 or later (the hooks use `onFailure`), Maggy firmware with HTTPS (the 6b step) and card dismissal (6c, `INFO2` bit 2).
A setup code without a key pin (a Maggy that cannot do HTTPS yet) works for everything except the Allow / Deny cards, which need HTTPS.

## How it works

Every hook runs `scripts/maggy-hook.sh` with the event's JSON on its standard input. The script reads the setup code (the host name `maggy-xxxx.local`,
the plugin's token and the pin of Maggy's own HTTPS key), and posts the fields Maggy needs (see Privacy) to `https://maggy-xxxx.local/v1/push/@maggy/claude-code-plugin` with
`curl -4 --pinnedpubkey sha256//<pin>`. Maggy's certificate is made by Maggy itself, so instead of an authority the script checks the key's pin from the code.

- **Permission requests** wait for you: the hook has 60 seconds, the card 50. If you tap **Allow** or **Deny**, Maggy answers the request and the script
  prints that answer for Claude Code. In every other case (timeout, dismissed, refused, Maggy away) it prints nothing and Claude Code carries on with
  its own prompt.
- **Every other event** (a tool ran, you sent a prompt, Claude stopped, Claude is waiting) is posted in the background with a 10 second limit; Claude Code never
  waits for Maggy.
- The script always exits 0.

## Privacy

Only what Maggy's card and page need goes to your Maggy, over your own network, encrypted, to the address in the setup code: the session id, the event
name, the tool's name, and for a permission request the few fields that say what is being asked (the command and its description, a file path, a URL, a
search pattern, each cut to what a card can show). **Your prompts, Claude's replies and the tools' output never leave your computer**; the script drops
them before posting (Maggy takes posts of 8 KB at most anyway, and a tool's output is often more). Maggy keeps nothing but the last status page. The
script writes nothing outside a temporary folder that it deletes when it ends (the token is in a file there that only you can read, never on a command
line), makes no other network request, and sends nothing to anyone else.

## Uninstall

```
/plugin uninstall maggy-claude-code-plugin@maggy
/plugin marketplace remove maggy
```

Removing the plugin also removes its stored setup code. In the Maggy app you can remove the Claude Code plugin (or make a new token by removing and
installing it again, which makes the old code stop working).

## Testing

`sh tests/test.sh` checks the decoding of setup codes, the exact curl arguments (`MAGGY_HOOK_DRYRUN=1` prints them without running curl), that every kind of
failure is silent, and the whole thing against a stand-in for Maggy with its own certificate (needs `python3` and `openssl`; the stand-in is for the
tests only, the plugin itself needs neither). It runs `shellcheck` and `claude plugin validate .` when they are installed.

## Licence

MIT, see [LICENSE](LICENSE).
