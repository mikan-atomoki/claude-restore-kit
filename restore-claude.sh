#!/bin/bash
# restore-claude.sh
# クラッシュ/再起動後に、直前の全Claude Codeセッションを復元する
# Windows / macOS / Linux 対応
#
# 使い方:
#   bash restore-claude.sh              # 全セッション復元
#   bash restore-claude.sh --dry        # 何が復元されるか確認のみ
#   bash restore-claude.sh --pick       # 選択して復元
#   bash restore-claude.sh --save       # 現在のセッションをバックアップ
#   bash restore-claude.sh --auto       # 自動モード (スタートアップ用、セッションがあれば復元)

# === OS 検出 ===
detect_os() {
  case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*) echo "windows" ;;
    Darwin*) echo "macos" ;;
    *) echo "linux" ;;
  esac
}
OS=$(detect_os)

CLAUDE_DIR="$HOME/.claude"
SESSIONS_DIR="$CLAUDE_DIR/sessions"
BACKUP_FILE="$CLAUDE_DIR/sessions-backup.txt"
MAX_AGE=86400  # 24時間以内のセッションのみ対象

json_val() {
  echo "$1" | sed -n "s/.*\"$2\"[[:space:]]*:[[:space:]]*\"\\([^\"]*\\)\".*/\\1/p"
}

json_num() {
  echo "$1" | sed -n "s/.*\"$2\"[[:space:]]*:[[:space:]]*\\([0-9]*\\).*/\\1/p"
}

# ディレクトリ存在チェック
# Windows: バックスラッシュのパスを Unix パスに変換してからチェック
# macOS/Linux: そのまま
dir_exists() {
  local d="$1"
  if [[ "$OS" == "windows" ]]; then
    local unix_d=$(echo "$d" | sed 's|\\|/|g; s|^\([A-Z]\):|/\L\1|')
    [[ -d "$unix_d" ]]
  else
    [[ -d "$d" ]]
  fi
}

# === ターミナル起動: Windows (Windows Terminal) ===
launch_windows() {
  local -n _sel_cwds=$1
  local -n _sel_sids=$2
  local -n _sel_names=$3

  local wt_cmd="wt.exe"
  local first=true

  for i in "${!_sel_cwds[@]}"; do
    local dir="${_sel_cwds[$i]}"
    local sid="${_sel_sids[$i]}"
    local title="${_sel_names[$i]}"
    # Windows Terminal にはバックスラッシュのパスを渡す
    local win_dir=$(echo "$dir" | sed 's|/|\\|g')

    if $first; then
      wt_cmd="$wt_cmd new-tab --profile \"Windows PowerShell\" --title \"$title\" -d \"$win_dir\" claude --resume \"$sid\""
      first=false
    else
      wt_cmd="$wt_cmd \\; new-tab --profile \"Windows PowerShell\" --title \"$title\" -d \"$win_dir\" claude --resume \"$sid\""
    fi
  done

  echo "Windows Terminal を起動中..."
  eval "$wt_cmd" 2>/dev/null &
}

# === ターミナル起動: macOS ===
# tmux があれば tmux を使い、なければ Terminal.app を osascript で操作
launch_macos() {
  local -n _sel_cwds=$1
  local -n _sel_sids=$2
  local -n _sel_names=$3

  if command -v tmux &>/dev/null; then
    launch_tmux _sel_cwds _sel_sids _sel_names
    return
  fi

  # Terminal.app を osascript で操作
  echo "Terminal.app でセッションを開いています..."
  local first=true
  for i in "${!_sel_cwds[@]}"; do
    local dir="${_sel_cwds[$i]}"
    local sid="${_sel_sids[$i]}"
    local title="${_sel_names[$i]}"
    local cmd="cd '$dir' && claude --resume '$sid'"

    if $first; then
      # 最初のタブ: 新しいウィンドウを開く
      osascript -e "
        tell application \"Terminal\"
          activate
          do script \"$cmd\"
          set custom title of front window to \"$title\"
        end tell
      " 2>/dev/null
      first=false
    else
      # 2つ目以降: 新しいタブを開く
      osascript -e "
        tell application \"Terminal\"
          activate
          tell application \"System Events\" to keystroke \"t\" using command down
          delay 0.3
          do script \"$cmd\" in front window
          set custom title of front window to \"$title\"
        end tell
      " 2>/dev/null
    fi
  done
}

