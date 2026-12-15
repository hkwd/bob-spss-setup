# bob-spss-setup

IBM Bob のグローバル領域に、SPSS Modeler 用のツール一式を導入する PowerShell スクリプトです。ユーザー単位（管理者権限なし）で入り、**Git は不要**です。ソースは GitHub の zip で取得します。

## 入るもの

| 要素（`-Components`） | 入る場所 | 取得元 |
|---|---|---|
| `ibm-docs` | `%USERPROFILE%\.mcp-servers\ibm-docs-mcp` | [hkwd/ibm-docs-mcp](https://github.com/hkwd/ibm-docs-mcp) |
| `clemb` | `%USERPROFILE%\.mcp-servers\spss-clemb-mcp` | [hkwd/spss-clemb-mcp](https://github.com/hkwd/spss-clemb-mcp) |
| `strcodec` | `%USERPROFILE%\.bob\strcodec`、`%USERPROFILE%\.bob\skills\spss-str-decode`、`...\spss-str-rebuild` | [YokeSin/strcodec](https://github.com/YokeSin/strcodec) |
| `skill` | `%USERPROFILE%\.bob\skills\spss-stream-build\SKILL.md` | [hkwd/spss-stream-build](https://github.com/hkwd/spss-stream-build) |

MCP サーバーは `%USERPROFILE%\.bob\settings\mcp.json` に登録します。既存のエントリは保持し、書き換える前に `.bak-日時` を作ります。

## 前提条件

### 必須

| 項目 | 要件 | 備考 |
|---|---|---|
| OS | Windows 10/11 | strcodec が `.cmd` ランチャーと Windows 版の `clemb.exe` を使う |
| PowerShell | 5.1 以上（Windows 標準） | |
| Python | **3.12 以上**（ibm-docs を入れる場合）。それ以外は 3.10 以上。**64bit 必須** | python.org 版を推奨。PATH で `python` が動くこと |
| VC++ ランタイム | 2015–2022（x64） | python.org 版の Python なら同梱 |
| pip | `python -m pip` が動くこと | MCP の依存パッケージの導入に使う |
| Bob | IBM Bob IDE | `%USERPROFILE%\.bob` が無ければスクリプトが作る |
| ネットワーク | 下の「到達先」 | 社内プロキシ環境では要確認 |

### 実行に必要（導入は進むが、無いと動かない）

| 項目 | 要件 | 備考 |
|---|---|---|
| SPSS Modeler Client | 18.5 以上 | `clemb.exe` を使う。無い PC では、ストリームの処理ができない |
| Modeler Server | 任意 | 使う場合は `spss-clemb-mcp\config.json` に接続情報を手で記入する |

Git、Node.js、uv、管理者権限は不要です。

### ネットワーク到達先（`-Check` で確認）

| 到達先 | 用途 |
|---|---|
| `github.com`、`codeload.github.com` | リポジトリ zip |
| `raw.githubusercontent.com` | spss-stream-build の SKILL.md |
| `pypi.org`、`files.pythonhosted.org` | pip パッケージ |
| `cdn.playwright.dev` | ibm-docs 用の Chromium（約 150MB） |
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

### spss-stream-build を git で管理している場合

`%USERPROFILE%\.bob\skills\spss-stream-build` に `.git` があれば、スクリプトは SKILL.md に触りません。更新は、そのフォルダで `git pull` します。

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

`pip install -e .` が自動で入れます。手でのインストールは不要です。

| パッケージ | 使う側 | 用途 |
|---|---|---|
| mcp 2.0.0 以上 | 両方の MCP | MCP SDK |
| requests、beautifulsoup4、lxml | ibm-docs | HTML の取得と解析 |
| playwright | ibm-docs | ブラウザ自動操作（動的ページ用） |
| pyyaml | ibm-docs | `products.yaml` の読み込み |

- strcodec 本体は、Python 標準ライブラリだけで動きます。
- Windows では、mcp が pywin32 を連れてきます。
- Python 3.10〜3.14 の win_amd64 用ビルド済み wheel が、全パッケージにあります。Visual Studio や C コンパイラは不要です。
- **32bit の Python は使えません。** スクリプトが 64bit を確認し、32bit なら止めます。
- VC++ 再頒布可能パッケージが無い PC（Microsoft Store 版や埋め込み版の Python など）では、`ImportError: DLL load failed` になります。<https://aka.ms/vs/17/release/vc_redist.x64.exe> を入れてください（管理者権限が必要）。
- Playwright の Chromium は、`%LOCALAPPDATA%\ms-playwright\` に取得します（約 700MB。管理者権限は不要）。Python パッケージと合わせて、空き 2GB 程度が目安です。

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
