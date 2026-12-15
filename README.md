# bob-spss-setup

IBM Bob のグローバル領域に、SPSS Modeler 用のツール一式を導入する PowerShell スクリプトです。ユーザー単位（管理者権限なし）で入ります。Git は**任意**です（スキルの管理にだけ使います）。MCP と strcodec は GitHub の zip で取得します。

## 入るもの

| 要素（`-Components`） | 入る場所 | 取得元 |
|---|---|---|
| `ibm-docs` | `%USERPROFILE%\.mcp-servers\ibm-docs-mcp` | [hkwd/ibm-docs-mcp](https://github.com/hkwd/ibm-docs-mcp) |
| `clemb` | `%USERPROFILE%\.mcp-servers\spss-clemb-mcp` | [hkwd/spss-clemb-mcp](https://github.com/hkwd/spss-clemb-mcp) |
| `strcodec` | `%USERPROFILE%\.bob\strcodec`、`%USERPROFILE%\.bob\skills\spss-str-decode`、`...\spss-str-rebuild` | [YokeSin/strcodec](https://github.com/YokeSin/strcodec) |
| `skill` | `%USERPROFILE%\.bob\skills\spss-stream-build\SKILL.md` | [hkwd/spss-stream-build](https://github.com/hkwd/spss-stream-build) |

MCP サーバーは `%USERPROFILE%\.bob\settings\mcp.json` に登録します。既存のエントリは保持し、書き換える前に `.bak-日時` を作ります。

## 前提条件

### 導入に必須（無いと止まる）

| 項目 | 要件 |
|---|---|
| OS | Windows 10/11 |
| PowerShell | 5.1 以上（Windows 標準） |
| Python | **3.12 以上**、**64bit**。python.org 版を推奨。PATH で `python` が動くこと。pip（`python -m pip`）も含む |
| VC++ ランタイム | 2015–2022（x64）。python.org 版の Python なら同梱。Microsoft Store 版や埋め込み版では、`ImportError: DLL load failed` になるので <https://aka.ms/vs/17/release/vc_redist.x64.exe> を入れる（管理者権限が必要） |
| ネットワーク | GitHub、PyPI、Playwright の CDN に届くこと（下の「到達先」）。届かない PC は、`-ZipDir` を使うオフライン導入 |

### 動かすのに必須

| 項目 | 要件 | 備考 |
|---|---|---|
| IBM Bob | IDE が入っていること | `%USERPROFILE%\.bob` が無ければ、スクリプトが作る |
| SPSS Modeler Client | 18.5 以上 | `clemb.exe` を使う。無い PC では導入は進むが、ストリームの処理ができない |

Node.js、管理者権限は不要です。Git は任意です（あれば、スキルを git で管理できます。下の「スキルの管理」）。

### ネットワーク到達先（`-Check` で確認）

| 到達先 | 用途 |
|---|---|
| `github.com`、`codeload.github.com` | リポジトリ zip |
| `raw.githubusercontent.com` | spss-stream-build の SKILL.md |
| `pypi.org`、`files.pythonhosted.org` | pip パッケージ |
| `cdn.playwright.dev` | ibm-docs 用の Chromium |
| `docs.ibm.com` ほか | ibm-docs の実行時アクセス |

## 導入

スクリプトを置いたフォルダで、PowerShell を開きます。

```powershell
# 0) ブラウザや zip でダウンロードした場合だけ: 「ダウンロードしたファイル」の印を外す
Unblock-File .\Install-BobSpssGlobal.ps1

# 1) 前提の確認だけ（何も変更しない）
.\Install-BobSpssGlobal.ps1 -Check

# 2) 導入
.\Install-BobSpssGlobal.ps1

# 3) Bob を再起動し、MCP パネルに ibm-docs と spss-clemb-mcp が出ることを確認
```

別のフォルダから実行する場合は、`.\` の代わりにスクリプトのパスを書きます（例: `& "$env:USERPROFILE\Downloads\Install-BobSpssGlobal.ps1" -Check`）。`Unblock-File` も同じパスにします。

### 「デジタル署名されていません」で止まったとき

次のエラーが出たら、ダウンロードしたファイルに「インターネット由来」の印が付いているためです。スクリプトの不具合ではありません。

```
ファイル ...\Install-BobSpssGlobal.ps1 はデジタル署名されていません。このスクリプトは現在のシステムでは実行できません。
```

実行ポリシーが `RemoteSigned`（Windows PowerShell の既定）のとき、ダウンロードした署名なしのスクリプトは実行できません。次のどちらかで、**そのファイルだけ**の印を外してください。

- `Unblock-File .\Install-BobSpssGlobal.ps1` を実行する
- ファイルを右クリック →「プロパティ」→ 全般タブ下部の「許可する」にチェックして OK

`git clone` で取得したファイルには、この印が付かないので、この手順は要りません。

実行ポリシーは `RemoteSigned` のままで足ります。`-ExecutionPolicy Bypass` や、実行ポリシーの全体変更はしないでください。

再実行すると更新になります。次のファイルは、利用者が編集したものとして**上書きしません**。

- `spss-clemb-mcp\config.json`
- `ibm-docs-mcp\config\products.yaml`
- `strcodec\config.json` と `python.path`

### オプション

| オプション | 内容 |
|---|---|
| `-Check` | 前提の確認だけ。変更なし。問題があれば終了コード 1 |
| `-Components ibm-docs,clemb,strcodec,skill` | 入れる要素を選ぶ。既定は全部 |
| `-ClembPath <path>` | `clemb.exe` の場所を直接指定 |
| `-ModelerVersion <ver>` | 使う Modeler のバージョン（例 `18.6`）。既定は入っている最新 |
| `-Upgrade` | 依存パッケージと pip を最新へ更新 |
| `-Audit` | 依存パッケージの既知の脆弱性を調べる。変更なし。あれば終了コード 1 |
| `-ZipDir <dir>` | 事前にダウンロードした zip を使う（オフライン導入） |
| `-SkillSource <file>` | ローカルの SKILL.md を使う |
| `-Ref <name>` | 取得するブランチまたはタグ。既定は `main` |
| `-SkipPip` / `-SkipPlaywright` | pip や Chromium の取得を省く |
| `-InstallHooks` | strcodec のフックを `%USERPROFILE%\.bob\settings.json` に追加（**実験的**） |

### スキル（spss-stream-build）の管理

スキルは、利用者がそれぞれ直して使うことを想定しています。**導入スクリプトは、すでにある SKILL.md を上書きしません。** 内容が GitHub の版と違っていても、同じです。

| 状況 | スクリプトの動き |
|---|---|
| SKILL.md が無い、Git あり | `git clone` で導入する（履歴付き） |
| SKILL.md が無い、Git なし | GitHub から SKILL.md を取得して置く |
| SKILL.md がある、Git あり、`.git` が無い | **そのまま残し**、そのフォルダにローカルの git を作って、今の内容を最初のコミット（baseline）にする |
| `.git` があってコミットがある | 何も触らない |
| SKILL.md がある、Git なし | そのまま残す。変更の履歴は残らない |

直した内容は、スキルのフォルダで、普通の git で管理できます。

```powershell
cd "$env:USERPROFILE\.bob\skills\spss-stream-build"
git add SKILL.md
git commit -m "直した内容"
```

ローカルの git には、`user.name` と `user.email` が未設定の場合に限り、そのフォルダ内だけの仮の値（`ユーザー名@localhost`）を入れます。グローバルの git 設定は変えません。

#### 最新版を取り込む

clone で入れた場合は、`git pull` です（直した内容と衝突したら、git の通常の手順で解消します）。

baseline から始めた場合は、履歴が上流とつながっていないので、`git merge` は使えません（SKILL.md が両方で「追加」扱いになり、毎回衝突します）。代わりに、3 者のファイルを突き合わせます。

```powershell
cd "$env:USERPROFILE\.bob\skills\spss-stream-build"
git remote add upstream https://github.com/hkwd/spss-stream-build.git   # 初回だけ
git fetch upstream

# 元（あなたが直す前の配布版）と、上流の最新を、ファイルに取り出す
cmd /c "git show <元のコミット>:SKILL.md > %TEMP%\base.md"
cmd /c "git show upstream/main:SKILL.md > %TEMP%\theirs.md"

# あなたの SKILL.md に、上流の更新を合わせる
git merge-file SKILL.md "$env:TEMP\base.md" "$env:TEMP\theirs.md"
```

**取り出しに `cmd /c` を使う理由:** Windows PowerShell 5.1 の `>` は、出力を UTF-16 で書きます。その `base.md` を `git merge-file` に渡すと、`Cannot merge binary files` で失敗します。`cmd /c` 経由なら、バイトがそのまま書かれます。PowerShell 7 では、`>` が UTF-8 で書くので、`cmd /c` は要りません。

#### 実行例

配布版（`a3529a3`）を自分で直した（末尾にメモを足した）場合の例です。

```powershell
PS> git log upstream/main --oneline
68aab6f Rename to spss-stream-build; broaden description to cover streams without models
a3529a3 Initial release

PS> cmd /c "git show a3529a3:SKILL.md > %TEMP%\base.md"
PS> cmd /c "git show upstream/main:SKILL.md > %TEMP%\theirs.md"
PS> git merge-file SKILL.md "$env:TEMP\base.md" "$env:TEMP\theirs.md"
PS> $LASTEXITCODE
0
PS> git diff --stat
 SKILL.md | 8 ++++----
 1 file changed, 4 insertions(+), 4 deletions(-)
```

終了コードが 0 なら、衝突なしで合わさっています。`git diff --stat` に出るのは、上流で変わった 8 行（スキル名と description の変更）だけで、自分で足したメモは、そのまま残っています。

衝突したときは、終了コードが正の数（衝突の数）になり、SKILL.md に `<<<<<<<`、`=======`、`>>>>>>>` が入ります。直したところを見比べて、手で解消してください。

- `<元のコミット>` は、あなたが直す前の配布版にあたる、上流のコミットです。`git log upstream/main --oneline` で探します。初めて取り込むときは、導入した時期に近いものを選びます。
- 終了コードが 0 なら、あなたの直した内容と上流の更新が、そのまま合わさります。正の数は衝突の数で、SKILL.md に `<<<<<<<`、`=======`、`>>>>>>>` が入るので、直したところを確認して手で解消してください。
- 取り込んだ内容は、`git add SKILL.md` と `git commit` で記録します。次回の「元」は、今回取り込んだ上流のコミットになります。
- 取り込む前に、`git commit` で今の内容を残しておくと、やり直せます。

`-SkillSource <file>` で、手元の SKILL.md を新規導入の元にすることもできます。

## SPSS Modeler のバージョンとパス

`clemb.exe` は `C:\Program Files\IBM\SPSS\Modeler\<バージョン>\bin\clemb.exe` にあり、バージョンごとにパスが違います。スクリプトは固定せず、次の順で決めます。

| 優先順 | 指定方法 | 例 |
|---|---|---|
| 1 | `-ClembPath` で直接指定 | `-ClembPath "D:\IBM\SPSS\Modeler\19.0\bin\clemb.exe"` |
| 2 | `-ModelerVersion` でフォルダ名を指定 | `-ModelerVersion 18.6` |
| 3 | 環境変数 `SPSS_MODELER_CLEMB_PATH` | |
| 4 | 入っている中で最新のクライアント | |

指定したバージョンが無ければ、入っているバージョンの一覧を出して止まります。

- フォルダがあっても `bin\clemb.exe` が無いバージョンがあります。`-Check` が一覧で示します。
- `config.json` が既にある PC では書き換えません。パスが存在しなければ警告します。
- 複数のバージョンが入っている PC では、最新が自動で選ばれます。古いバージョンで作ったストリームを使うなら、`-ModelerVersion` で明示してください。
- strcodec は 18.5 以上が対象です。
- ibm-docs の `products.yaml` の対象は、SPSS Modeler 19.0 のドキュメントです。別のバージョンを引くなら、`base_url` を編集します。

## 依存パッケージ

スクリプトが `pip` で自動的に入れます。手でのインストールは不要です。

| パッケージ | 使う側 | 用途 |
|---|---|---|
| mcp（2.x） | 両方の MCP | MCP SDK |
| requests、beautifulsoup4、lxml、pyyaml | ibm-docs | IBM Docs の取得と解析 |
| playwright | ibm-docs | ブラウザ自動操作 |

- Playwright の Chromium も、スクリプトが `%LOCALAPPDATA%\ms-playwright\` に取得します（約 700MB）。
- strcodec 本体は、Python の標準ライブラリだけで動きます。
- ビルドツールは不要です。全パッケージに、Windows 64bit 用のビルド済み wheel があります。
- 空き容量は、2GB 程度が目安です。

## 更新とセキュリティ

```powershell
.\Install-BobSpssGlobal.ps1 -Audit      # 既知の脆弱性を調べる（変更なし）
.\Install-BobSpssGlobal.ps1 -Upgrade    # 依存パッケージと pip を最新へ。MCP 本体の zip も取り直す
```

- `-Audit` は、使い捨ての仮想環境に `pip-audit` を入れて調べ、終了後に削除します。利用者の Python には何も追加しません。
- `-Audit` が見るのは Python パッケージだけです。Chromium、Windows、SPSS Modeler、VC++ 再頒布可能パッケージは対象外です。
- オフライン環境では `-Audit` も `-Upgrade` もできません。
- `mcp>=2.0.0` には上限がありません。更新後は、Bob を再起動して、MCP パネルに両方出ること、簡単な呼び出しが通ることを確認してください。
- MCP は標準入出力（stdio）で動き、ネットワークでは待ち受けません。spss-clemb-mcp は `clemb.exe` を呼ぶので、**信頼できない入力を AI に処理させない**運用が安全上の要です。

## GitHub に届かない PC（オフライン導入）

GitHub にアクセスできる PC で、次の名前で保存して持ち込み、`-ZipDir` で指定します。

| ファイル名 | URL |
|---|---|
| `ibm-docs-mcp.zip` | https://github.com/hkwd/ibm-docs-mcp/archive/refs/heads/main.zip |
| `spss-clemb-mcp.zip` | https://github.com/hkwd/spss-clemb-mcp/archive/refs/heads/main.zip |
| `strcodec.zip` | https://github.com/YokeSin/strcodec/archive/refs/heads/main.zip |
| `spss-stream-build.SKILL.md` | https://raw.githubusercontent.com/hkwd/spss-stream-build/main/SKILL.md |

ただし pip と Playwright には、ネットワークか社内の PyPI ミラーが別途必要です。

## 注意点

- **strcodec のフックは、グローバルで動く保証がありません。** 本家の設計はワークスペース単位で、フックのコマンドも相対パスです。そのため、`-InstallHooks` は既定では使いません。フックが無くても、スキルが絶対パスで `strcodec.cmd` を呼ぶので、decode と rebuild は使えます。失われるのは、`.str` を読む前の自動デコードとガードです。
- **strcodec は `AGENTS.md` を作りません。** 本家はワークスペース直下に作りますが、グローバル導入では対象外にしました。
- **設定ファイルが 2 つあります。** Bob 側には `mcp.json` と `mcp_settings.json` があります。このスクリプトは `mcp.json` だけを書きます。MCP パネルに出ない場合は、`mcp_settings.json` の存在と内容を確認してください。
- **`cwd` は PC ごとに違います。** ユーザー名入りの絶対パスなので、設定ファイルを他の PC にコピーせず、各 PC でスクリプトを実行してください。
- 新しい PC での `pip install` と `playwright install chromium` の実走、社内プロキシ越しの動作は、未確認です。

## 動作確認

Windows PowerShell 5.1、Python 3.14、SPSS Modeler 19.0 の環境で確認しています。分離したダミーのユーザーフォルダに導入でき、2 回目の実行で重複しない（冪等）ことも確認済みです。