# === ターミナル起動: Linux ===
# tmux を優先、なければ gnome-terminal / kitty / xterm にフォールバック
launch_linux() {
  local -n _sel_cwds=$1
  local -n _sel_sids=$2
  local -n _sel_names=$3

  if command -v tmux &>/dev/null; then
    launch_tmux _sel_cwds _sel_sids _sel_names
    return
  fi

  # tmux がない場合のフォールバック
  if command -v gnome-terminal &>/dev/null; then
    echo "gnome-terminal でセッションを開いています..."
    for i in "${!_sel_cwds[@]}"; do
      local dir="${_sel_cwds[$i]}"
      local sid="${_sel_sids[$i]}"
      local title="${_sel_names[$i]}"
      gnome-terminal --tab --title="$title" --working-directory="$dir" \
        -- bash -c "claude --resume '$sid'; exec bash" 2>/dev/null &
    done
  elif command -v kitty &>/dev/null; then
    echo "kitty でセッションを開いています..."
    for i in "${!_sel_cwds[@]}"; do
      local dir="${_sel_cwds[$i]}"
      local sid="${_sel_sids[$i]}"
      local title="${_sel_names[$i]}"
      kitty --title "$title" --directory "$dir" \
        bash -c "claude --resume '$sid'; exec bash" &
    done
  elif command -v xterm &>/dev/null; then
    echo "xterm でセッションを開いています..."
    for i in "${!_sel_cwds[@]}"; do
      local dir="${_sel_cwds[$i]}"
      local sid="${_sel_sids[$i]}"
      local title="${_sel_names[$i]}"
      xterm -T "$title" -e "cd '$dir' && claude --resume '$sid'; exec bash" &
    done
  else
    echo "エラー: 対応するターミナルが見つかりません"
    echo "tmux, gnome-terminal, kitty, xterm のいずれかをインストールしてください"
    exit 1
  fi
}

# === tmux 共通処理 (macOS / Linux 共用) ===
launch_tmux() {
  local -n _t_cwds=$1
  local -n _t_sids=$2
  local -n _t_names=$3

  local session_name="claude-restore"

  # 既存の同名セッションがあれば削除
  tmux kill-session -t "$session_name" 2>/dev/null

  echo "tmux セッション '$session_name' を作成中..."
  local first=true
  for i in "${!_t_cwds[@]}"; do
    local dir="${_t_cwds[$i]}"
    local sid="${_t_sids[$i]}"
    local title="${_t_names[$i]}"

    if $first; then
      # 最初のウィンドウでセッションを作成
      tmux new-session -d -s "$session_name" -n "$title" -c "$dir"
      tmux send-keys -t "$session_name" "claude --resume '$sid'" C-m
      first=false
    else
      # 追加ウィンドウを作成
      tmux new-window -t "$session_name" -n "$title" -c "$dir"
      tmux send-keys -t "$session_name" "claude --resume '$sid'" C-m
    fi
  done

  # tmux セッションにアタッチ
  if [[ -n "$TMUX" ]]; then
    # 既に tmux 内にいる場合はスイッチ
    tmux switch-client -t "$session_name"
  else
    tmux attach-session -t "$session_name"
  fi
}

