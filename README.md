# AI Usage menu bar

A tiny macOS menu-bar item that shows how much of your Claude Code, Codex and Antigravity limits you have used, so you see it without opening each tool.

```
C  60   X   0   A   4     ← 5-hour window, % used
  100      89      82     ← weekly window, % used
```

- **C** = Claude Code, **X** = Codex (CLI or VS Code extension), **A** = Antigravity.
- Numbers turn orange at 70% and red at 90%. Grey numbers are the last known values (the latest fetch failed); a dash means no data yet.
- Click the item for details: every 5-hour and weekly limit with its reset time, plus plan, credits and extra-usage spend where the tool reports them.
- It refreshes every 2 minutes and when the Mac wakes.

An optional VS Code extension shows the same numbers in the status bar (`C 60/100 · X 0/89 · A 4/82`). Clicking it pops up the same details right there.

## Requirements

- macOS 13 or later, Apple Silicon or Intel.
- Each tool you want to track, installed and signed in (a tool you skip just shows a dash; the dropdown says why):
  - Claude Code CLI: `curl -fsSL https://claude.ai/install.sh | bash`, then `claude auth login` with a Claude subscription.
  - Codex CLI: `npm install -g @openai/codex`, then `codex login` with ChatGPT. The login is kept in `~/.codex/auth.json`.
  - Antigravity: the Antigravity app and its `agy` command-line tool, signed in.

## Install

One command (downloads the latest release; no build tools needed):

```bash
curl -fsSL https://raw.githubusercontent.com/vvv214/ai-usage-menubar/main/install.sh | zsh
```

Or download `AIUsage.zip` from the [Releases](https://github.com/vvv214/ai-usage-menubar/releases) page, unzip it, and run `zsh ~/Downloads/AIUsage/Install.command`. (Double-clicking `Install.command` also works, but macOS may block it because it is not from the App Store; running it with `zsh` avoids that.)

Or build from source (needs the Xcode command-line tools, `xcode-select --install`):

```bash
git clone https://github.com/vvv214/ai-usage-menubar && cd ai-usage-menubar
./build.sh --install
```

The installer copies the app to `~/Applications/AIUsage.app`, starts it now and at every login (a LaunchAgent named `local.ai-usage-menubar`), and, if VS Code is installed, adds the status-bar item. Run **Developer: Reload Window** in VS Code once afterwards. Running it again updates the install.

`./build.sh` alone only builds the app; `./build.sh --package` makes `dist/AIUsage.zip`.

Using an AI coding agent? Point it at [AGENTS.md](AGENTS.md): it has copy-paste steps to install, verify and uninstall.

## How it reads usage

It uses the logins the tools already keep on your Mac and asks the same servers the tools themselves ask. Nothing is stored or sent anywhere else.

| Tool | Where the numbers come from |
|------|-----------------------------|
| Claude Code | `api.anthropic.com/api/oauth/usage`, the request behind Claude Code's `/usage`, using the login Claude Code keeps in the macOS Keychain (`Claude Code-credentials`). |
| Codex | `chatgpt.com/backend-api/wham/usage`, the request behind Codex's `/status`, using the login in `~/.codex/auth.json`. |
| Antigravity | `agy -p "/usage" --output-format json`, Antigravity's own command. It has two limit groups: the menu bar shows the Gemini group, and the dropdown also lists the Claude/GPT group. |

The Claude and Codex requests are not public APIs, so a tool update can change them.

Claude Code's command-line login lasts about 8 hours and is renewed only when Claude Code makes a request. If you mostly use the Claude desktop app, which keeps its own login, the command-line login goes stale. When that happens the app sends Claude Code one tiny Haiku prompt ("Reply with OK") so it renews its own login. That uses a few tokens about every 8 hours. If renewal keeps failing, run `claude auth login`.

Claude is checked at most every 5 minutes, because the usage endpoint's rate limit is shared with Claude Code itself. After a rate-limit error, the app waits as long as Anthropic asks (usually 15 to 20 minutes) and shows the last numbers in grey meanwhile, also across restarts.

Antigravity is checked at most every 10 minutes, and only when Google's sign-in server is reachable: offline, `agy` cannot renew its login and would open a Google sign-in page in the browser instead.

The app also writes the numbers to `~/Library/Caches/ai-usage-menubar/usage.json`, which the VS Code extension reads.

## Troubleshooting

```bash
~/Applications/AIUsage.app/Contents/MacOS/AIUsage --dump           # print the dropdown text
~/Applications/AIUsage.app/Contents/MacOS/AIUsage --renew-claude   # renew Claude Code's login if it has expired
~/Applications/AIUsage.app/Contents/MacOS/AIUsage --preview out.png  # render the item on light and dark backgrounds
launchctl kickstart -k gui/$(id -u)/local.ai-usage-menubar   # restart the app
```

## Uninstall

```bash
curl -fsSL https://raw.githubusercontent.com/vvv214/ai-usage-menubar/main/install.sh | zsh -s -- --uninstall
```

## License

MIT
