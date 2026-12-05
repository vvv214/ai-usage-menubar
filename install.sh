#!/bin/zsh
# Install (or reinstall) AIUsage for the current user. Non-interactive and safe to run again.
#   - copies AIUsage.app to ~/Applications
#   - starts it now and at every login (LaunchAgent local.ai-usage-menubar)
#   - adds the VS Code status-bar item if VS Code is installed
# Uses AIUsage.app next to this script if present (zip or source build); otherwise downloads the
# latest release from GitHub, so this works:
#   curl -fsSL https://raw.githubusercontent.com/vvv214/ai-usage-menubar/main/install.sh | zsh
# Uninstall:  zsh install.sh --uninstall   (or the same curl line with "| zsh -s -- --uninstall")
set -euo pipefail

REPO=vvv214/ai-usage-menubar
DEST=$HOME/Applications/AIUsage.app
PLIST=$HOME/Library/LaunchAgents/local.ai-usage-menubar.plist
DOMAIN=gui/$(id -u)

stop_agent() { launchctl bootout $DOMAIN $PLIST 2>/dev/null || true; pkill -f "$DEST/Contents/MacOS/AIUsage" 2>/dev/null || true; }

if [[ "${1:-}" == "--uninstall" ]]; then
  stop_agent
  rm -rf $DEST $PLIST $HOME/.vscode/extensions/local.ai-usage-status-*(N) $HOME/Library/Caches/ai-usage-menubar
  echo "AIUsage uninstalled."
  exit 0
fi

# Find the app: next to this script, or download the latest release.
SRC=""
if [[ -f "$0" && -d "${0:A:h}/AIUsage.app" ]]; then
  SRC="${0:A:h}/AIUsage.app"
else
  TMP=$(mktemp -d)
  trap 'rm -rf "$TMP"' EXIT
  echo "Downloading the latest AIUsage release..."
  curl -fsSL "https://github.com/$REPO/releases/latest/download/AIUsage.zip" -o "$TMP/AIUsage.zip"
  ditto -x -k "$TMP/AIUsage.zip" "$TMP"
  SRC="$TMP/AIUsage/AIUsage.app"
fi
[[ -d "$SRC" ]] || { echo "error: AIUsage.app not found" >&2; exit 1; }

stop_agent
mkdir -p $HOME/Applications $HOME/Library/LaunchAgents
rm -rf $DEST
cp -R "$SRC" $DEST
xattr -dr com.apple.quarantine $DEST 2>/dev/null || true   # not from the App Store

cat > $PLIST <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>local.ai-usage-menubar</string>
  <key>ProgramArguments</key><array><string>$DEST/Contents/MacOS/AIUsage</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>ProcessType</key><string>Interactive</string>
</dict></plist>
PLIST
launchctl bootstrap $DOMAIN $PLIST
echo "OK: AIUsage installed at $DEST and running (menu bar shows C X A with two rows of numbers)."

if [[ -d $HOME/.vscode/extensions ]]; then
  VER=$(sed -nE 's/.*"version": *"([^"]+)".*/\1/p' $DEST/Contents/Resources/vscode/package.json)
  rm -rf $HOME/.vscode/extensions/local.ai-usage-status-*(N)
  ln -sfn $DEST/Contents/Resources/vscode $HOME/.vscode/extensions/local.ai-usage-status-$VER
  echo "OK: VS Code status-bar item added (run \"Developer: Reload Window\" in VS Code)."
fi

echo "Tools found (a missing tool just shows a dash):"
for t in claude codex agy; do
  p=""
  for d in $HOME/.local/bin /opt/homebrew/bin /usr/local/bin $HOME/.gemini/bin $HOME/.npm-global/bin ${(s/:/)PATH} $HOME/.nvm/versions/node/*/bin(N); do
    [[ -x $d/$t ]] && { p=$d/$t; break; }
  done
  echo "  $t: ${p:-not found}"
done
echo "Verify: $DEST/Contents/MacOS/AIUsage --dump"