# === --save モード ===
if [[ "$1" == "--save" ]]; then
  : > "$BACKUP_FILE"
  count=0
  now=$(date +%s)
  for f in "$SESSIONS_DIR"/*.json; do
    [[ -f "$f" ]] || continue
    content=$(<"$f")
    cwd=$(json_val "$content" "cwd" | sed 's/\\\\/\//g')
    sid=$(json_val "$content" "sessionId")
    started=$(json_num "$content" "startedAt")
    started_sec=$(( ${started:-0} / 1000 ))

    if [[ -n "$cwd" && -n "$sid" ]] && dir_exists "$cwd"; then
      echo "$cwd	$sid	$started_sec" >> "$BACKUP_FILE"
      echo "  $(basename "$cwd")  ($cwd)"
      ((count++))
    fi
  done
  echo "$count セッションをバックアップしました"
  exit 0
fi

# === セッション情報を収集 ===
declare -a cwds=()
declare -a sids=()
declare -a names=()
now=$(date +%s)

# sessions/ から読む (クラッシュ時はファイルが残ってる)
found_live=false
for f in "$SESSIONS_DIR"/*.json; do
  [[ -f "$f" ]] || continue
  content=$(<"$f")
  cwd=$(json_val "$content" "cwd" | sed 's/\\\\/\//g')
  sid=$(json_val "$content" "sessionId")
  started=$(json_num "$content" "startedAt")
  started_sec=$(( ${started:-0} / 1000 ))
  age=$(( now - started_sec ))

  # 24時間以内 & ディレクトリが存在
  if [[ -n "$cwd" && -n "$sid" && $age -lt $MAX_AGE ]] && dir_exists "$cwd"; then
    cwds+=("$cwd")
    sids+=("$sid")
    names+=("$(basename "$cwd")")
    found_live=true
  fi
done
source_msg="(sessions/ から取得)"

# sessions/ が空ならバックアップから
if [[ "$found_live" == false && -f "$BACKUP_FILE" ]]; then
  while IFS=$'\t' read -r cwd sid started_sec; do
    # started_sec が空の場合（旧フォーマット）は age チェックをスキップ
    if [[ -z "$started_sec" ]]; then
      if [[ -n "$cwd" && -n "$sid" ]] && dir_exists "$cwd"; then
        cwds+=("$cwd")
        sids+=("$sid")
        names+=("$(basename "$cwd")")
      fi
      continue
    fi
    age=$(( now - ${started_sec:-0} ))
    if [[ -n "$cwd" && -n "$sid" && $age -lt $MAX_AGE ]] && dir_exists "$cwd"; then
      cwds+=("$cwd")
      sids+=("$sid")
      names+=("$(basename "$cwd")")
    fi
  done < "$BACKUP_FILE"
  source_msg="(バックアップから取得)"
fi

# 重複排除 (同じ cwd のセッションは最新のみ)
declare -A seen=()
declare -a uniq_cwds=()
declare -a uniq_sids=()
declare -a uniq_names=()
for i in "${!cwds[@]}"; do
  key="${cwds[$i]}"
  if [[ -z "${seen[$key]}" ]]; then
    seen[$key]=1
    uniq_cwds+=("${cwds[$i]}")
    uniq_sids+=("${sids[$i]}")
    uniq_names+=("${names[$i]}")
  fi
done
cwds=("${uniq_cwds[@]}")
sids=("${uniq_sids[@]}")
names=("${uniq_names[@]}")

if [[ ${#cwds[@]} -eq 0 ]]; then
  if [[ "$1" == "--auto" ]]; then
    # 自動モードでは復元するものがなければ静かに終了
    exit 0
  fi
  echo "復元するセッションがありません"
  exit 0
fi

echo "=== ${#cwds[@]} 個のセッション $source_msg ==="
echo ""
for i in "${!cwds[@]}"; do
  echo "  [$((i+1))] ${names[$i]}  (${cwds[$i]})"
done
echo ""

# --dry モード
if [[ "$1" == "--dry" ]]; then
  echo "(dry run: 実行しません)"
  exit 0
fi

# --pick モード
if [[ "$1" == "--pick" ]]; then
  echo "復元するセッション番号を入力 (カンマ区切り、例: 1,3): "
  read -r picks
  selected=()
  IFS=',' read -ra nums <<< "$picks"
  for n in "${nums[@]}"; do
    n=$(echo "$n" | tr -d ' ')
    idx=$((n - 1))
    if [[ $idx -ge 0 && $idx -lt ${#cwds[@]} ]]; then
      selected+=($idx)
    fi
  done
  if [[ ${#selected[@]} -eq 0 ]]; then
    echo "有効な番号がありません"
    exit 1
  fi
else
  selected=()
  for i in "${!cwds[@]}"; do
    selected+=($i)
  done
fi

# === 選択されたセッション用の配列を構築 ===
declare -a sel_cwds=()
declare -a sel_sids=()
declare -a sel_names=()
for i in "${selected[@]}"; do
  sel_cwds+=("${cwds[$i]}")
  sel_sids+=("${sids[$i]}")
  sel_names+=("${names[$i]}")
done

# === OS に応じてターミナルを起動 ===
case "$OS" in
  windows) launch_windows sel_cwds sel_sids sel_names ;;
  macos)   launch_macos   sel_cwds sel_sids sel_names ;;
  linux)   launch_linux   sel_cwds sel_sids sel_names ;;
esac

echo "完了！"
