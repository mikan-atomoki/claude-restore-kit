#!/bin/bash
# install-watchdog.sh
# watchdog と restore を OS のログイン時に自動起動するよう登録する
# 対応OS: Windows (Git Bash/MSYS2), macOS (launchd), Linux (systemd)
#
# 使い方:
#   ./install-watchdog.sh            # インストール
#   ./install-watchdog.sh --uninstall # アンインストール

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# --- OS判定 ---
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) CURRENT_OS="windows" ;;
  Darwin*)               CURRENT_OS="macos"   ;;
  *)                     CURRENT_OS="linux"    ;;
esac

# =============================================================================
# Windows: スタートアップフォルダに .bat を配置
# =============================================================================
install_windows() {
  STARTUP_DIR="$(cygpath "$APPDATA" 2>/dev/null || echo "$HOME/AppData/Roaming")/Microsoft/Windows/Start Menu/Programs/Startup"
  BASH_EXE="$(cygpath -w "$(which bash)" 2>/dev/null || echo 'C:\Program Files\Git\bin\bash.exe')"
  WIN_WATCHDOG="$(cygpath -w "$SCRIPT_DIR/claude-watchdog.sh" 2>/dev/null)"
  WIN_RESTORE="$(cygpath -w "$SCRIPT_DIR/restore-claude.sh" 2>/dev/null)"

  # watchdog: 最小化で常駐
  cat > "$STARTUP_DIR/claude-watchdog.bat" << EOF
@echo off
start /min "Claude Watchdog" "$BASH_EXE" "$WIN_WATCHDOG"
EOF

  # 自動復元: 起動後に前回セッションを復元
  cat > "$STARTUP_DIR/claude-restore.bat" << EOF
@echo off
REM 少し待ってからリストア (OS起動直後はまだ準備できてない)
timeout /t 5 /nobreak >nul
"$BASH_EXE" "$WIN_RESTORE" --auto
EOF

  echo "スタートアップに登録しました:"
  echo "  $STARTUP_DIR/claude-watchdog.bat"
  echo "  $STARTUP_DIR/claude-restore.bat"
}

uninstall_windows() {
  STARTUP_DIR="$(cygpath "$APPDATA" 2>/dev/null || echo "$HOME/AppData/Roaming")/Microsoft/Windows/Start Menu/Programs/Startup"

  rm -f "$STARTUP_DIR/claude-watchdog.bat"
  rm -f "$STARTUP_DIR/claude-restore.bat"
  echo "スタートアップから削除しました"

  # 動いてる watchdog も止める
  if [[ -f "$HOME/.claude/watchdog.pid" ]]; then
    kill "$(<"$HOME/.claude/watchdog.pid")" 2>/dev/null
    rm -f "$HOME/.claude/watchdog.pid"
    echo "watchdog プロセスを停止しました"
  fi
}

# =============================================================================
# macOS: launchd plist を ~/Library/LaunchAgents/ に配置
# =============================================================================
install_macos() {
  LAUNCH_AGENTS_DIR="$HOME/Library/LaunchAgents"
  mkdir -p "$LAUNCH_AGENTS_DIR"

  WATCHDOG_PLIST="$LAUNCH_AGENTS_DIR/com.claude.watchdog.plist"
  WATCHDOG_SCRIPT="$SCRIPT_DIR/claude-watchdog.sh"
  RESTORE_SCRIPT="$SCRIPT_DIR/restore-claude.sh"

  # watchdog 用 plist
  cat > "$WATCHDOG_PLIST" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>com.claude.watchdog</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$WATCHDOG_SCRIPT</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <false/>
  <key>StandardOutPath</key>
  <string>$HOME/.claude/watchdog.log</string>
  <key>StandardErrorPath</key>
  <string>$HOME/.claude/watchdog.log</string>
</dict>
</plist>
EOF

  # plist を読み込む
  launchctl unload "$WATCHDOG_PLIST" 2>/dev/null
  launchctl load "$WATCHDOG_PLIST"

  echo "launchd に watchdog を登録しました:"
  echo "  $WATCHDOG_PLIST"
  echo ""
  echo "restore の自動起動について:"
  echo "  macOS では以下のコマンドを ~/.zprofile に追加してください:"
  echo "    # Claude セッション自動復元"
  echo "    sleep 3 && $RESTORE_SCRIPT --auto &"
}

