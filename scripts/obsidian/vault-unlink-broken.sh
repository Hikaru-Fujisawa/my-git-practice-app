#!/usr/bin/env bash
#
# リンク先のノートが存在しないリンクを、普通のテキストに戻す（macOS 用）
#
#   ./vault-unlink-broken.sh [vault のパス]           変更案を表示するだけ（既定）
#   ./vault-unlink-broken.sh --apply [vault のパス]   実際に書き換える
#
# 対象は「どこにも解決できず、同じ名前のノートも 1 つも無い」リンクだけ。
# パスが古いだけのリンクは vault-fix-links.sh で直すこと。こちらでは触らない。
# 同名ノートが複数あって特定できないリンクも、人が選ぶべきなので触らない。
#
# 変換のしかた（Obsidian が画面に出している文字をそのまま残す）:
#   [[X]]            -> X
#   [[X|別名]]       -> 別名
#   [[X\|別名]]      -> 別名      （表の中で使うエスケープ形）
#   [[X#見出し]]     -> X
#   ![[X]]           -> X
#
# 書き換えの前に vault-backup.sh を実行すること。

set -euo pipefail

APPLY=0
args=()
for a in "$@"; do
  case "$a" in
    --apply) APPLY=1 ;;
    *) args+=("$a") ;;
  esac
done
VAULT="${args[0]-}"
VAULT="${VAULT:-${OBSIDIAN_VAULT:-$HOME/Library/Mobile Documents/iCloud~md~obsidian/Documents}}"

if [ ! -d "$VAULT" ]; then
  printf 'vault が見つかりません: %s\n' "$VAULT" >&2
  exit 1
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

find "$VAULT" -type f -not -path '*/.obsidian/*' -not -path '*/.trash/*' -not -name '.DS_Store' \
  | sed -e "s|^$VAULT/||" | LC_ALL=C sort > "$tmp/all-files.txt"
grep -E '\.md$' "$tmp/all-files.txt" > "$tmp/notes.txt" || true

: > "$tmp/linked-by.txt"
while IFS= read -r f; do
  grep -oh '\[\[[^]]*\]\]' "$VAULT/$f" 2>/dev/null \
    | sed -e 's|^\[\[||' -e 's|\]\]$||' -e 's/|.*//' -e 's/#.*//' \
          -e 's/\\\{1,\}$//' -e 's|^ *||' -e 's| *$||' \
    | grep -v '^$' \
    | awk -v src="$f" '{ printf "%s\t%s\n", $0, src }' >> "$tmp/linked-by.txt" || true
done < "$tmp/notes.txt"

{
  cat "$tmp/all-files.txt"
  sed -e 's|\.md$||' "$tmp/all-files.txt"
  sed -e 's|.*/||' "$tmp/all-files.txt"
  sed -e 's|.*/||' -e 's|\.md$||' "$tmp/all-files.txt"
} | LC_ALL=C sort -u > "$tmp/index.txt"

# vault ルートからのパスでも、リンク元ノートからの相対パスでも解決できないもの
awk -F'\t' '
  NR == FNR { idx[$0] = 1; next }
  {
    target = $1; src = $2
    if (target in idx) next
    dir = src; sub(/\/[^\/]*$/, "", dir)
    if (dir == src) dir = ""
    cand = (dir == "" ? target : dir "/" target)
    if (cand in idx) next
    print target "\t" src
  }
' "$tmp/index.txt" "$tmp/linked-by.txt" > "$tmp/unresolved.txt"

if [ ! -s "$tmp/unresolved.txt" ]; then
  printf 'リンク切れはありません。\n'
  exit 0
fi

awk -F'/' '{ base=$NF; sub(/\.md$/,"",base); printf "%s\n", base }' "$tmp/notes.txt" \
  | LC_ALL=C sort -u > "$tmp/note-names.txt"

# 同名ノートが 1 つも無いものだけを対象にする
: > "$tmp/plan.txt"
: > "$tmp/skipped.txt"
cut -f1 "$tmp/unresolved.txt" | LC_ALL=C sort -u | while IFS= read -r target; do
  base="${target##*/}"
  if LC_ALL=C grep -qxF "$base" "$tmp/note-names.txt"; then
    printf '%s\n' "$target" >> "$tmp/skipped.txt"
  else
    awk -F'\t' -v t="$target" '$1 == t { print $2 }' "$tmp/unresolved.txt" | LC_ALL=C sort -u \
      | awk -v t="$target" '{ printf "%s\t%s\n", $0, t }' >> "$tmp/plan.txt"
  fi
done

printf 'vault: %s\n\n' "$VAULT"

printf '=== テキストに戻すリンク（リンク先のノートが無いもの） ===\n'
if [ ! -s "$tmp/plan.txt" ]; then
  printf 'なし\n'
else
  total=0
  while IFS="$(printf '\t')" read -r file target; do
    # -i を付けないので書き込まない。置換数を数えて出すだけ。
    out="$(perl -CSDA -ne '
      BEGIN { $t = shift; $n = 0 }
      $n += s/!?\[\[\Q$t\E(?:#[^\]|]*)?(?:\\?\|([^\]]*))?\]\]/defined($1) ? $1 : $t/ge;
      END { print $n }
    ' "$target" "$VAULT/$file")"
    printf '%s 箇所  %s\n  [[%s]] -> テキスト\n' "$out" "$file" "$target"
    total=$((total + out))
  done < "$tmp/plan.txt"
  printf '\n対象: %s 箇所 / %s ファイル\n' \
    "$total" "$(cut -f1 "$tmp/plan.txt" | LC_ALL=C sort -u | wc -l | tr -d ' ')"
fi

if [ -s "$tmp/skipped.txt" ]; then
  printf '\n=== 触らないリンク（同名ノートがあるので、パスを直せる可能性） ===\n'
  sed -e 's|^|[[|' -e 's|$|]]|' "$tmp/skipped.txt"
  printf '\nvault-fix-links.sh で直せないか先に確認してください。\n'
fi

if [ ! -s "$tmp/plan.txt" ]; then
  exit 0
fi

if [ "$APPLY" -eq 0 ]; then
  printf '\n--apply を付けて再実行すると書き換えます（先に vault-backup.sh を推奨）。\n'
  exit 0
fi

printf '\n=== 書き換え中 ===\n'
changed=0
failed=0
while IFS="$(printf '\t')" read -r file target; do
  n="$(perl -CSDA -i -pe '
    BEGIN { $t = shift; $n = 0 }
    $n += s/!?\[\[\Q$t\E(?:#[^\]|]*)?(?:\\?\|([^\]]*))?\]\]/defined($1) ? $1 : $t/ge;
    END { print STDERR $n }
  ' "$target" "$VAULT/$file" 2>&1)"
  if [ "${n:-0}" -gt 0 ] 2>/dev/null; then
    printf '  %s 箇所  %s  [[%s]]\n' "$n" "$file" "$target"
    changed=$((changed + n))
  else
    printf '  !! 置換されませんでした: %s  [[%s]]\n' "$file" "$target" >&2
    failed=$((failed + 1))
  fi
done < "$tmp/plan.txt"
printf '\n合計 %s 箇所をテキストに戻しました。\n' "$changed"
if [ "$failed" -gt 0 ]; then
  printf '%s 件は置換できませんでした（上の !! 行）。\n' "$failed" >&2
  exit 1
fi
