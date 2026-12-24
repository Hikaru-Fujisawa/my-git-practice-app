#!/usr/bin/env bash
#
# リンク切れのうち「パスだけが古いもの」を正しいパスに書き換える（macOS 用）
#
#   ./vault-fix-links.sh [vault のパス]           変更案を表示するだけ（既定）
#   ./vault-fix-links.sh --apply [vault のパス]   実際に書き換える
#
# 直すのは、リンク先と同じ名前のノートが vault 内に「ちょうど 1 つ」見つかる場合だけ。
# 候補が 0 件（そもそも存在しないノート）や 2 件以上（どれを指すか決められない）は
# 触らずに報告する。
#
# 書き換えの前に vault-backup.sh を実行しておくこと。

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

# リンクの収集（vault-stats.sh と同じ規則）
: > "$tmp/linked-by.txt"
while IFS= read -r f; do
  grep -oh '\[\[[^]]*\]\]' "$VAULT/$f" 2>/dev/null \
    | sed -e 's|^\[\[||' -e 's|\]\]$||' -e 's/|.*//' -e 's/#.*//' \
          -e 's/\\\{1,\}$//' -e 's|^ *||' -e 's| *$||' \
    | grep -v '^$' \
    | awk -v src="$f" '{ printf "%s\t%s\n", $0, src }' >> "$tmp/linked-by.txt" || true
done < "$tmp/notes.txt"
cut -f1 "$tmp/linked-by.txt" | LC_ALL=C sort -u > "$tmp/links.txt"

{
  cat "$tmp/all-files.txt"
  sed -e 's|\.md$||' "$tmp/all-files.txt"
  sed -e 's|.*/||' "$tmp/all-files.txt"
  sed -e 's|.*/||' -e 's|\.md$||' "$tmp/all-files.txt"
} | LC_ALL=C sort -u > "$tmp/index.txt"

# リンクの解決可否を判定する。Obsidian は [[target]] を
#   1) vault ルートからのパス  2) リンク元ノートからの相対パス
# のどちらでも解決するので、両方を試して、どちらでも解決できないものだけを
# 未解決として扱う。これを見ないと、同じフォルダ内を相対で指している
# 生きたリンクまで「リンク切れ」として誤検出する。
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
cut -f1 "$tmp/unresolved.txt" | LC_ALL=C sort -u > "$tmp/broken.txt"

if [ ! -s "$tmp/broken.txt" ]; then
  printf 'リンク切れはありません。\n'
  exit 0
fi

# ベース名 -> 相対パス（拡張子なし）の対応表
awk -F'/' '{ base=$NF; sub(/\.md$/,"",base); path=$0; sub(/\.md$/,"",path); printf "%s\t%s\n", base, path }' \
  "$tmp/notes.txt" > "$tmp/bybase.txt"

: > "$tmp/plan.txt"
: > "$tmp/unfixable.txt"

while IFS= read -r target; do
  base="${target##*/}"
  awk -F'\t' -v b="$base" '$1 == b { print $2 }' "$tmp/bybase.txt" > "$tmp/cand.txt"
  n="$(grep -c . "$tmp/cand.txt" || true)"
  if [ "$n" -eq 1 ]; then
    newtarget="$(cat "$tmp/cand.txt")"
    if [ "$newtarget" = "$target" ]; then
      continue
    fi
    awk -F'\t' -v t="$target" '$1 == t { print $2 }' "$tmp/unresolved.txt" | LC_ALL=C sort -u \
      | awk -v t="$target" -v nt="$newtarget" '{ printf "%s\t%s\t%s\n", $0, t, nt }' >> "$tmp/plan.txt"
  else
    printf '%s\t%s\n' "$target" "$n" >> "$tmp/unfixable.txt"
  fi
done < "$tmp/broken.txt"

printf 'vault: %s\n\n' "$VAULT"
printf '=== 直せるリンク（パスだけが古いもの） ===\n'
if [ ! -s "$tmp/plan.txt" ]; then
  printf 'なし\n'
else
  # 1 組のリンク先が同じファイル内に何十回も出てくることがあるので、
  # 組み合わせの数ではなく実際の出現数を数えて見せる（-i を付けないので書き込まない）。
  total=0
  while IFS="$(printf '\t')" read -r file target newtarget; do
    n="$(perl -CSDA -ne '
      BEGIN { $old = shift; $new = shift; $n = 0 }
      $n += s/\[\[\Q$old\E(?=[\]|#\\])/[[$new/g;
      END { print $n }
    ' "$target" "$newtarget" "$VAULT/$file")"
    printf '%s 箇所  %s\n  [[%s]]\n    -> [[%s]]\n' "$n" "$file" "$target" "$newtarget"
    total=$((total + n))
  done < "$tmp/plan.txt"
  printf '\n書き換え対象: %s 箇所（リンク先とファイルの組み合わせで %s 通り / %s ファイル）\n' \
    "$total" \
    "$(wc -l < "$tmp/plan.txt" | tr -d ' ')" \
    "$(cut -f1 "$tmp/plan.txt" | LC_ALL=C sort -u | wc -l | tr -d ' ')"
fi

printf '\n=== 直せないリンク（リンク先のノートが無い / 候補が複数） ===\n'
if [ ! -s "$tmp/unfixable.txt" ]; then
  printf 'なし\n'
else
  awk -F'\t' '{ if ($2 == 0) printf "[[%s]]  (ノートが存在しない)\n", $1; else printf "[[%s]]  (同名ノートが %s 件あり特定不能)\n", $1, $2 }' \
    "$tmp/unfixable.txt"
  printf '\n合計 %s 本。これらは自動では直しません。\n' "$(wc -l < "$tmp/unfixable.txt" | tr -d ' ')"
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
while IFS="$(printf '\t')" read -r file target newtarget; do
  # [[target]] / [[target|別名]] / [[target\|別名]] / [[target#見出し]] / ![[target]] の
  # リンク先部分だけを置き換える。区切り文字を先読みで確かめることで、
  # [[2026-09-07]] を直すときに [[2026-09-07_2]] まで巻き込まないようにする。
  #
  # -C の A が無いと @ARGV が UTF-8 デコードされず、バイト列のパターンで
  # デコード済みの本文を検索することになり、日本語のリンクが一致しない。
  n="$(perl -CSDA -i -pe '
    BEGIN { $old = shift; $new = shift; $n = 0 }
    $n += s/\[\[\Q$old\E(?=[\]|#\\])/[[$new/g;
    END { print STDERR $n }
  ' "$target" "$newtarget" "$VAULT/$file" 2>&1)"
  if [ "${n:-0}" -gt 0 ] 2>/dev/null; then
    printf '  %s 箇所  %s  [[%s]] -> [[%s]]\n' "$n" "$file" "$target" "$newtarget"
    changed=$((changed + n))
  else
    printf '  !! 置換されませんでした: %s  [[%s]]\n' "$file" "$target" >&2
    failed=$((failed + 1))
  fi
done < "$tmp/plan.txt"
printf '\n合計 %s 箇所を書き換えました。\n' "$changed"
if [ "$failed" -gt 0 ]; then
  printf '%s 件は置換できませんでした（上の !! 行）。\n' "$failed" >&2
  exit 1
fi
