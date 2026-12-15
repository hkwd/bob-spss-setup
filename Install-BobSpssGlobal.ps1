<#
.SYNOPSIS
  Install the SPSS Modeler toolset into IBM Bob's GLOBAL scope (%USERPROFILE%\.bob). Git is optional.

.DESCRIPTION
  Components (all installed per-user; no admin rights needed):
    ibm-docs  : ibm-docs MCP     (github.com/hkwd/ibm-docs-mcp)    -> %USERPROFILE%\.mcp-servers\ibm-docs-mcp
    clemb     : spss-clemb MCP   (github.com/hkwd/spss-clemb-mcp)  -> %USERPROFILE%\.mcp-servers\spss-clemb-mcp
    strcodec  : strcodec + skills spss-str-decode / spss-str-rebuild -> %USERPROFILE%\.bob\strcodec, \.bob\skills
    skill     : spss-stream-build skill                              -> %USERPROFILE%\.bob\skills\spss-stream-build
  MCP servers are registered in %USERPROFILE%\.bob\settings\mcp.json (other entries are preserved, backup is made).
  MCP servers and strcodec are downloaded as GitHub zip archives. Re-running updates them (idempotent).
  The spss-stream-build skill is meant to be edited by each user: an existing SKILL.md is never overwritten.
  If git is installed, the skill is cloned on first install, and an existing SKILL.md is put under local git.

.EXAMPLE
  .\Install-BobSpssGlobal.ps1 -Check                      # prerequisite check only, changes nothing
  .\Install-BobSpssGlobal.ps1                             # install everything
  .\Install-BobSpssGlobal.ps1 -Components strcodec,skill  # only some components
  .\Install-BobSpssGlobal.ps1 -ZipDir D:\offline          # use pre-downloaded zips (see README)
  .\Install-BobSpssGlobal.ps1 -SkillSource .\SKILL.md     # use a local spss-stream-build SKILL.md
#>
[CmdletBinding()]
param(
    [ValidateSet('ibm-docs', 'clemb', 'strcodec', 'skill')]
    [string[]]$Components = @('ibm-docs', 'clemb', 'strcodec', 'skill'),
    [switch]$Check,
    [string]$ClembPath,
    [string]$ModelerVersion,
    [switch]$Upgrade,
    [switch]$Audit,
    [string]$ZipDir,
    [string]$SkillSource,
    [string]$Ref = 'main',
    [switch]$InstallHooks,
    [switch]$SkipPip,
    [switch]$SkipPlaywright
)

$ErrorActionPreference = 'Stop'
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$Stamp     = Get-Date -Format 'yyyyMMdd-HHmmss'
$UserHome  = $env:USERPROFILE
$BobHome   = Join-Path $UserHome '.bob'
$McpRoot   = Join-Path $UserHome '.mcp-servers'
$McpJson   = Join-Path $BobHome 'settings\mcp.json'
$Work      = Join-Path $env:TEMP ('bob-spss-setup-' + $Stamp)
$Results   = New-Object System.Collections.ArrayList
$script:Py = $null

try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
try { [Net.WebRequest]::DefaultWebProxy.Credentials = [Net.CredentialCache]::DefaultCredentials } catch {}

