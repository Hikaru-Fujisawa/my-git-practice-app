#!/usr/bin/env bash
#
# Obsidian vault の iCloud 同期まわりを点検する（macOS 用）
#
#   ./vault-sync-check.sh [vault のパス]
#   ./vault-sync-check.sh --download   未ダウンロードのファイルを実体化する
#
# 見るもの:
#   1. 未ダウンロードのプレースホルダ（.xxx.icloud）
#   2. 同期衝突でできた重複ファイル（conflicted copy / 2 など）
#   3. 直近 24 時間に更新されたファイル
#   4. vault 全体のファイル数とサイズ

set -euo pipefail

DOWNLOAD=0
args=()
for a in "$@"; do
  case "$a" in
    --download) DOWNLOAD=1 ;;
    *) args+=("$a") ;;
  esac
done

VAULT="${args[0]-}"
VAULT="${VAULT:-${OBSIDIAN_VAULT:-$HOME/Library/Mobile Documents/iCloud~md~obsidian/Documents}}"

if [ ! -d "$VAULT" ]; then
  printf 'vault が見つかりません: %s\n' "$VAULT" >&2
  exit 1
fi

printf 'vault: %s\n\n' "$VAULT"

printf '=== 1. 未ダウンロードのファイル ===\n'
placeholders="$(mktemp)"
trap 'rm -f "$placeholders"' EXIT
find "$VAULT" -name '.*.icloud' -print > "$placeholders"
count="$(wc -l < "$placeholders" | tr -d ' ')"
if [ "$count" -eq 0 ]; then
  printf 'なし（すべてローカルに実体があります）\n'
else
  printf '%s 件:\n' "$count"
  # .xxx.icloud -> 本来のファイル名に戻して表示
  sed -e "s|^$VAULT/||" \
      -e 's|/\.\([^/]*\)\.icloud$|/\1|' \
      -e 's|^\.\([^/]*\)\.icloud$|\1|' "$placeholders" | head -50
  [ "$count" -gt 50 ] && printf '... 他 %s 件\n' "$((count - 50))"
  if [ "$DOWNLOAD" -eq 1 ]; then
    printf '\nダウンロードを要求中...\n'
    while IFS= read -r p; do
      brctl download "$p" 2>/dev/null || true
    done < "$placeholders"
    printf 'ダウンロード要求を送りました。完了まで少し待ってから再実行してください。\n'
  else
    printf '\n--download を付けて再実行すると実体をダウンロードします。\n'
  fi
fi

printf '\n=== 2. 同期衝突でできた重複ファイル ===\n'
conflicts="$(find "$VAULT" \( -name '*conflicted copy*' -o -name '* 2.md' -o -name '*-conflict-*' \) -not -path '*/.trash/*')"
if [ -z "$conflicts" ]; then
  printf 'なし\n'
else
  printf '%s\n' "$conflicts" | sed -e "s|^$VAULT/||"
  printf '\n中身を見比べてから手で消してください（自動削除はしません）。\n'
fi

printf '\n=== 3. 直近 24 時間に更新されたファイル ===\n'
recent="$(find "$VAULT" -name '*.md' -mtime -1 -not -path '*/.obsidian/*' -not -path '*/.trash/*')"
if [ -z "$recent" ]; then
  printf 'なし\n'
else
  printf '%s\n' "$recent" | sed -e "s|^$VAULT/||" | head -30
fi

printf '\n=== 4. vault 全体 ===\n'
md_count="$(find "$VAULT" -name '*.md' -not -path '*/.obsidian/*' -not -path '*/.trash/*' | wc -l | tr -d ' ')"
all_count="$(find "$VAULT" -type f -not -path '*/.obsidian/*' | wc -l | tr -d ' ')"
printf 'ノート(.md): %s 件\n' "$md_count"
printf 'ファイル総数: %s 件\n' "$all_count"
printf 'サイズ: %s\n' "$(du -sh "$VAULT" 2>/dev/null | cut -f1)"
