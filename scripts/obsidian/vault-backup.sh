#!/usr/bin/env bash
#
# Obsidian vault を世代付きでローカルバックアップする（macOS 用）
#
#   ./vault-backup.sh [vault のパス]
#
# 環境変数:
#   OBSIDIAN_VAULT       vault のパス（引数が優先）
#   OBSIDIAN_BACKUP_DIR  保存先ルート（既定: ~/ObsidianBackups）
#   OBSIDIAN_KEEP        残す世代数（既定: 10）
#
# 直前の世代とハードリンクを張るので、2回目以降は差分ぶんしか容量を使わない。

set -euo pipefail

VAULT="${1:-${OBSIDIAN_VAULT:-$HOME/Library/Mobile Documents/iCloud~md~obsidian/Documents}}"
DEST_ROOT="${OBSIDIAN_BACKUP_DIR:-$HOME/ObsidianBackups}"
KEEP="${OBSIDIAN_KEEP:-10}"

if [ ! -d "$VAULT" ]; then
  printf 'vault が見つかりません: %s\n' "$VAULT" >&2
  exit 1
fi

# iCloud 上に実体が落ちていないファイル（.icloud プレースホルダ）があると
# バックアップが「空っぽのノート」で埋まるので先に警告する。
placeholders="$(find "$VAULT" -name '.*.icloud' | wc -l | tr -d ' ')"
if [ "$placeholders" -gt 0 ]; then
  printf '警告: 未ダウンロードのファイルが %s 件あります。先に vault-sync-check.sh を実行してください。\n' "$placeholders" >&2
fi

stamp="$(date +%Y%m%d-%H%M%S)"
dest="$DEST_ROOT/$stamp"
latest="$DEST_ROOT/latest"

mkdir -p "$DEST_ROOT"

link_opt=()
if [ -d "$latest" ]; then
  link_opt=(--link-dest "$(cd "$latest" && pwd -P)")
fi

rsync -a --delete \
  --exclude '.DS_Store' \
  --exclude '.trash/' \
  --exclude '.obsidian/workspace.json' \
  --exclude '.obsidian/workspace-mobile.json' \
  ${link_opt[@]+"${link_opt[@]}"} \
  "$VAULT"/ "$dest"/

ln -sfn "$dest" "$latest"

# 古い世代を削除（latest シンボリックリンクは対象外）
ls -1 "$DEST_ROOT" \
  | grep -E '^[0-9]{8}-[0-9]{6}$' \
  | sort -r \
  | tail -n "+$((KEEP + 1))" \
  | while IFS= read -r old; do
      printf '古い世代を削除: %s\n' "$old"
      rm -rf -- "${DEST_ROOT:?}/$old"
    done

printf 'バックアップ完了: %s\n' "$dest"
du -sh "$dest" 2>/dev/null || true
