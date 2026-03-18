# claude-restore-kit

Claude Code のセッションを自動バックアップ・復元するツール。

OS 再起動やクラッシュ後に、直前まで使っていた Claude Code セッションを Windows Terminal / tmux / Terminal.app のタブとしてまとめて復元する。

## 対応 OS

| OS | Terminal | 自動起動 |
|---|---|---|
| Windows | Windows Terminal | スタートアップフォルダ (.bat) |
| macOS | tmux / Terminal.app | launchd |
| Linux | tmux / gnome-terminal / kitty / xterm | systemd user service |

## セットアップ

```bash
git clone https://github.com/mikan-foundation/claude-restore-kit.git
cd claude-restore-kit
./install-watchdog.sh
```

アンインストール:

```bash
./install-watchdog.sh --uninstall
```

## 使い方

### セッション復元

```bash
./restore-claude.sh              # 全セッション復元
./restore-claude.sh --dry        # 何が復元されるか確認のみ
./restore-claude.sh --pick       # 選択して復元
./restore-claude.sh --auto       # 自動モード (スタートアップ用)
```

### 手動バックアップ

```bash
./restore-claude.sh --save       # 現在のセッションをバックアップ
```

### Watchdog

`install-watchdog.sh` を実行すると、60 秒ごとにセッション情報をバックアップする watchdog が常駐する。手動で起動する場合:

```bash
./claude-watchdog.sh
```

停止:

```bash
kill $(cat ~/.claude/watchdog.pid)
```

## 仕組み

1. **watchdog** が `~/.claude/sessions/*.json` を 60 秒ごとにスキャンし、`~/.claude/sessions-backup.txt` に書き出す
2. **restore** がセッション情報を読み取り、各プロジェクトディレクトリで `claude --resume <session-id>` を実行するタブを開く
3. クラッシュ時は sessions/ に残った JSON から、正常シャットダウン時はバックアップファイルからセッションを復元する

## ファイル構成

```
claude-restore-kit/
├── restore-claude.sh       # セッション復元 (メインスクリプト)
├── restore-claude.bat      # Windows 用ランチャー
├── claude-watchdog.sh      # セッション監視デーモン
├── claude-watchdog.bat     # Windows 用ランチャー
└── install-watchdog.sh     # OS 別の自動起動セットアップ
```

## License

MIT
