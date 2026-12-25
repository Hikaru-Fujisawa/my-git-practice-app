# Obsidian vault 運用スクリプト

iCloud 上の Obsidian vault を Mac のターミナルから点検・バックアップするためのスクリプトです。

対象の vault（既定値）:

```
~/Library/Mobile Documents/iCloud~md~obsidian/Documents
```

このパスは macOS ローカル（iCloud Drive）にあるため、クラウド上の Claude Code セッションからは読めません。
スクリプトは**ご自身の Mac で実行する**前提です。

## 使い方

```bash
cd scripts/obsidian

./vault-stats.sh        # 棚卸し：ノート数・リンク切れ・孤立ノート・タグ
./vault-sync-check.sh   # iCloud 同期の点検：未ダウンロード・衝突ファイル
./vault-backup.sh       # 世代付きバックアップ
./vault-fix-links.sh    # リンク切れのうちパスだけが古いものを修正
./vault-unlink-broken.sh # リンク先が存在しないリンクを普通のテキストに戻す
```

vault が既定の場所にない場合は、引数か環境変数で渡します。

```bash
./vault-stats.sh "/path/to/vault"
export OBSIDIAN_VAULT="/path/to/vault"
```

## 各スクリプト

### vault-stats.sh — 棚卸し

| 出力 | 内容 |
| --- | --- |
| 1. 規模 | ノート数、添付数、総文字数、1ノート平均 |
| 2. 空ノート | 100 文字未満のノート（書きかけの放置を洗い出す） |
| 3. リンク切れ | 実体のない `[[wikilink]]` と、それを書いているノート |
| 4. 孤立ノート | どこからもリンクされていないノート |
| 5. タグ | 使用頻度の上位 20 |
| 6. 大きいノート | サイズ上位 10（分割候補） |

`[[note]]` と `[[folder/note]]` の両方の書き方、`[[target|別名]]`、`[[target#見出し]]`、
`![[埋め込み]]`、および表の中で使う `[[target\|別名]]`（縦棒をエスケープした形）を
同じリンクとして扱います。`.obsidian/` と `.trash/` は除外します。

タグ集計では、URL のフラグメント（`.../edit#gid=0`）と CSS の色コード（`#ff7a3c`）、
数字だけのもの（`#124`）はタグとして数えません。
`今日の分。#日報` のように日本語の句読点に続くタグは拾います。

### vault-sync-check.sh — iCloud 同期の点検

- **未ダウンロードのファイル**: iCloud が実体を落としていない `.xxx.icloud` プレースホルダ。
  この状態のままバックアップすると中身が空のまま保存されるので、先に解消します。
  `--download` を付けると `brctl download` で実体化を要求します。
- **同期衝突でできた重複**: `conflicted copy` や `〜 2.md`。
  中身を見比べる必要があるので、検出だけして自動削除はしません。
- **直近 24 時間の更新**と vault 全体のファイル数・サイズ。

```bash
./vault-sync-check.sh --download
```

### vault-backup.sh — 世代付きバックアップ

`~/ObsidianBackups/YYYYMMDD-HHMMSS/` に `rsync` でコピーし、`latest` を最新世代に向けます。
直前の世代とハードリンクを張る（`--link-dest`）ので、**2 回目以降は変更ぶんしか容量を使いません。**

| 環境変数 | 既定値 | 内容 |
| --- | --- | --- |
| `OBSIDIAN_BACKUP_DIR` | `~/ObsidianBackups` | 保存先ルート |
| `OBSIDIAN_KEEP` | `10` | 残す世代数（超えた古い世代は削除） |

除外するもの: `.DS_Store`、`.trash/`、`.obsidian/workspace*.json`（ウィンドウ配置の作業ファイル）。
`.obsidian/` の設定本体はバックアップします。

未ダウンロードのファイルがあると警告しますが、処理は続行します。
中身ごと残したい場合は先に `vault-sync-check.sh --download` を実行してください。

### vault-fix-links.sh — リンク切れの修正

ノートを別フォルダに移したあと、`[[古い/パス]]` のままになったリンクを正しいパスに直します。
**同じ名前のノートが vault 内にちょうど 1 つ見つかる場合だけ**書き換えます。
リンク先が存在しないものや、同名ノートが複数あって特定できないものは触らずに報告します。

```bash
./vault-fix-links.sh           # 変更案を表示するだけ（既定）
./vault-fix-links.sh --apply   # 実際に書き換える
```

`[[target]]`、`[[target|別名]]`、`[[target\|別名]]`、`[[target#見出し]]`、`![[target]]` の
どの書き方でも、リンク先の部分だけを置き換えます。
区切り文字を先読みで確かめるので、`[[2026-09-07]]` を直すときに
`[[2026-09-07_2]]` を巻き込むことはありません。

書き換える前に `vault-backup.sh` を実行してください。

### vault-unlink-broken.sh — 存在しないリンクをテキストに戻す

リンク先のノートが**どこにも存在しない**リンクを、普通のテキストに戻します。
Obsidian が画面に出している文字をそのまま残します。

| 元 | 変換後 |
| --- | --- |
| `[[X]]` | `X` |
| `[[X\|別名]]` | `別名` |
| `[[X\\\|別名]]`（表の中のエスケープ形） | `別名` |
| `[[X#見出し]]` | `X` |
| `![[X]]` | `X` |

```bash
./vault-unlink-broken.sh           # 変更案を表示するだけ（既定）
./vault-unlink-broken.sh --apply   # 実際に書き換える
```

同じ名前のノートが vault 内にある（＝パスが古いだけ）リンクは触りません。
それらは先に `vault-fix-links.sh` で直してください。
同名ノートが複数あって特定できないものも、人が選ぶべきなので触りません。

書き換える前に `vault-backup.sh` を実行してください。

### 定期実行

`launchd` で毎日まわす例（`~/Library/LaunchAgents/com.local.obsidian-backup.plist`）:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>              <string>com.local.obsidian-backup</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>/絶対パス/scripts/obsidian/vault-backup.sh</string>
  </array>
  <key>StartCalendarInterval</key>
  <dict><key>Hour</key><integer>3</integer><key>Minute</key><integer>0</integer></dict>
  <key>StandardOutPath</key>    <string>/tmp/obsidian-backup.log</string>
  <key>StandardErrorPath</key>  <string>/tmp/obsidian-backup.err</string>
</dict>
</plist>
```

```bash
launchctl load ~/Library/LaunchAgents/com.local.obsidian-backup.plist
```

初回実行時に、Obsidian vault を読むための「フルディスクアクセス」をターミナルに許可するか聞かれることがあります。

## 動作確認について

macOS 標準の bash 3.2 と BSD 系コマンドで動くように書いています
（空配列の展開、`sed` の BRE、ロケール依存の照合順序に対応済み）。
3 本とも擬似 vault で動作を確認済みですが、`brctl download` だけは macOS 実機でのみ動きます。
