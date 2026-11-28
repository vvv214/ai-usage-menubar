// Status bar: "C 4/100 · X 0/68 · A 0/2" (5h%/weekly%) from the menu-bar app's cache.
// Click: the menu-bar app pops up its own dropdown at the mouse; it closes on click elsewhere.
const vscode = require('vscode');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { execFile } = require('child_process');
const CACHE = `${os.homedir()}/Library/Caches/ai-usage-menubar/usage.json`;
// The extension ships inside AIUsage.app/Contents/Resources/vscode.
const APP = path.join(__dirname, '..', '..', 'MacOS', 'AIUsage');
const fmt = v => (v === undefined ? '–' : Math.round(v));

function activate(ctx) {
  const item = vscode.window.createStatusBarItem(vscode.StatusBarAlignment.Right, 100);
  item.command = 'aiUsage.show';
  item.tooltip = 'AI usage: 5h% / weekly% (click for details)';
  const update = () => {
    try {
      const d = JSON.parse(fs.readFileSync(CACHE, 'utf8'));
      item.text = d.tools.map(t => `${t.letter} ${fmt(t.session)}/${fmt(t.weekly)}`).join(' · ');
    } catch { item.text = 'AI usage –'; }
    item.show();
  };
  update();
  const timer = setInterval(update, 30000);
  ctx.subscriptions.push(item, { dispose: () => clearInterval(timer) },
    vscode.commands.registerCommand('aiUsage.show', () => execFile(APP, ['--show'])));
}
module.exports = { activate, deactivate() {} };
