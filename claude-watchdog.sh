#!/bin/bash
# claude-watchdog.sh
# Claude Code セッション情報を定期的にバックアップする常駐スクリプト
# 止めるには: kill $(cat ~/.claude/watchdog.pid)
# 対応OS: Windows (Git Bash/MSYS2), macOS, Linux

# --- OS判定 ---
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) CURRENT_OS="windows" ;;
  Darwin*)               CURRENT_OS="macos"   ;;
  *)                     CURRENT_OS="linux"    ;;
esac

CLAUDE_DIR="$HOME/.claude"
SESSIONS_DIR="$CLAUDE_DIR/sessions"
BACKUP_FILE="$CLAUDE_DIR/sessions-backup.txt"
PID_FILE="$CLAUDE_DIR/watchdog.pid"
INTERVAL=60  # 秒

# 既に動いてたら終了
if [[ -f "$PID_FILE" ]]; then
  old_pid=$(<"$PID_FILE")
  if kill -0 "$old_pid" 2>/dev/null; then
    echo "watchdog は既に動いています (PID: $old_pid)"
    exit 0
  fi
fi

echo $$ > "$PID_FILE"
echo "Claude watchdog 起動 (PID: $$, 間隔: ${INTERVAL}秒, OS: $CURRENT_OS)"

json_val() {
  echo "$1" | sed -n "s/.*\"$2\"[[:space:]]*:[[:space:]]*\"\\([^\"]*\\)\".*/\\1/p"
}

json_num() {
  echo "$1" | sed -n "s/.*\"$2\"[[:space:]]*:[[:space:]]*\\([0-9]*\\).*/\\1/p"
}

# Windowsパス (C:\foo\bar) をUnixパス (/c/foo/bar) に変換
# macOS/Linux ではそのまま返す
to_unix_path() {
  if [[ "$CURRENT_OS" == "windows" ]]; then
    echo "$1" | sed 's|\\|/|g; s|^\([A-Z]\):|/\L\1|'
  else
    echo "$1"
  fi
}

cleanup() {
  rm -f "$PID_FILE"
  exit 0
}
trap cleanup EXIT INT TERM

while true; do
  if ls "$SESSIONS_DIR"/*.json &>/dev/null; then
    now=$(date +%s)
    : > "$BACKUP_FILE.tmp"
    for f in "$SESSIONS_DIR"/*.json; do
      [[ -f "$f" ]] || continue
      content=$(<"$f")
      cwd=$(json_val "$content" "cwd" | sed 's/\\\\/\//g')
      sid=$(json_val "$content" "sessionId")
      started=$(json_num "$content" "startedAt")

      # startedAt はミリ秒なので秒に変換
      if [[ -n "$started" ]]; then
        started_sec=$((started / 1000))
      else
        started_sec=0
      fi

      # 条件: cwd とsid があり、ディレクトリが存在し、24時間以内に開始
      if [[ -n "$cwd" && -n "$sid" ]]; then
        unix_cwd=$(to_unix_path "$cwd")
        age=$(( now - started_sec ))
        if [[ -d "$unix_cwd" && $age -lt 86400 ]]; then
          echo "$cwd	$sid	$started_sec" >> "$BACKUP_FILE.tmp"
        fi
      fi
    done
    mv "$BACKUP_FILE.tmp" "$BACKUP_FILE"
  fi
  /usr/bin/sleep "$INTERVAL"
done