uninstall_macos() {
  WATCHDOG_PLIST="$HOME/Library/LaunchAgents/com.claude.watchdog.plist"

  if [[ -f "$WATCHDOG_PLIST" ]]; then
    launchctl unload "$WATCHDOG_PLIST" 2>/dev/null
    rm -f "$WATCHDOG_PLIST"
    echo "launchd から watchdog を削除しました"
  else
    echo "watchdog の plist が見つかりません (未インストール)"
  fi

  # 動いてる watchdog も止める
  if [[ -f "$HOME/.claude/watchdog.pid" ]]; then
    kill "$(<"$HOME/.claude/watchdog.pid")" 2>/dev/null
    rm -f "$HOME/.claude/watchdog.pid"
    echo "watchdog プロセスを停止しました"
  fi

  echo ""
  echo "~/.zprofile に restore の行を追加していた場合は手動で削除してください"
}

# =============================================================================
# Linux: systemd ユーザーサービスを ~/.config/systemd/user/ に配置
# =============================================================================
install_linux() {
  SYSTEMD_DIR="$HOME/.config/systemd/user"
  mkdir -p "$SYSTEMD_DIR"

  WATCHDOG_SERVICE="$SYSTEMD_DIR/claude-watchdog.service"
  WATCHDOG_SCRIPT="$SCRIPT_DIR/claude-watchdog.sh"
  RESTORE_SCRIPT="$SCRIPT_DIR/restore-claude.sh"

  # watchdog 用 systemd ユーザーサービス
  cat > "$WATCHDOG_SERVICE" << EOF
[Unit]
Description=Claude Code Session Watchdog
After=default.target

[Service]
Type=simple
ExecStart=/bin/bash $WATCHDOG_SCRIPT
Restart=on-failure
RestartSec=10

[Install]
WantedBy=default.target
EOF

  # サービスを有効化して起動
  systemctl --user daemon-reload
  systemctl --user enable claude-watchdog.service
  systemctl --user start claude-watchdog.service

  echo "systemd ユーザーサービスに watchdog を登録しました:"
  echo "  $WATCHDOG_SERVICE"
  echo ""
  echo "restore の自動起動について:"
  echo "  以下のいずれかの方法で設定してください:"
  echo ""
  echo "  方法1: ~/.profile に追加"
  echo "    # Claude セッション自動復元"
  echo "    sleep 3 && $RESTORE_SCRIPT --auto &"
  echo ""
  echo "  方法2: XDG autostart (デスクトップ環境の場合)"
  echo "    ~/.config/autostart/claude-restore.desktop を作成"
}

uninstall_linux() {
  WATCHDOG_SERVICE="$HOME/.config/systemd/user/claude-watchdog.service"

  if [[ -f "$WATCHDOG_SERVICE" ]]; then
    systemctl --user stop claude-watchdog.service 2>/dev/null
    systemctl --user disable claude-watchdog.service 2>/dev/null
    rm -f "$WATCHDOG_SERVICE"
    systemctl --user daemon-reload
    echo "systemd から watchdog を削除しました"
  else
    echo "watchdog サービスが見つかりません (未インストール)"
  fi

  # 動いてる watchdog も止める
  if [[ -f "$HOME/.claude/watchdog.pid" ]]; then
    kill "$(<"$HOME/.claude/watchdog.pid")" 2>/dev/null
    rm -f "$HOME/.claude/watchdog.pid"
    echo "watchdog プロセスを停止しました"
  fi

  echo ""
  echo "~/.profile や ~/.config/autostart/ に restore を追加していた場合は手動で削除してください"
}

# =============================================================================
# メイン処理
# =============================================================================
case "${1:-}" in
  --uninstall)
    echo "アンインストール中... (OS: $CURRENT_OS)"
    case "$CURRENT_OS" in
      windows) uninstall_windows ;;
      macos)   uninstall_macos   ;;
      linux)   uninstall_linux   ;;
    esac
    ;;
  *)
    echo "インストール中... (OS: $CURRENT_OS)"
    case "$CURRENT_OS" in
      windows) install_windows ;;
      macos)   install_macos   ;;
      linux)   install_linux   ;;
    esac
    ;;
esac