# ----------------------------------------------------------------- helpers
function Step([string]$m) { Write-Host ''; Write-Host ">> $m" -ForegroundColor Cyan }
function Say([string]$m, [string]$c = 'Gray') { Write-Host $m -ForegroundColor $c }
function Add-Result([string]$Item, [string]$Status, [string]$Detail) {
    [void]$Results.Add([pscustomobject]@{ Item = $Item; Status = $Status; Detail = $Detail })
    $col = switch ($Status) { 'OK' { 'Green' } 'WARN' { 'Yellow' } 'FAIL' { 'Red' } default { 'Gray' } }
    Write-Host ("  [{0,-4}] {1}: {2}" -f $Status, $Item, $Detail) -ForegroundColor $col
}
function ReadText([string]$p) { [System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8) }
function WriteText([string]$p, [string]$t) {
    $d = Split-Path -Parent $p
    if ($d -and -not (Test-Path $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
    [System.IO.File]::WriteAllText($p, $t, $Utf8NoBom)
}
function Backup-File([string]$p) { if (Test-Path $p) { Copy-Item -LiteralPath $p -Destination "$p.bak-$Stamp" -Force; Say "  backup: $p.bak-$Stamp" } }

# Run a native command. -Quiet captures output; otherwise output is streamed to the console.
function Invoke-Native([string]$Exe, [string[]]$Arguments, [switch]$Quiet) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try {
        if ($Quiet) {
            # "$_" turns stderr ErrorRecords into plain text (PS 5.1 would otherwise print NativeCommandError noise)
            $out = & $Exe @Arguments 2>&1 | ForEach-Object { "$_" } | Out-String
            return [pscustomobject]@{ Code = $LASTEXITCODE; Out = $out.Trim() }
        }
        & $Exe @Arguments 2>&1 | ForEach-Object { "$_" } | Out-Host
        return [pscustomobject]@{ Code = $LASTEXITCODE; Out = '' }
    } finally { $ErrorActionPreference = $old }
}

function Test-Url([string]$Url) {
    try { $null = Invoke-WebRequest -Uri $Url -Method Head -UseBasicParsing -TimeoutSec 10; return $true }
    catch { if ($_.Exception.Response) { return $true } else { return $false } }   # an HTTP error status still proves reachability
}

function Get-PythonInfo {
    $cmd = Get-Command python -ErrorAction SilentlyContinue
    if (-not $cmd) { return $null }
    # no double quotes inside the -c code: Windows PowerShell 5.1 strips them from native-command arguments
    $r = Invoke-Native 'python' @('-c', 'import sys,struct;print(sys.version.split()[0]);print(sys.executable);print(struct.calcsize(chr(80))*8)') -Quiet
    $v = $null
    $lines = @($r.Out -split "\r?\n")
    if ($r.Code -eq 0 -and $lines.Count -ge 3 -and [version]::TryParse($lines[0], [ref]$v)) {
        return [pscustomobject]@{ Ok = $true; Version = $v; Path = $lines[1]; Bits = [int]$lines[2]; Source = $cmd.Source }
    }
    return [pscustomobject]@{ Ok = $false; Version = $null; Path = $cmd.Source; Source = $cmd.Source }
}

# Every Modeler client that has a clemb.exe, newest first. Folder names are the product version (18.4, 19.0 ...).
function Get-ClembCandidates {
    $roots = @($env:ProgramW6432, $env:ProgramFiles, ${env:ProgramFiles(x86)}) | Where-Object { $_ } | Select-Object -Unique
    $list = @()
    foreach ($r in $roots) {
        $base = Join-Path $r 'IBM\SPSS\Modeler'
        if (-not (Test-Path $base)) { continue }
        foreach ($d in Get-ChildItem $base -Directory) {
            $exe = Join-Path $d.FullName 'bin\clemb.exe'
            if (-not (Test-Path $exe)) { continue }
            $v = $null; if (-not [version]::TryParse($d.Name, [ref]$v)) { $v = [version]'0.0' }
            $list += [pscustomobject]@{ Name = $d.Name; Version = $v; Path = $exe }
        }
    }
    return @($list | Sort-Object Version -Descending)
}

# Resolution order: -ClembPath > -ModelerVersion > env SPSS_MODELER_CLEMB_PATH > newest installed client.
function Find-Clemb {
    if ($ClembPath) { return $ClembPath }
    # @() is required: a function that returns a single object hands back the object itself (no .Count / [0] in PS 5.1)
    $all = @(Get-ClembCandidates)
    if ($ModelerVersion) {
        $hit = $all | Where-Object { $_.Name -eq $ModelerVersion } | Select-Object -First 1
        if ($hit) { return $hit.Path }
        return $null
    }
    if ($env:SPSS_MODELER_CLEMB_PATH -and (Test-Path $env:SPSS_MODELER_CLEMB_PATH)) { return $env:SPSS_MODELER_CLEMB_PATH }
    if ($all.Count) { return $all[0].Path }
    return $null
}

# ----------------------------------------------------------------- prerequisites
function Test-Prereq {
    Step 'Prerequisites'
    Add-Result 'OS' 'INFO' ([System.Environment]::OSVersion.VersionString)
    $psv = $PSVersionTable.PSVersion
    if ($psv.Major -ge 5) { Add-Result 'PowerShell' 'OK' "$psv (5.1+ required)" } else { Add-Result 'PowerShell' 'FAIL' "$psv - 5.1 or later required" }

    $py = Get-PythonInfo
    $script:Py = $py
    if (-not $py) { Add-Result 'Python' 'FAIL' "'python' not found on PATH (3.12+ required for ibm-docs, 3.10+ for the others)" }
    elseif (-not $py.Ok) { Add-Result 'Python' 'FAIL' "'python' on PATH does not run ($($py.Source)) - Microsoft Store stub? Install real Python from python.org" }
    else {
        $need = if ($Components -contains 'ibm-docs') { [version]'3.12' } else { [version]'3.10' }
        if ($py.Version -ge $need) { Add-Result 'Python' 'OK' "$($py.Version) at $($py.Path) (need >= $need)" }
        else { Add-Result 'Python' 'FAIL' "$($py.Version) is too old (need >= $need for the selected components)" }
        if ($py.Bits -eq 64) { Add-Result 'Python bitness' 'OK' '64-bit' } else { Add-Result 'Python bitness' 'FAIL' "$($py.Bits)-bit Python. 64-bit is required (wheels were verified for win_amd64 / win_arm64 only)" }
        # Microsoft Visual C++ runtime. python.org Python ships vcruntime140*.dll in its own folder, so a separate
        # redistributable is normally not needed; check both places and warn only when neither has them.
        $pyDir = Split-Path -Parent $py.Path
        $sys32 = Join-Path $env:SystemRoot 'System32'
        $vc = @()
        foreach ($d in @('vcruntime140.dll', 'vcruntime140_1.dll')) {
            if ((Test-Path (Join-Path $pyDir $d)) -or (Test-Path (Join-Path $sys32 $d))) { $vc += $d }
        }
        if ($vc.Count -eq 2) { Add-Result 'VC++ runtime (vcruntime140, vcruntime140_1)' 'OK' 'found (Python folder or System32)' }
        else { Add-Result 'VC++ runtime (vcruntime140, vcruntime140_1)' 'WARN' 'not found. Install "Microsoft Visual C++ 2015-2022 Redistributable (x64)": https://aka.ms/vs/17/release/vc_redist.x64.exe (needs admin rights)' }
        if (Test-Path (Join-Path $sys32 'msvcp140.dll')) { Add-Result 'VC++ runtime msvcp140.dll' 'INFO' 'present (optional; only pywin32 Outlook/MAPI modules use it)' }
        if ($py.Path -match 'WindowsApps') { Add-Result 'Python' 'WARN' 'Microsoft Store Python detected; python.org installer is more reliable for MCP servers' }
        $pip = Invoke-Native 'python' @('-m', 'pip', '--version') -Quiet
        if ($pip.Code -eq 0) { Add-Result 'pip' 'OK' ($pip.Out -split "\r?\n")[0] } else { Add-Result 'pip' 'FAIL' "python -m pip is not available" }
    }

    $build = [System.Environment]::OSVersion.Version
    if ($build.Major -ge 10) { Add-Result 'Windows / Universal CRT' 'OK' "Windows $($build.Major).$($build.Build): UCRT is built in" }
    else { Add-Result 'Windows / Universal CRT' 'FAIL' 'Windows 10 or later required (UCRT is built in from Windows 10)' }

    # Disk: ~210 MB Python packages + ~710 MB Playwright browsers (chromium + headless shell + ffmpeg) + temp zips
    try {
        $drv = New-Object System.IO.DriveInfo ((Split-Path -Qualifier $UserHome).TrimEnd(':'))
        $freeGb = [math]::Round($drv.AvailableFreeSpace / 1GB, 1)
        $needGb = if ($Components -contains 'ibm-docs' -and -not $SkipPlaywright) { 2.0 } else { 0.5 }
        if ($freeGb -ge $needGb) { Add-Result 'Disk free' 'OK' "$freeGb GB free on $($drv.Name) (need about $needGb GB)" }
        else { Add-Result 'Disk free' 'WARN' "$freeGb GB free on $($drv.Name); about $needGb GB recommended" }
    } catch { }

    $git = Get-Command git -ErrorAction SilentlyContinue
    if ($git) { Add-Result 'Git' 'INFO' 'present: used only for the spss-stream-build skill (clone / track your edits)' } else { Add-Result 'Git' 'INFO' 'not installed - optional (the skill is then installed as a plain file)' }

    $all = @(Get-ClembCandidates)
    foreach ($c in $all) {
        $tag = if ($c.Version -ge [version]'18.5') { 'supported by strcodec (18.5+)' } else { 'older than 18.5: strcodec not supported' }
        Add-Result "Modeler client $($c.Name)" 'INFO' "$($c.Path)  [$tag]"
    }
    $clemb = Find-Clemb
    if ($clemb -and (Test-Path $clemb)) {
        $src = if ($ClembPath) { '-ClembPath' } elseif ($ModelerVersion) { "-ModelerVersion $ModelerVersion" } elseif ($env:SPSS_MODELER_CLEMB_PATH -and $clemb -eq $env:SPSS_MODELER_CLEMB_PATH) { 'env SPSS_MODELER_CLEMB_PATH' } else { 'newest installed' }
        Add-Result 'SPSS Modeler (clemb.exe) to use' 'OK' "$clemb  ($src)"
    } elseif ($ClembPath -or $ModelerVersion) {
        Add-Result 'SPSS Modeler (clemb.exe) to use' 'FAIL' "the path/version you specified was not found (-ClembPath / -ModelerVersion). Installed: $((($all | ForEach-Object Name) -join ', '))"
    } else { Add-Result 'SPSS Modeler (clemb.exe) to use' 'WARN' 'no clemb.exe found under Program Files\IBM\SPSS\Modeler\<version>\bin. Install SPSS Modeler Client 18.5+ (19.0 verified), or pass -ClembPath. Setup continues, but clemb/strcodec cannot run streams until then' }

    if ($ZipDir) { Add-Result 'Network' 'INFO' "-ZipDir given: only PyPI$(if ($Components -contains 'ibm-docs') { ' and Playwright CDN' }) are still needed" }
    else {
        $urls = @('https://github.com', 'https://codeload.github.com', 'https://raw.githubusercontent.com')
        foreach ($u in $urls) { if (Test-Url $u) { Add-Result "Network $u" 'OK' 'reachable' } else { Add-Result "Network $u" 'FAIL' 'unreachable (proxy/firewall?). Use -ZipDir with pre-downloaded zips' } }
    }
    if (-not $SkipPip) {
        foreach ($u in @('https://pypi.org', 'https://files.pythonhosted.org')) { if (Test-Url $u) { Add-Result "Network $u" 'OK' 'reachable' } else { Add-Result "Network $u" 'FAIL' 'unreachable. pip needs it (or a configured internal index)' } }
    }
    if (($Components -contains 'ibm-docs') -and -not $SkipPlaywright) {
        if (Test-Url 'https://cdn.playwright.dev') { Add-Result 'Network cdn.playwright.dev' 'OK' 'reachable' } else { Add-Result 'Network cdn.playwright.dev' 'WARN' 'unreachable. Chromium download for ibm-docs will fail' }
    }

    Add-Result 'Bob home' 'INFO' $(if (Test-Path $BobHome) { "$BobHome exists" } else { "$BobHome will be created (start Bob once first if possible)" })
    foreach ($c in @(
        @('ibm-docs', (Join-Path $McpRoot 'ibm-docs-mcp')), @('clemb', (Join-Path $McpRoot 'spss-clemb-mcp')),
        @('strcodec', (Join-Path $BobHome 'strcodec')), @('skill', (Join-Path $BobHome 'skills\spss-stream-build')))) {
        Add-Result "Installed now: $($c[0])" 'INFO' $(if (Test-Path $c[1]) { 'yes' } else { 'no' })
    }
}

# ----------------------------------------------------------------- download / copy
function Get-RepoDir([string]$Owner, [string]$Repo) {
    New-Item -ItemType Directory -Force -Path $Work | Out-Null
    $zip = $null
    if ($ZipDir) {
        $c = Join-Path $ZipDir "$Repo.zip"
        if (Test-Path $c) { $zip = $c; Say "  using local zip: $c" }
    }
    if (-not $zip) {
        $zip = Join-Path $Work "$Repo.zip"
        $url = "https://github.com/$Owner/$Repo/archive/refs/heads/$Ref.zip"
        Say "  downloading $url"
        Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
    }
    $dest = Join-Path $Work $Repo
    Expand-Archive -Path $zip -DestinationPath $dest -Force
    $inner = Get-ChildItem $dest -Directory | Select-Object -First 1
    if (-not $inner) { throw "archive is empty: $zip" }
    return $inner.FullName
}

function Copy-Tree([string]$From, [string]$To, [string[]]$KeepIfExists = @()) {
    New-Item -ItemType Directory -Force -Path $To | Out-Null
    $base = (Resolve-Path -LiteralPath $From).Path.TrimEnd('\')
    Get-ChildItem -LiteralPath $base -Recurse -Force | ForEach-Object {
        $rel = $_.FullName.Substring($base.Length).TrimStart('\')
        if ($rel -match '(^|\\)(__pycache__|\.git)(\\|$)' -or $_.Extension -eq '.pyc') { return }
        $dst = Join-Path $To $rel
        if ($_.PSIsContainer) { New-Item -ItemType Directory -Force -Path $dst | Out-Null }
        elseif (($KeepIfExists -contains $rel) -and (Test-Path $dst)) { return }   # keep user-edited file
        else { Copy-Item -LiteralPath $_.FullName -Destination $dst -Force }
    }
}

# ----------------------------------------------------------------- mcp.json
function Set-McpServer([string]$Name, [string]$Cwd, [string[]]$ServerArgs) {
    if (-not (Test-Path $McpJson)) { WriteText $McpJson '{"mcpServers":{}}' }
    $raw = ReadText $McpJson
    if ([string]::IsNullOrWhiteSpace($raw)) { $raw = '{"mcpServers":{}}' }
    try { $cfg = $raw | ConvertFrom-Json } catch { throw "$McpJson is not valid JSON; fix it first" }
    if (-not $cfg.PSObject.Properties['mcpServers'] -or $null -eq $cfg.mcpServers) {
        $cfg | Add-Member -NotePropertyName mcpServers -NotePropertyValue ([pscustomobject]@{}) -Force
    }
    $cur = $cfg.mcpServers.PSObject.Properties[$Name]
    if ($cur) {
        $e = $cur.Value
        if ($e.command -eq 'python' -and $e.cwd -eq $Cwd -and (@($e.args) -join ' ') -eq ($ServerArgs -join ' ')) { return 'already registered' }
        Backup-File $McpJson
        $e | Add-Member -NotePropertyName command -NotePropertyValue 'python' -Force   # keeps other fields (disabledTools etc.)
        $e | Add-Member -NotePropertyName args    -NotePropertyValue $ServerArgs -Force
        $e | Add-Member -NotePropertyName cwd     -NotePropertyValue $Cwd -Force
        $how = 'updated'
    } else {
        Backup-File $McpJson
        $entry = [pscustomobject]@{ command = 'python'; args = $ServerArgs; cwd = $Cwd }
        $cfg.mcpServers | Add-Member -NotePropertyName $Name -NotePropertyValue $entry
        $how = 'added'
    }
    WriteText $McpJson (($cfg | ConvertTo-Json -Depth 10) + "`n")
    return $how
}

# ----------------------------------------------------------------- components
function Assert-PythonReady([version]$Min) {
    if (-not $script:Py -or -not $script:Py.Ok) { throw "usable 'python' not found on PATH" }
    if ($script:Py.Version -lt $Min) { throw "Python $($script:Py.Version) < required $Min" }
}

function Install-McpServer([string]$Key, [string]$Owner, [string]$Repo, [string]$Module, [version]$MinPy, [string[]]$KeepFiles) {
    Assert-PythonReady $MinPy
    $dir = Join-Path $McpRoot $Repo
    Step "$Key  ->  $dir"
    if (Test-Path (Join-Path $dir '.git')) {
        Say '  existing git clone detected: files left as-is (update with "git pull")' Yellow
    } else {
        $src = Get-RepoDir $Owner $Repo
        Copy-Tree $src $dir $KeepFiles
    }
    if (-not $SkipPip) {
        Push-Location $dir
        try {
            # Must stay editable (-e): ibm-docs' pyproject lists packages=["ibm_docs"] only, so a normal install
            # drops the ibm_docs.i18n subpackage and the server fails with "No module named 'ibm_docs.i18n'".
            $pipArgs = @('-m', 'pip', 'install', '-e', '.', '--disable-pip-version-check')
            # -Upgrade: also move already-installed dependencies (and their dependencies) to the newest releases.
            if ($Upgrade) { $pipArgs += @('--upgrade', '--upgrade-strategy', 'eager') }
            $r = Invoke-Native 'python' $pipArgs
            if ($r.Code -ne 0) { throw "pip install -e . failed (exit $($r.Code))" }
        } finally { Pop-Location }
    }
    return $dir
}

function Install-IbmDocs {
    $dir = Install-McpServer 'ibm-docs' 'hkwd' 'ibm-docs-mcp' 'ibm_docs.server' ([version]'3.12') @('config\products.yaml')
    if (-not $SkipPlaywright -and -not $SkipPip) {
        Step 'Playwright Chromium (for ibm-docs)'
        $r = Invoke-Native 'python' @('-m', 'playwright', 'install', 'chromium')
        if ($r.Code -ne 0) { Add-Result 'ibm-docs: Chromium' 'WARN' 'playwright install chromium failed; see README (offline notes)' }
    }
    $how = Set-McpServer 'ibm-docs' $dir @('-m', 'ibm_docs.server')
    Add-Result 'ibm-docs MCP' 'OK' "installed at $dir; mcp.json: $how"
}

function Install-Clemb {
    $dir = Install-McpServer 'spss-clemb-mcp' 'hkwd' 'spss-clemb-mcp' 'spss_clemb_mcp.server' ([version]'3.10') @('config.json')
    $cfgPath = Join-Path $dir 'config.json'
    if (-not (Test-Path $cfgPath)) {
        $clemb = Find-Clemb
        if (-not $clemb) { $clemb = 'C:\Program Files\IBM\SPSS\Modeler\19.0\bin\clemb.exe' }
        $ex = Join-Path $dir 'config.example.json'
        $cfg = if (Test-Path $ex) { (ReadText $ex) | ConvertFrom-Json } else { [pscustomobject]@{} }
        $cfg | Add-Member -NotePropertyName clemb_path -NotePropertyValue $clemb -Force
        WriteText $cfgPath (($cfg | ConvertTo-Json -Depth 5) + "`n")
        Say "  created config.json (clemb_path = $clemb)"
    } else {
        Say '  config.json already exists (kept)'
        try {
            $cp = ((ReadText $cfgPath) | ConvertFrom-Json).clemb_path
            if ($cp -and -not (Test-Path ($cp -replace '\\\\', '\'))) { Add-Result 'spss-clemb config.json' 'WARN' "clemb_path does not exist on this PC: $cp  (edit $cfgPath or set SPSS_MODELER_CLEMB_PATH)" }
            elseif ($cp) { Say "  clemb_path = $cp" }
        } catch { }
    }
    $how = Set-McpServer 'spss-clemb-mcp' $dir @('-m', 'spss_clemb_mcp.server')
    Add-Result 'spss-clemb MCP' 'OK' "installed at $dir; mcp.json: $how"
}

function Convert-SkillPaths([string]$File) {
    # Upstream skills assume a workspace-relative ".bob\strcodec"; rewrite to this machine's global location.
    # One single regex pass, so already-rewritten text is never rewritten again.
    $tool = Join-Path $BobHome 'strcodec'
    $eval = [System.Text.RegularExpressions.MatchEvaluator] {
        param($m)
        $sep  = $m.Groups[1].Value
        $path = $tool.Replace('\', $sep) + $sep + $m.Groups[2].Value
        if ($m.Groups[2].Success -and $m.Groups[2].Value -and $path -match '\s') { return '"' + $path + '"' }
        return $path
    }
    $t = ReadText $File
    $t = $t.Replace('../_shared/strcodec-reference.md', '.bob/strcodec/strcodec-reference.md')
    $t = [regex]::Replace($t, '\.bob([\\/])strcodec\1(strcodec\.(?:cmd|py)|)', $eval)
    WriteText $File $t
}

function Install-Strcodec {
    Step "strcodec  ->  $BobHome\strcodec"
    $src = Get-RepoDir 'YokeSin' 'strcodec'
    $toolSrc = Join-Path $src '.bob\strcodec'
    $toolDst = Join-Path $BobHome 'strcodec'
    $oldCfg = $null
    $cf = Join-Path $toolDst 'config.json'
    if (Test-Path $cf) { try { $oldCfg = (ReadText $cf) | ConvertFrom-Json } catch {} }
    Copy-Tree $toolSrc $toolDst @('python.path')
    if ($oldCfg) {   # keep the user's settings, always take the new tool_version
        $new = (ReadText $cf) | ConvertFrom-Json
        foreach ($p in $oldCfg.PSObject.Properties) {
            if ($p.Name -eq 'tool_version') { continue }
            $new | Add-Member -NotePropertyName $p.Name -NotePropertyValue $p.Value -Force
        }
        WriteText $cf (($new | ConvertTo-Json -Depth 10) + "`n")
    }
    $ver = ((ReadText $cf) | ConvertFrom-Json).tool_version
    foreach ($s in @('spss-str-decode', 'spss-str-rebuild')) {
        $from = Join-Path $src ".bob\skills\$s"
        if (-not (Test-Path $from)) { Add-Result "skill $s" 'WARN' 'missing in source archive'; continue }
        $to = Join-Path $BobHome "skills\$s"
        Copy-Tree $from $to
        Convert-SkillPaths (Join-Path $to 'SKILL.md')
    }
    Add-Result 'strcodec' 'OK' "tool_version $ver; skills spss-str-decode / spss-str-rebuild installed with absolute paths"
    if ($InstallHooks) { Install-Hooks }
}

function Install-Hooks {
    # EXPERIMENTAL / opt-in: whether Bob reads hooks from the global settings.json is not confirmed.
    $target = Join-Path $BobHome 'settings.json'
    $cmd = Join-Path $BobHome 'strcodec\strcodec.cmd'
    if ($cmd -match '\s') { $cmd = '"' + $cmd + '"' }
    $c = $cmd.Replace('\', '\\').Replace('"', '\"')
    $ours = @"
{ "hooks": {
  "SessionStart":    [ { "hooks": [ { "type": "command", "command": "$c hook session-start", "timeout": 60 } ] } ],
  "UserPromptSubmit":[ { "hooks": [ { "type": "command", "command": "$c hook prompt", "timeout": 300 } ] } ],
  "PreToolUse": [
    { "matcher": "^read_file$",       "hooks": [ { "type": "command", "command": "$c hook guard-read",  "timeout": 10 } ] },
    { "matcher": "^execute_command$", "hooks": [ { "type": "command", "command": "$c hook guard-clemb", "timeout": 10 } ] } ] } }
"@ | ConvertFrom-Json
    $cur = if (Test-Path $target) { (ReadText $target) | ConvertFrom-Json } else { [pscustomobject]@{} }
    if (-not $cur.PSObject.Properties['hooks']) { $cur | Add-Member -NotePropertyName hooks -NotePropertyValue ([pscustomobject]@{}) }
    $added = @()
    foreach ($ev in $ours.hooks.PSObject.Properties) {
        $existing = @(); if ($cur.hooks.PSObject.Properties[$ev.Name]) { $existing = @($cur.hooks.($ev.Name)) }
        $present = @()
        foreach ($en in $existing) { foreach ($h in @($en.hooks)) { if ("$($h.command)" -match 'strcodec\.cmd"? hook ([\w-]+)') { $present += $Matches[1] } } }
        $missing = @()
        foreach ($en in @($ev.Value)) {
            $hn = $null; foreach ($h in @($en.hooks)) { if ("$($h.command)" -match 'strcodec\.cmd"? hook ([\w-]+)') { $hn = $Matches[1] } }
            if ($hn -and ($present -notcontains $hn)) { $missing += $en; $added += $hn }
        }
        if (-not $missing.Count) { continue }
        $cur.hooks | Add-Member -NotePropertyName $ev.Name -NotePropertyValue @($existing + $missing) -Force
    }
    if ($added.Count) { Backup-File $target; WriteText $target (($cur | ConvertTo-Json -Depth 20) + "`n") }
    Add-Result 'strcodec hooks' 'WARN' "experimental: $(if ($added.Count) { 'added ' + ($added -join ', ') } else { 'already present' }) in $target. Confirm in Bob that hooks fire"
}

function Install-ModelBuildSkill {
    $dir = Join-Path $BobHome 'skills\spss-stream-build'
    $dst = Join-Path $dir 'SKILL.md'
    Step "spss-stream-build  ->  $dst"
    $git = Get-Command git -ErrorAction SilentlyContinue
    $repoUrl = 'https://github.com/hkwd/spss-stream-build.git'

    # A git working folder that already has commits is left completely alone.
    if (Test-Path (Join-Path $dir '.git')) {
        $hasCommit = $false
        if ($git) { $hc = Invoke-Native 'git' @('-C', $dir, 'rev-parse', '--verify', '-q', 'HEAD') -Quiet; $hasCommit = ($hc.Code -eq 0) }
        if ($hasCommit -or -not $git) {
            Say '  existing git clone detected: SKILL.md left as-is (update with "git pull")' Yellow
            Add-Result 'spss-stream-build skill' 'OK' 'git clone detected: left as-is (update with git pull)'
            return
        }
        # a .git without any commit: fall through and record the current SKILL.md as the baseline
    }

    # The skill is meant to be edited by each user, so an existing SKILL.md is NEVER overwritten.
    if (Test-Path $dst) {
        $isGit = $false
        if ($git) {
            Say '  existing SKILL.md found (not overwritten). Putting it under local git so your edits are tracked'
            $r = Invoke-Native 'git' @('-C', $dir, 'init', '-q') -Quiet
            if ($r.Code -eq 0) {
                $r = Invoke-Native 'git' @('-C', $dir, 'status', '--porcelain') -Quiet
                if ($r.Code -eq 0 -and $r.Out) {
                    # per-repo identity only when none is configured; never touches global git settings
                    $nm = Invoke-Native 'git' @('-C', $dir, 'config', 'user.name') -Quiet
                    if (-not $nm.Out) { $null = Invoke-Native 'git' @('-C', $dir, 'config', 'user.name', $env:USERNAME) -Quiet }
                    $em = Invoke-Native 'git' @('-C', $dir, 'config', 'user.email') -Quiet
                    if (-not $em.Out) { $null = Invoke-Native 'git' @('-C', $dir, 'config', 'user.email', "$($env:USERNAME)@localhost") -Quiet }
                    $null = Invoke-Native 'git' @('-C', $dir, 'add', 'SKILL.md') -Quiet
                    $c = Invoke-Native 'git' @('-C', $dir, 'commit', '-q', '-m', 'Baseline: SKILL.md as found by the installer') -Quiet
                    $isGit = ($c.Code -eq 0)
                } else { $isGit = ($r.Code -eq 0) }
            }
        }
        $note = if ($isGit) { 'kept your SKILL.md, now tracked by local git' } else { 'kept your SKILL.md (not overwritten; git not available to track it)' }
        Add-Result 'spss-stream-build skill' 'OK' "$note. Latest: $repoUrl"
        return
    }

    # First install: no SKILL.md yet.
    if ($git -and -not $SkillSource -and -not $ZipDir) {
        Say "  git clone $repoUrl"
        $r = Invoke-Native 'git' @('clone', '--quiet', '--branch', $Ref, $repoUrl, $dir) -Quiet
        if ($r.Code -eq 0 -and (Test-Path $dst)) { Add-Result 'spss-stream-build skill' 'OK' 'installed by git clone (your edits can be tracked with git)'; return }
        Say "  git clone failed ($($r.Out)); falling back to a plain download" Yellow
        if (Test-Path $dir) { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
    }
    New-Item -ItemType Directory -Force -Path $Work | Out-Null
    $tmp = Join-Path $Work 'spss-stream-build.SKILL.md'
    $local = if ($ZipDir) { Join-Path $ZipDir 'spss-stream-build.SKILL.md' } else { $null }
    if ($SkillSource) { Copy-Item -LiteralPath $SkillSource -Destination $tmp -Force; $from = "local file $SkillSource" }
    elseif ($local -and (Test-Path $local)) { Copy-Item -LiteralPath $local -Destination $tmp -Force; $from = "local file $local" }
    else {
        $url = "https://raw.githubusercontent.com/hkwd/spss-stream-build/$Ref/SKILL.md"
        Say "  downloading $url"
        Invoke-WebRequest -Uri $url -OutFile $tmp -UseBasicParsing
        $from = 'GitHub'
    }
    if ((Get-Item $tmp).Length -lt 200) { throw 'downloaded SKILL.md looks empty' }
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    Copy-Item -LiteralPath $tmp -Destination $dst -Force
    Add-Result 'spss-stream-build skill' 'OK' "installed from $from"
}

function Test-Installed {
    Step 'Verify'
    if (($Components -contains 'ibm-docs') -and -not $SkipPip) {
        $r = Invoke-Native 'python' @('-c', 'import ibm_docs.server, ibm_docs.i18n, playwright, lxml.etree, yaml, bs4, requests, mcp, pywintypes, win32job') -Quiet
        Add-Result 'verify ibm_docs import' $(if ($r.Code -eq 0) { 'OK' } else { 'FAIL' }) $(if ($r.Code -eq 0) { 'python can import ibm_docs' } else { $r.Out })
    }
    if (($Components -contains 'clemb') -and -not $SkipPip) {
        $r = Invoke-Native 'python' @('-c', 'import spss_clemb_mcp.server, mcp, pywintypes, win32job') -Quiet
        Add-Result 'verify spss_clemb_mcp import' $(if ($r.Code -eq 0) { 'OK' } else { 'FAIL' }) $(if ($r.Code -eq 0) { 'python can import spss_clemb_mcp' } else { $r.Out })
    }
    if ($Components -contains 'strcodec') {
        $cmd = Join-Path $BobHome 'strcodec\strcodec.cmd'
        $r = Invoke-Native $cmd @('python-info') -Quiet
        Add-Result 'verify strcodec' $(if ($r.Code -eq 0) { 'OK' } else { 'WARN' }) $(if ($r.Code -eq 0) { 'strcodec found a usable CPython 3.10+' } else { 'strcodec.cmd python-info failed: ' + $r.Out })
    }
}

# Vulnerability scan of the Python environment with pip-audit (PyPA). pip-audit is installed into a throw-away
# venv, so nothing is added to your Python. Needs https://pypi.org and https://api.osv.dev (or pypi.org/pypi JSON).
function Invoke-Audit {
    Step 'Audit: known vulnerabilities in installed Python packages (pip-audit)'
    if (-not $script:Py -or -not $script:Py.Ok) { Add-Result 'audit' 'FAIL' "usable 'python' not found"; return }
    $venv = Join-Path $env:TEMP ('bob-spss-audit-' + $Stamp)
    try {
        $r = Invoke-Native 'python' @('-m', 'venv', $venv) -Quiet
        if ($r.Code -ne 0) { Add-Result 'audit' 'FAIL' "could not create temp venv: $($r.Out)"; return }
        $vpy = Join-Path $venv 'Scripts\python.exe'
        $r = Invoke-Native $vpy @('-m', 'pip', 'install', '--quiet', '--disable-pip-version-check', 'pip-audit') -Quiet
        if ($r.Code -ne 0) { Add-Result 'audit' 'FAIL' "could not install pip-audit: $($r.Out)"; return }
        # Scope: only the dependency closure of the two MCP servers, NOT everything in this Python
        # (a shared Python usually holds unrelated packages; auditing those is out of scope here).
        $helper = Join-Path $venv 'closure.py'
        WriteText $helper @'
import re, sys
from importlib import metadata
roots = ["ibm-docs-mcp", "spss-clemb-mcp"]
norm = lambda n: re.sub(r"[-_.]+", "-", n).lower()
seen, done, todo = {}, set(), [(r, frozenset()) for r in roots]
while todo:
    raw, extras = todo.pop()
    n = norm(raw)
    if (n, extras) in done: continue
    done.add((n, extras))
    try: d = metadata.distribution(n)
    except metadata.PackageNotFoundError: continue
    seen[n] = d.version
    for req in d.requires or []:
        m = re.match(r"\s*([A-Za-z0-9_.\-]+)\s*(?:\[([^\]]*)\])?", req)
        if not m: continue
        marker = req.split(";", 1)[1] if ";" in req else ""
        em = re.search(r"extra\s*==\s*['\"]([^'\"]+)['\"]", marker)
        if em and norm(em.group(1)) not in extras: continue      # optional extra not requested
        if "sys_platform" in marker and "win32" not in marker and "!=" not in marker: continue
        if "emscripten" in marker and "!=" not in marker: continue
        sub = frozenset(norm(x) for x in (m.group(2) or "").split(",") if x.strip())
        todo.append((m.group(1), sub))
for n, v in sorted(seen.items()):
    if n not in ("ibm-docs-mcp", "spss-clemb-mcp"): print("%s==%s" % (n, v))
'@
        $cl = Invoke-Native 'python' @($helper) -Quiet
        $pins = @($cl.Out -split "\r?\n" | Where-Object { $_ -match '^[\w\-\.]+==' })
        if ($cl.Code -ne 0 -or $pins.Count -lt 5) { Add-Result 'audit' 'FAIL' "could not resolve installed dependencies of the MCP servers (are they installed?): $($cl.Out)"; return }
        $req = Join-Path $venv 'requirements.txt'
        WriteText $req (($pins -join "`n") + "`n")
        Say "  scanning $($pins.Count) packages (dependency closure of ibm-docs-mcp and spss-clemb-mcp)"
        $r = Invoke-Native $vpy @('-m', 'pip_audit', '-r', $req, '--no-deps', '--disable-pip', '--progress-spinner', 'off', '-f', 'columns') -Quiet
        # pip-audit: exit 0 = clean, 1 = vulnerabilities found (anything else / no table = tool error)
        if ($r.Code -eq 0 -and $r.Out -match 'No known vulnerabilities') { Add-Result 'audit' 'OK' 'no known vulnerabilities' }
        elseif ($r.Code -eq 1 -and $r.Out -match '(?m)^Name\s+Version\s+ID') {
            $rows = @($r.Out -split "\r?\n" | Where-Object { $_ -match '^\S+\s+\S+\s+(PYSEC|GHSA|CVE)-' } | Sort-Object -Unique)
            ($r.Out -split "\r?\n" | Where-Object { $_ -match '^(Name|---)' } | Select-Object -First 2) | ForEach-Object { Say "  $_" Yellow }
            $rows | ForEach-Object { Say "  $_" Yellow }
            $pk = @($rows | ForEach-Object { ($_ -split '\s+')[0] } | Sort-Object -Unique)
            Add-Result 'audit' 'WARN' "$($rows.Count) known vulnerabilities in $($pk.Count) packages: $($pk -join ', '). Fix: re-run the installer with -Upgrade, then -Audit again"
        } else {
            Say $r.Out Yellow
            Add-Result 'audit' 'FAIL' "pip-audit did not complete (exit $($r.Code)); see output above"
        }
    } finally { if (Test-Path $venv) { Remove-Item -LiteralPath $venv -Recurse -Force -ErrorAction SilentlyContinue } }
}

# ----------------------------------------------------------------- main
Say "Bob global setup (git optional)   target: $BobHome" White
Test-Prereq

if ($Audit) {
    Invoke-Audit
    Step 'Summary (-Audit: nothing was changed)'
    $w = @($Results | Where-Object { $_.Item -eq 'audit' -and $_.Status -ne 'OK' }).Count
    if ($w) { exit 1 } else { exit 0 }
}

if ($Check) {
    Step 'Summary (-Check: nothing was changed)'
    $f = @($Results | Where-Object Status -eq 'FAIL').Count
    if ($f) { Say "$f blocking problem(s) found." Red; exit 1 } else { Say 'Ready to install.' Green; exit 0 }
}
if (@($Results | Where-Object { $_.Status -eq 'FAIL' -and $_.Item -match '^(Python|pip|PowerShell)$' }).Count) {
    Say "`nPython/pip prerequisites are not met. Fix them and re-run (use -Check to re-test)." Red
    exit 1
}

try {
    New-Item -ItemType Directory -Force -Path $Work | Out-Null
    if ($Upgrade -and -not $SkipPip) {
        Step 'pip itself'
        $r = Invoke-Native 'python' @('-m', 'pip', 'install', '--upgrade', 'pip', '--disable-pip-version-check') -Quiet
        Add-Result 'pip upgrade' $(if ($r.Code -eq 0) { 'OK' } else { 'WARN' }) $(if ($r.Code -eq 0) { 'pip is current' } else { "failed: $($r.Out)" })
    }
    foreach ($c in $Components) {
        try {
            switch ($c) {
                'ibm-docs' { Install-IbmDocs }
                'clemb'    { Install-Clemb }
                'strcodec' { Install-Strcodec }
                'skill'    { Install-ModelBuildSkill }
            }
        } catch { Add-Result "component $c" 'FAIL' $_.Exception.Message }
    }
    Test-Installed
} finally {
    if (Test-Path $Work) { Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue }
}

Step 'Summary'
$Results | Where-Object { $_.Status -in @('OK', 'WARN', 'FAIL') } | Format-Table Status, Item, Detail -AutoSize -Wrap | Out-Host
$fails = @($Results | Where-Object Status -eq 'FAIL').Count
if ($fails) { Say "$fails item(s) failed - see above." Red; exit 1 }
Say 'Done. Restart Bob, then check the MCP panel for: ibm-docs, spss-clemb-mcp' Green
exit 0
