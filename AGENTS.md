# Instructions for AI coding agents

This repo is a small macOS menu-bar app (Swift, single file `main.swift`) that shows Claude Code,
Codex and Antigravity usage limits. Use these steps when a user asks you to install, check or
remove it. All commands are non-interactive and safe to re-run.

## Prerequisites

- macOS 13 or later (Apple Silicon or Intel). No Xcode needed for the release install.
- The tools the user wants to track, installed and signed in. Check with:
  ```bash
  command -v claude codex agy; ls ~/.codex/auth.json
  ```
  - Claude Code: `curl -fsSL https://claude.ai/install.sh | bash`, then the user runs `claude auth login` (browser sign-in; leave it to the user).
  - Codex: `npm install -g @openai/codex`, then the user runs `codex login`.
  - Antigravity: the Antigravity app with its `agy` CLI, signed in.
  Missing tools are fine: they show a dash in the menu bar.

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/vvv214/ai-usage-menubar/main/install.sh | zsh
```

This downloads the latest release, installs `~/Applications/AIUsage.app`, starts it at login via
`~/Library/LaunchAgents/local.ai-usage-menubar.plist`, and links the VS Code status-bar extension
if `~/.vscode/extensions` exists. From a clone, `zsh install.sh` (after `./build.sh`) or
`./build.sh --install` does the same with a local build (needs `xcode-select --install`).

## Verify

```bash
launchctl print gui/$(id -u)/local.ai-usage-menubar | grep "state ="   # expect: state = running
~/Applications/AIUsage.app/Contents/MacOS/AIUsage --dump               # 5h / weekly % per tool
```

`--dump` prints one block per tool. A line starting with `⚠︎` names the problem, for example a
tool that is not installed or not signed in. Tell the user to look for `C X A` in the menu bar,
and to run "Developer: Reload Window" in VS Code to see the status-bar item.

## Uninstall

```bash
curl -fsSL https://raw.githubusercontent.com/vvv214/ai-usage-menubar/main/install.sh | zsh -s -- --uninstall
```

## Notes

- It reads only the logins already on the Mac (Claude Code's Keychain item, `~/.codex/auth.json`,
  and `agy -p /usage`) and sends them only to the servers those tools use. See README.md.
- If Claude shows grey numbers for a long time, run `claude auth login`.
- Do not commit `AIUsage.app/` or `dist/` (build outputs).
