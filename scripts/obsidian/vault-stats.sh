#!/usr/bin/env bash
#
# Obsidian vault の中身を棚卸しする（macOS 用 / Linux でも動く）
#
#   ./vault-stats.sh [vault のパス]
#
# 見るもの:
#   1. ノート数・文字数
#   2. 空ノート / ほぼ空のノート
#   3. リンク切れの [[wikilink]]
#   4. どこからもリンクされていないノート（孤立ノート）
#   5. 使われているタグ
#   6. 大きいノート上位

set -euo pipefail

VAULT="${1:-${OBSIDIAN_VAULT:-$HOME/Library/Mobile Documents/iCloud~md~obsidian/Documents}}"

if [ ! -d "$VAULT" ]; then
  printf 'vault が見つかりません: %s\n' "$VAULT" >&2
  exit 1
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# --- 対象ファイルの一覧（vault からの相対パス） -----------------------------
find "$VAULT" -type f -not -path '*/.obsidian/*' -not -path '*/.trash/*' -not -name '.DS_Store' \
  | sed -e "s|^$VAULT/||" | sort > "$tmp/all-files.txt"
grep -E '\.md$' "$tmp/all-files.txt" > "$tmp/notes.txt" || true

note_count="$(wc -l < "$tmp/notes.txt" | tr -d ' ')"

printf 'vault: %s\n\n' "$VAULT"
printf '=== 1. 規模 ===\n'
printf 'ノート(.md): %s 件\n' "$note_count"
printf '添付・その他: %s 件\n' "$(($(wc -l < "$tmp/all-files.txt" | tr -d ' ') - note_count))"

if [ "$note_count" -eq 0 ]; then
  printf '\nノートが 1 件もありません。\n'
  exit 0
fi

chars=0
while IFS= read -r f; do
  n="$(wc -m < "$VAULT/$f" | tr -d ' ')"
  chars=$((chars + n))
done < "$tmp/notes.txt"
printf '総文字数: %s 文字（1 ノート平均 %s 文字）\n' "$chars" "$((chars / note_count))"

# --- 空ノート ---------------------------------------------------------------
printf '\n=== 2. 空 / ほぼ空のノート（100 文字未満） ===\n'
while IFS= read -r f; do
  n="$(wc -m < "$VAULT/$f" | tr -d ' ')"
  if [ "$n" -lt 100 ]; then
    printf '%6s 文字  %s\n' "$n" "$f"
  fi
done < "$tmp/notes.txt" > "$tmp/empty.txt"
if [ -s "$tmp/empty.txt" ]; then
  head -30 "$tmp/empty.txt"
  printf '\n合計 %s 件\n' "$(wc -l < "$tmp/empty.txt" | tr -d ' ')"
else
  printf 'なし\n'
fi

# --- リンクの収集 -----------------------------------------------------------
# [[target]] / [[target|別名]] / [[target#見出し]] / ![[埋め込み]] を拾う。
# リンクを含まないノートでは grep が 1 を返すので、|| true で set -e を回避する。
: > "$tmp/linked-by.txt"
while IFS= read -r f; do
  grep -oh '\[\[[^]]*\]\]' "$VAULT/$f" 2>/dev/null \
    | sed -e 's|^\[\[||' -e 's|\]\]$||' -e 's/|.*//' -e 's/#.*//' \
             -e 's/\\\{1,\}$//' -e 's|^ *||' -e 's| *$||' \
    | grep -v '^$' \
    | awk -v src="$f" '{ printf "%s\t%s\n", $0, src }' >> "$tmp/linked-by.txt" || true
done < "$tmp/notes.txt"
cut -f1 "$tmp/linked-by.txt" | LC_ALL=C sort -u > "$tmp/links.txt"

# リンク先として有効な名前の索引（相対パス、拡張子あり/なし、ベース名）
{
  cat "$tmp/all-files.txt"
  sed -e 's|\.md$||' "$tmp/all-files.txt"
  sed -e 's|.*/||' "$tmp/all-files.txt"
  sed -e 's|.*/||' -e 's|\.md$||' "$tmp/all-files.txt"
} | LC_ALL=C sort -u > "$tmp/index.txt"

printf '\n=== 3. リンク切れ ===\n'
broken="$(LC_ALL=C comm -23 "$tmp/links.txt" "$tmp/index.txt" || true)"
if [ -z "$broken" ]; then
  printf 'なし（%s 本のリンクはすべて解決できました）\n' "$(wc -l < "$tmp/links.txt" | tr -d ' ')"
else
  printf '%s\n' "$broken" | head -40 | while IFS= read -r b; do
    src="$(grep -F "$(printf '%s\t' "$b")" "$tmp/linked-by.txt" | cut -f2 | sort -u | head -3 | tr '\n' ',' | sed 's|,$||')"
    printf '[[%s]]  <- %s\n' "$b" "$src"
  done
  printf '\n合計 %s 本\n' "$(printf '%s\n' "$broken" | wc -l | tr -d ' ')"
fi

# --- 孤立ノート -------------------------------------------------------------
printf '\n=== 4. どこからもリンクされていないノート ===\n'
sed -e 's|.*/||' -e 's|\.md$||' "$tmp/notes.txt" | LC_ALL=C sort -u > "$tmp/note-names.txt"
# リンクは [[note]] と [[folder/note]] の両方の書き方がありうるので、
# 比較する前にリンク側もベース名（拡張子なし）に揃える。
sed -e 's|.*/||' -e 's|\.md$||' "$tmp/links.txt" | LC_ALL=C sort -u > "$tmp/linked-names.txt"
orphans="$(LC_ALL=C comm -23 "$tmp/note-names.txt" "$tmp/linked-names.txt" || true)"
if [ -z "$orphans" ]; then
  printf 'なし\n'
else
  printf '%s\n' "$orphans" | head -40
  printf '\n合計 %s 件\n' "$(printf '%s\n' "$orphans" | wc -l | tr -d ' ')"
fi

# --- タグ -------------------------------------------------------------------
# URL のフラグメント (…/edit#gid=0) と CSS の色コード (#ff7a3c) はタグではないので除く。
# 「今日の分。#日報」のように日本語の句読点に続くタグは拾う。
printf '\n=== 5. よく使われているタグ 上位 20 ===\n'
tags="$(while IFS= read -r f; do
  grep -ohE '(^|[^A-Za-z0-9=/_.?&#-])#[-A-Za-z0-9_/ぁ-んァ-ヶ一-龠ー]{1,}' "$VAULT/$f" 2>/dev/null || true
done < "$tmp/notes.txt" \
  | sed -E 's/^[^#]*#/#/' \
  | grep -vE '^#[0-9]+$' \
  | grep -viE '^#[0-9a-f]{3}$|^#[0-9a-f]{6}$' \
  | sort | uniq -c | sort -rn | head -20)"
if [ -z "$tags" ]; then
  printf 'なし\n'
else
  printf '%s\n' "$tags"
fi

# --- 大きいノート -----------------------------------------------------------
printf '\n=== 6. 大きいノート 上位 10 ===\n'
while IFS= read -r f; do
  printf '%s\t%s\n' "$(wc -c < "$VAULT/$f" | tr -d ' ')" "$f"
done < "$tmp/notes.txt" | sort -rn | head -10 | awk -F'\t' '{printf "%8.1f KB  %s\n", $1/1024, $2}'
