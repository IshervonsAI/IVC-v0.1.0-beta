# IshervonsAI VC - one-line installer for Windows 10 (1809+) and Windows 11.
#
#   Install (public repository, no key): Start -> type PowerShell -> Enter, paste:
#   [Net.ServicePointManager]::SecurityProtocol='Tls12'; iex (irm https://raw.githubusercontent.com/IshervonsAI/IVC/main/install.ps1)
#   Or download INSTALL-Windows.bat from github.com/IshervonsAI/IVC and double-click it.
#
#   Optional private mode ($env:IVC_REPO + $env:IVC_TOKEN, a read-only
#   fine-grained key) is still supported for a private distribution repository.
#
# What it does, in order (every step prints what it is doing):
#   1. Downloads what the platform needs if it is missing into the platform's
#      own folder (no winget, no Microsoft Store, no administrator rights):
#      portable Git for Windows (the platform runs its commands through Git
#      Bash), Node.js 22, uv and a private Python 3.12. Each download is
#      checked against its published SHA-256 first.
#   2. Downloads the platform from GitHub Releases and checks the SHA-256
#      checksums before running anything.
#   3. Runs the platform installer (36 stages).
#   4. Starts the platform hidden in the background, adds it to your Startup
#      folder so it starts when you log in, and opens http://127.0.0.1:5000.
#
# Options: set these before running, e.g.  $env:IVC_NO_START = "1"
#   IVC_REPO, IVC_VERSION (default latest), IVC_ROOT,
#   IVC_PORT (default 5000), IVC_NO_PREREQS=1, IVC_NO_START=1,
#   IVC_NODE_DIST, IVC_PREREQ_GITHUB_API, IVC_PREREQ_GITHUB_DL (mirrors for the prerequisites),
#   IVC_UNINSTALL=1 (add IVC_PURGE=1 to also delete projects), IVC_ROLLBACK=1 (previous version),
#   IVC_DOWNLOAD_BASE (a mirror of the release files),
#   IVC_TOKEN (read-only access key for a private repository),
#   IVC_TEAM=1 (team server: several people sign in; trusted network only),
#   IVC_DOWNLOAD_ONLY=1 (download and verify the files, then stop),
#   IVC_EXISTING=keep|fresh (IVC already installed: keep and upgrade, the default, or remove it
#   completely and install fresh; without it the installer asks, and keeps when it cannot ask)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false); $OutputEncoding = [Console]::OutputEncoding } catch { }
$ProgressPreference = 'SilentlyContinue'   # Invoke-WebRequest is 10x slower with the progress bar
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
# Company proxies that ask for the Windows sign-in get it (Windows PowerShell 5.1 does not send it by itself).
try { [Net.WebRequest]::DefaultWebProxy.Credentials = [Net.CredentialCache]::DefaultNetworkCredentials } catch { }

function Say($m)  { Write-Host "`n==> $m" -ForegroundColor Cyan }
function Info($m) { Write-Host "    $m" }
function Warn($m) { Write-Host "    Note: $m" -ForegroundColor Yellow }
$script:SoftDie = $false   # while true, Die reports to the caller instead of stopping the whole install (a step with a second way to succeed)
function Die($m)  {
  if ($script:SoftDie) { throw $m }
  Write-Host "`nI had to stop: $m" -ForegroundColor Red
  Write-Host "Nothing is broken. Run the same install line again; finished steps are skipped." -ForegroundColor Red
  if ($PSCommandPath) { exit 1 }   # run as a file: stop quietly; the window stays open for the pause line
  throw "IshervonsAI install stopped: $m"
}
function Have($c) { [bool](Get-Command $c -ErrorAction SilentlyContinue) }
# Write-Text: a generated file with Windows line endings, in the encoding the
# program that reads it expects. -Encoding ASCII would turn every accented
# letter in a user name (C:\Users\Jurgen with an umlaut) into "?", and the
# start-up files would then point at a folder that does not exist.
function Write-Text($path, $text, $enc) {
  [IO.File]::WriteAllText($path, ((($text -replace "`r?`n", "`r`n").TrimEnd()) + "`r`n"), $enc)
}
function Get-OemEncoding {   # what cmd.exe uses to read .bat and .cmd files
  try { return [Text.Encoding]::GetEncoding([Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage) } catch { return [Text.Encoding]::ASCII }
}
$EncBat = Get-OemEncoding
$EncVbs = [Text.Encoding]::Unicode                 # Windows Script Host reads UTF-16 with a byte-order mark
$EncPs1 = New-Object Text.UTF8Encoding $true       # Windows PowerShell 5.1 needs the byte-order mark for UTF-8
function EnvOr($n, $d) { $v = [Environment]::GetEnvironmentVariable($n); if ([string]::IsNullOrWhiteSpace($v)) { $d } else { $v } }

$Repo    = EnvOr 'IVC_REPO' 'IshervonsAI/IVC'
$Version = EnvOr 'IVC_VERSION' 'latest'
$Root    = EnvOr 'IVC_ROOT' (Join-Path (Join-Path $env:USERPROFILE '.IshervonsAI') 'ivc')
$Port    = EnvOr 'IVC_PORT' '5000'
$Token   = EnvOr 'IVC_TOKEN' ''
$ApiBase = (EnvOr 'IVC_API_BASE' 'https://api.github.com').TrimEnd('/')
$Team    = (EnvOr 'IVC_TEAM' '') -eq '1'   # 1 = shared server with sign-in for several people
# Team mode is remembered, so an update (ivc update) keeps a team server a team server. IVC_TEAM=0 switches it off.
$ModeFile = Join-Path $Root 'mode.txt'
if ([string]::IsNullOrWhiteSpace($env:IVC_TEAM) -and (Test-Path $ModeFile) -and ((Get-Content $ModeFile -Raw).Trim() -eq 'team')) { $Team = $true }
$Bin     = Join-Path $Root 'bin'
if ($Port -notmatch '^\d{1,5}$') { Die "IVC_PORT must be a number (for example 5000). It is '$Port'." }
$PortFile = Join-Path $Root 'port.txt'
# An earlier install on this computer may have had to move to another port.
if ([string]::IsNullOrWhiteSpace($env:IVC_PORT) -and (Test-Path $PortFile)) {
  $saved = ((Get-Content $PortFile -Raw) -replace '[^0-9]', '')
  if ($saved) { $Port = $saved }
}
$StartupDir = [Environment]::GetFolderPath('Startup')
if ([string]::IsNullOrWhiteSpace($StartupDir)) { $StartupDir = $Root }
$Startup = Join-Path $StartupDir 'IshervonsAI VC.vbs'
$Engine  = Join-Path $Root 'PlatformEngine\Orchestrator\ivc.exe'

# The user PATH is read and written raw in the registry so entries such as
# %USERPROFILE%\bin keep working (SetEnvironmentVariable would freeze them).
function Get-UserPathRaw {
  try { $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment'); if ($k) { return [string]$k.GetValue('Path', '', 'DoNotExpandEnvironmentNames') } } catch { }
  return [string][Environment]::GetEnvironmentVariable('Path', 'User')
}
function Set-UserPath($first) {
  $rtPrefix = (Join-Path $Root 'runtime').TrimEnd('\') + '\'
  $rest = @((Get-UserPathRaw) -split ';' | Where-Object { $_ -and ($first -notcontains $_) -and ($_ -ne $Bin) -and -not $_.StartsWith($rtPrefix, [StringComparison]::OrdinalIgnoreCase) })
  $value = ((@($first) + $rest) -join ';').TrimEnd(';')
  try {
    $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
    $k.SetValue('Path', $value, [Microsoft.Win32.RegistryValueKind]::ExpandString); $k.Close()
    # Tell Windows (Explorer, new windows) that the environment changed.
    [Environment]::SetEnvironmentVariable('IVC_PATH_TOUCH', $null, 'User')
  } catch { [Environment]::SetEnvironmentVariable('Path', $value, 'User') }
}
function Refresh-Path {
  $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
  $user    = [Environment]::GetEnvironmentVariable('Path', 'User')
  $env:Path = "$Bin;$machine;$user;$env:USERPROFILE\.local\bin"
  foreach ($p in @("$env:ProgramFiles\Git\cmd", "$env:ProgramFiles\Git\bin", "$env:ProgramFiles\nodejs",
                   "$env:APPDATA\npm", "$env:LOCALAPPDATA\Programs\Python\Python312",
                   "$env:LOCALAPPDATA\Programs\Python\Python312\Scripts")) {
    if ((Test-Path $p) -and ($env:Path -notlike "*$p*")) { $env:Path = "$env:Path;$p" }
  }
  # The platform's private runtimes (portable Git, Node.js, uv, Python) come right after its bin.
  if (Get-Command Add-RuntimePath -ErrorAction SilentlyContinue) { Add-RuntimePath }
}

# The Microsoft Store puts stub python.exe / python3.exe files on PATH that only
# open the Store; they are not Python. Test by running it.
function Find-RealPython {
  foreach ($c in @('python', 'py')) {
    foreach ($cmd in @(Get-Command $c -All -CommandType Application -ErrorAction SilentlyContinue)) {
      # The platform needs Python 3.9 or newer.
      try { $v = & $cmd.Source --version 2>&1; if ("$v" -match '^Python 3\.(\d+)' -and [int]$Matches[1] -ge 9) { return $cmd.Source } } catch {}
    }
  }
  return $null
}
function Test-RealPython { return [bool](Find-RealPython) }

# The platform's installer and agents call "python3" (the POSIX name). The
# python.org build for Windows only provides python.exe, and the Store stub
# named python3.exe opens the Store. Two small shims in the platform's bin
# folder (first on PATH) route python3 to the real interpreter: python3.cmd
# for Windows programs and a python3 script for Git Bash.
function Write-Python3Shim {
  $real = Find-RealPython
  if (-not $real) { Die 'Python 3 is not working after installation. Close PowerShell, open a new one and run the install line again.' }
  Write-Text (Join-Path $Bin 'python3.cmd') "@`"$real`" %*" $EncBat
  $posix = $real -replace '\\', '/'
  if ($posix -match '^([A-Za-z]):(.*)$') { $posix = '/' + $Matches[1].ToLower() + $Matches[2] }
  [IO.File]::WriteAllText((Join-Path $Bin 'python3'), "#!/bin/sh`nexec `"$posix`" `"`$@`"`n")
  Info "python3 -> $real"
}

function Stop-Platform {
  Get-Process -Name 'ivc' -ErrorAction SilentlyContinue |
    Where-Object { $_.Path -like "$Root*" } | Stop-Process -Force -ErrorAction SilentlyContinue
  # The platform starts its own AI gateway (OmniRoute, port 20128), which keeps
  # running after the platform stops. Stop it too: a gateway left over from an
  # earlier install would refuse the new install's password.
  try {
    Get-CimInstance Win32_Process -Filter "Name='node.exe'" -ErrorAction SilentlyContinue |
      Where-Object { $_.CommandLine -match 'omniroute' -and $_.CommandLine -match '20128' } |
      ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
  } catch { }
}

# The IVC program knows everything it installed (its install record), so a version that
# has `ivc uninstall` does the removal, from a copy in the temp folder (Windows cannot
# delete a running program). Older versions use the installer's own steps below.
function Invoke-IvcUninstall($mode) {
  $exe = Join-Path $Bin 'ivc.exe'
  if (-not (Test-Path $exe)) { return $false }
  # Windows PowerShell 5.1 turns a program's stderr into errors, which 'Stop' would make fatal.
  $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
  try {
    $help = (& $exe uninstall -h 2>&1 | Out-String)
    if ($help -notmatch '-mode') { return $false }
    $copy = Join-Path ([IO.Path]::GetTempPath()) ("ivc-uninstall-" + [guid]::NewGuid().ToString('N') + ".exe")
    Copy-Item $exe $copy -Force
    Push-Location ([IO.Path]::GetTempPath())
    try { & $copy uninstall -mode $mode -yes -root $Root 2>&1 | Out-Host }   # shown, not returned
    finally { Pop-Location }
    $ok = ($LASTEXITCODE -eq 0)
    Remove-Item $copy -Force -ErrorAction SilentlyContinue
  } finally { $ErrorActionPreference = $eap }
  if (-not $ok) { Warn "The IVC remover stopped early; finishing with the installer's own steps." }
  return $ok
}

if ((EnvOr 'IVC_UNINSTALL' '') -eq '1') {
  Say 'Uninstalling IshervonsAI VC'
  $mode = 'app'; if ((EnvOr 'IVC_PURGE' '') -eq '1') { $mode = 'everything' }
  if (Invoke-IvcUninstall $mode) {
    if ($mode -eq 'app') { Info 'To delete everything, run again with IVC_PURGE=1.' }
    return
  }
  Stop-Platform
  Remove-Item $Startup -Force -ErrorAction SilentlyContinue
  $desk = [Environment]::GetFolderPath('Desktop')
  if ($desk) {
    foreach ($f in @('Start IshervonsAI.bat', 'Check IshervonsAI.bat', 'IshervonsAI Doctor.bat')) {
      Remove-Item (Join-Path $desk $f) -Force -ErrorAction SilentlyContinue
    }
  }
  # Remove the platform's own folders (bin and its private runtimes) from PATH; leave everything else
  # (also the npm and uv tool folders, which other programs may use).
  Set-UserPath @()
  if ((EnvOr 'IVC_PURGE' '') -eq '1') {
    # Only ever delete a folder that really is an IshervonsAI install folder.
    $looksRight = (Test-Path (Join-Path $Root 'PlatformEngine')) -or (Test-Path (Join-Path $Bin 'ivc.exe'))
    $tooBroad = ($Root.TrimEnd('\', '/') -eq $env:USERPROFILE.TrimEnd('\', '/')) -or ($Root -match '^[A-Za-z]:[\\/]?$') -or ((Split-Path $Root.TrimEnd('\', '/') -Leaf) -eq '.IshervonsAI')
    if (-not $looksRight -or $tooBroad) { Die "Refusing to delete '$Root': it does not look like an IshervonsAI install folder (nothing was deleted)." }
    Set-Location ([IO.Path]::GetTempPath())   # a folder cannot be deleted while it is the current folder
    Remove-Item $Root -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path $Root) { Warn "Some files in $Root are in use and were not deleted. Restart the computer, then delete that folder by hand." }
    else { Info "Deleted $Root (platform and projects)." }
  } else {
    # The private tools (Git, Node.js, uv, Python) and the kept previous version go too; projects and settings stay.
    foreach ($d in @((Join-Path $Root 'runtime'), (Join-Path $Root 'previous'))) { Remove-Item $d -Recurse -Force -ErrorAction SilentlyContinue }
    Info "Stopped, removed start-up and the private tools. Your projects are still in $Root\Projects."
  }
  return
}

if ((EnvOr 'IVC_ROLLBACK' '') -eq '1') {
  Say 'Going back to the previous IshervonsAI VC version'
  $prev = Join-Path $Root 'previous'
  if (-not (Test-Path (Join-Path $prev 'ivc.exe'))) { Die 'There is no previous version to go back to (it is kept from the second install or update onwards).' }
  Stop-Platform
  Copy-Item (Join-Path $prev 'ivc.exe') (Join-Path $Bin 'ivc.exe') -Force
  if (Test-Path (Join-Path $prev 'ivc-installer.exe')) { Copy-Item (Join-Path $prev 'ivc-installer.exe') (Join-Path $Bin 'ivc-installer.exe') -Force }
  if (Test-Path (Split-Path $Engine)) { Copy-Item (Join-Path $prev 'ivc.exe') $Engine -Force }
  if (Test-Path $Startup) { Start-Process -FilePath 'wscript.exe' -ArgumentList "`"$Startup`"" -WindowStyle Hidden }
  Info ("Now running: " + (& (Join-Path $Bin 'ivc.exe') version))
  return
}

# --- an earlier installation ---------------------------------------------------
# Ask whether to keep it (upgrade: projects, settings and keys stay) or to remove it
# completely and install fresh. `ivc update` and IshervonsAI Doctor keep it.
if ((Test-Path (Join-Path $Bin 'ivc.exe')) -or (Test-Path (Join-Path $Root 'PlatformEngine'))) {
  $choice = (EnvOr 'IVC_EXISTING' '').ToLowerInvariant()
  $canAsk = [Environment]::UserInteractive -and -not [Console]::IsInputRedirected
  if (-not $choice -and $canAsk) {
    $old = ''; try { $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'; $old = (& (Join-Path $Bin 'ivc.exe') version 2>$null | Select-Object -First 1) } catch { } finally { $ErrorActionPreference = $eap }
    Say ("IshervonsAI VC is already installed on this computer" + $(if ($old) { " ($old)" } else { '' }))
    Info '1) Keep it and upgrade. Your projects, settings and keys stay. (recommended)'
    Info '2) Remove it completely and install fresh. This deletes IVC, the tools it installed,'
    Info '   ALL your projects and apps, and what IVC has learned.'
    $choice = 'keep'
    try {
      $ans = Read-Host '    Type 1 or 2 and press Enter [1]'
      if ($ans -eq '2') {
        $c = Read-Host '    This cannot be undone. Type DELETE EVERYTHING to confirm'
        if ($c -ceq 'DELETE EVERYTHING') { $choice = 'fresh' } else { Info 'Not confirmed: keeping your installation and upgrading.' }
      }
    } catch { Info 'Cannot ask here: keeping your installation and upgrading.' }
  }
  if ($choice -eq 'fresh') {
    Say 'Removing the earlier installation completely'
    [void](Invoke-IvcUninstall 'everything')
    if (Test-Path $Root) {
      Stop-Platform
      Remove-Item $Startup -Force -ErrorAction SilentlyContinue
      $tooBroad = ($Root.TrimEnd('\', '/') -eq $env:USERPROFILE.TrimEnd('\', '/')) -or ($Root -match '^[A-Za-z]:[\\/]?$') -or ((Split-Path $Root.TrimEnd('\', '/') -Leaf) -eq '.IshervonsAI')
      if ($tooBroad) { Die "Refusing to delete '$Root': that is not an IshervonsAI install folder." }
      Set-Location ([IO.Path]::GetTempPath())
      Remove-Item $Root -Recurse -Force -ErrorAction SilentlyContinue
      if (Test-Path $Root) { Die "Some files in $Root are in use and could not be deleted. Restart the computer and run the install again." }
    }
    # A fresh install starts from the defaults, not the removed install's port and mode.
    if ([string]::IsNullOrWhiteSpace($env:IVC_PORT)) { $Port = '5000' }
    if ([string]::IsNullOrWhiteSpace($env:IVC_TEAM)) { $Team = $false }
    Info 'Removed. Installing fresh.'
  } else {
    Info 'Keeping your installation: upgrading it. Projects, settings and keys stay.'
  }
}

$arch = $env:PROCESSOR_ARCHITECTURE
if ($arch -ne 'AMD64') {
  if ($arch -eq 'ARM64') { Warn 'Windows on ARM: installing the x64 build, which runs under Windows emulation.' }
  else { Die "Unsupported processor '$arch'. A 64-bit Windows PC is required." }
}

# --- web port ----------------------------------------------------------------
# If another program already uses the port, move to a free one and remember it.
function Test-PortOurs($p) {
  try { $r = Invoke-RestMethod -UseBasicParsing -Uri "http://127.0.0.1:$p/api/health" -TimeoutSec 3; return ($null -ne $r.auditChain) } catch { return $false }
}
function Test-PortBusy($p) {
  $c = New-Object Net.Sockets.TcpClient
  try { $c.Connect('127.0.0.1', [int]$p); return $true } catch { return $false } finally { $c.Close() }
}
if ([string]::IsNullOrWhiteSpace($env:IVC_PORT)) {
  $wanted = $Port; $found = $false
  foreach ($p in @($wanted, '5050', '5080', '8787', '8899')) {
    if ((Test-PortOurs $p) -or -not (Test-PortBusy $p)) {
      if ($p -ne $wanted) { Warn "Port $wanted is already used by another program on this computer. Using port $p instead." }
      $Port = $p; $found = $true; break
    }
  }
  if (-not $found) { Die "Ports $wanted, 5050, 5080, 8787 and 8899 are all in use on this computer. Close the program using one of them and run this again." }
}
$ServeArgs = if ($Team) { "serve -mode cloud -port $Port" } else { "serve -port $Port" }

Say "IshervonsAI VC installer (windows/amd64)"
Info "Install folder : $Root"
Info "Web address    : http://127.0.0.1:$Port"
Info "Release        : $Repo ($Version)"

# --- 0. release metadata ------------------------------------------------------
# The checksum list (SHA256SUMS) is trusted only after its signature checks out
# against the IshervonsAI public key built into this installer. It also lists
# PREREQS.txt: the exact versions and checksums of Git, Node.js and uv this
# release was tested with, so every install of a release gets the same tools.
$base = EnvOr 'IVC_DOWNLOAD_BASE' ''
$Private = (-not $base) -and ($Token -ne '')
if ($base) { $dl = $base.TrimEnd('/') }
elseif ($Private) { $dl = "private repository $Repo" }
elseif ($Version -eq 'latest') { $dl = "https://github.com/$Repo/releases/latest/download" }
else { $dl = "https://github.com/$Repo/releases/download/$Version" }

# Private repository: read the list of files in the release once. Each entry
# maps a file name to its download address on GitHub.
$Assets = @{}
function Get-HttpStatus($err) {
  try { return [int]$err.Exception.Response.StatusCode } catch { return 0 }
}
function Load-Release {
  if ($Version -eq 'latest') { $rel = "$ApiBase/repos/$Repo/releases/latest" } else { $rel = "$ApiBase/repos/$Repo/releases/tags/$Version" }
  try {
    $r = Invoke-RestMethod -UseBasicParsing -Uri $rel -Headers @{ Authorization = "Bearer $Token"; Accept = 'application/vnd.github+json' }
  } catch {
    $code = Get-HttpStatus $_
    if ($code -eq 401) { Die 'Your access key was not accepted. It may have expired or been switched off. Copy the install command again from github.com/IshervonsAI/IVC.' }
    if ($code -eq 403) { Die 'GitHub refused the request (code 403). Wait an hour and run the command again. If it keeps happening, copy the install command again from github.com/IshervonsAI/IVC.' }
    if ($code -eq 404) { Die 'The download was not found. Either the install command is incomplete, or no version has been published yet. Copy the install command again from github.com/IshervonsAI/IVC.' }
    Die "Could not reach GitHub (code $code). Check your internet connection and run the command again."
  }
  foreach ($a in $r.assets) { $script:Assets[$a.name] = $a.url }
  if ($script:Assets.Count -eq 0) { Die 'The published version contains no files. Report it at github.com/IshervonsAI/IVC/issues.' }
}

# Fetch: one release file, from whichever source applies. PowerShell does not
# forward the access key when GitHub redirects the download to its file store.
function Fetch($name, $to) {
  if ($Private) {
    if (-not $script:Assets.ContainsKey($name)) { throw "$name is not part of the published version" }
    Invoke-WebRequest -UseBasicParsing -Uri $script:Assets[$name] -OutFile $to -Headers @{ Authorization = "Bearer $Token"; Accept = 'application/octet-stream' }
  } elseif ($dl -match '^https?://') {
    Invoke-WebRequest -UseBasicParsing "$dl/$name" -OutFile $to
  } else {
    Copy-Item -LiteralPath (Join-Path ($dl -replace '^file:///?', '') $name) -Destination $to -Force
  }
}


# The release signing public key (put in when the release is built), as .NET RSA XML.
$ReleaseKeyXml = '<RSAKeyValue><Modulus>1OPqFaSviCcUKPlOsihRsZoDD9vJdXTD10SJVYf2CCJ0kPE3Fb07hxq2bJPlWpeOrkj6iGPXgJoPIWqvJenan7+3bkQEJzmNX79NRQWAdc0at0vmCrETB+U2oYpyPxo59F+HvDJbxAXu4/H7qwwLTHkh+BllVADVoP61VPhgLU2SCCst5txTS5RLieSDcGKQrj+J2GU8GGfkKenoVeXAX8GYGX24XMgOjMTXtM4HyWPZB0C/hO94h179RNpKyDzrzzy7NumTZE1SDwTpOnSm6Ghuu62sG1kERHdoRq67Wsvb3XiYdFK6XJwbxFJlgARmTvrG9ai0Ie3GWoKH5qtzchZJy9TknScMcn0lT7BMy6z4alTBrUtlHg2ltxuNCTotz40Nw6dVUFAQtfL5kkZAVHmqhn5sDImQgfmqpPs8PISW/YmrKD/YtDAhoydKUJLBwmgBmu8zWJbSb91cpdy0FoSOo4yvDzhlQlgxFnjzWW8DcEpTE+bbAmsfe3ocsdzP</Modulus><Exponent>AQAB</Exponent></RSAKeyValue>'
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("ivc-" + [guid]::NewGuid())
New-Item -ItemType Directory -Force -Path $tmp | Out-Null
$sums = @{}
$Pins = @()
$MetaDone = $false
function Load-Meta {
  if ($script:MetaDone) { return }
  if ($Private) { Load-Release }
  $sumFile = Join-Path $tmp 'SHA256SUMS'
  try { Fetch 'SHA256SUMS' $sumFile } catch { Die "Could not download the checksum list (SHA256SUMS) from $dl. Check the internet connection; if it works, no version has been published yet." }
  $xml = EnvOr 'IVC_RELEASE_PUBKEY_XML' $ReleaseKeyXml
  if ($xml -match '@@IVC_RELEASE') {
    if ((EnvOr 'IVC_ALLOW_UNSIGNED' '') -ne '1') { Die 'This copy of the installer has no release signing key (it is a development copy). Use the install command from github.com/IshervonsAI/IVC.' }
    Warn 'Development mode (IVC_ALLOW_UNSIGNED=1): the release signature was not checked.'
  } else {
    $sigFile = Join-Path $tmp 'SHA256SUMS.sig'
    try { Fetch 'SHA256SUMS.sig' $sigFile } catch { Die "Could not download the release signature (SHA256SUMS.sig) from $dl. Run the install command again." }
    $ok = $false
    try {
      $rsa = New-Object System.Security.Cryptography.RSACryptoServiceProvider
      $rsa.FromXmlString($xml)
      $ok = $rsa.VerifyData([IO.File]::ReadAllBytes($sumFile), 'SHA256', [IO.File]::ReadAllBytes($sigFile))
    } catch { $ok = $false }
    if (-not $ok) { Die 'The release signature is NOT valid: these files were not published by IshervonsAI, or were changed on the way. Nothing was installed.' }
    Info 'Release signature verified (IshervonsAI)'
  }
  foreach ($line in Get-Content $sumFile) {
    $parts = $line -split '\s+', 2
    if ($parts.Count -eq 2) { $script:sums[$parts[1].TrimStart('*').Trim()] = $parts[0].ToLower() }
  }
  if ($script:sums.ContainsKey('PREREQS.txt')) {
    $pf = Join-Path $tmp 'PREREQS.txt'
    try { Fetch 'PREREQS.txt' $pf } catch { Die "Could not download PREREQS.txt from $dl. Run the install command again." }
    if ((Get-FileHash -LiteralPath $pf -Algorithm SHA256).Hash.ToLower() -ne $script:sums['PREREQS.txt']) { Die 'PREREQS.txt does not match the signed checksum list. Nothing was installed.' }
    $script:Pins = @(Get-Content $pf | Where-Object { $_ -and -not $_.StartsWith('#') })
  }
  $script:MetaDone = $true
}
# Pinned NAME: version, url and sha256 for Windows x64 from PREREQS.txt, or $null.
# PREREQS.txt lines: name os arch version url sha256   (os/arch may be "*")
function Pinned($name) {
  foreach ($l in $script:Pins) {
    $f = $l -split '\s+'
    if ($f.Count -ge 6 -and $f[0] -eq $name -and ($f[1] -eq 'windows' -or $f[1] -eq '*') -and ($f[2] -eq 'amd64' -or $f[2] -eq '*')) {
      return [pscustomobject]@{ Version = $f[3]; Url = $f[4]; Sha = $f[5] }
    }
  }
  return $null
}

# --- 1. prerequisites --------------------------------------------------------
# Everything missing is downloaded by this script into the product's own folder
# ($Root\runtime), checked against its published SHA-256 and used from there.
# No winget, Chocolatey, Scoop, Microsoft Store or administrator rights needed.
# Tools already on this computer (new enough) are used as they are.
$Rt = Join-Path $Root 'runtime'
$NodeDist = (EnvOr 'IVC_NODE_DIST' 'https://nodejs.org/dist/latest-v22.x').TrimEnd('/')
$GhApi    = (EnvOr 'IVC_PREREQ_GITHUB_API' 'https://api.github.com').TrimEnd('/')
$GhDl     = (EnvOr 'IVC_PREREQ_GITHUB_DL' 'https://github.com').TrimEnd('/')
$PyVer    = '3.12'

# Runtime folders this script manages, first on PATH after the platform's bin.
function Runtime-Dirs {
  $g = Join-Path $Rt 'git'
  $d = @((Join-Path $g 'cmd'), (Join-Path $g 'bin'), (Join-Path $Rt 'node'), (Join-Path $Rt 'uv'))
  $pf = Join-Path $Rt 'python.dir'
  if (Test-Path $pf) { $p = (Get-Content $pf -Raw).Trim(); if ($p) { $d += $p; $d += (Join-Path $p 'Scripts') } }
  return $d | Where-Object { Test-Path $_ }
}
function Add-RuntimePath {
  # Always first: the platform's bin, then its private runtimes, then everything else,
  # so an older Node.js, Python or a WSL bash.exe elsewhere on the computer never wins.
  $sep = [IO.Path]::PathSeparator   # ';' on Windows
  $own = @($Bin) + @(Runtime-Dirs)
  $rest = @($env:Path -split [regex]::Escape("$sep") | Where-Object { $_ -and ($own -notcontains $_.TrimEnd('\')) -and ($own -notcontains $_) })
  $env:Path = (@($own) + $rest) -join $sep
  if ($IsLinux -or $IsMacOS) { $env:PATH = "$env:Path$sep$env:PATH" }   # only for the automated tests (Linux names it PATH)
}

# Download with three tries; a short pause between tries.
function Get-File($url, $to) {
  for ($i = 1; $i -le 3; $i++) {
    try { Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $to -TimeoutSec 600; return }
    catch {
      if ($i -eq 3) { Die "Could not download $url ($($_.Exception.Message)). Check the internet connection (and any company proxy), then run the install line again." }
      Info "Download failed, trying again ($i of 3)"; Start-Sleep -Seconds (5 * $i)
    }
  }
}
function Get-Text($url) {
  $t = Join-Path $env:TEMP ("ivc-" + [guid]::NewGuid().ToString('N') + '.txt')
  Get-File $url $t; $c = [IO.File]::ReadAllText($t); Remove-Item $t -Force; return $c
}
function Assert-Sha256($file, $want, $what) {
  $want = "$want".Trim().ToLower()
  if ($want -notmatch '^[0-9a-f]{64}$') { Die "No published checksum was found for $what, so it was not installed. Run the install line again later." }
  $got = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLower()
  if ($got -ne $want) { Die "$what failed its checksum (expected $want, got $got). The download is damaged or was changed; nothing was installed. Run the install line again." }
}
function Expand-Zip($zip, $to) {
  New-Item -ItemType Directory -Force -Path $to | Out-Null
  # tar.exe ships with Windows 10 1803+ and unpacks zip files much faster than Expand-Archive.
  if ($env:SystemRoot -and (Test-Path (Join-Path $env:SystemRoot 'System32\tar.exe'))) {
    & (Join-Path $env:SystemRoot 'System32\tar.exe') -xf $zip -C $to
    if ($LASTEXITCODE -eq 0) { return }
  }
  Expand-Archive -LiteralPath $zip -DestinationPath $to -Force
  if ($IsLinux -or $IsMacOS) { & chmod -R u+x $to }   # only for the automated tests, which run this on Linux
}
# One release of a GitHub project: the file matching $pattern and its SHA-256
# (GitHub's own "digest" for the file, or the checksum table in the release notes).
function Get-GithubAsset($repo, $pattern) {
  $rel = $null
  for ($i = 1; $i -le 3 -and -not $rel; $i++) {
    # The access key (when given) lifts GitHub's 60-requests-per-hour limit for shared office connections.
    $h = @{ 'User-Agent' = 'IshervonsAI-installer'; Accept = 'application/vnd.github+json' }
    if ($Token -and $GhApi -eq 'https://api.github.com') { $h['Authorization'] = "Bearer $Token" }
    try { $rel = Invoke-RestMethod -UseBasicParsing -Uri "$GhApi/repos/$repo/releases/latest" -Headers $h -TimeoutSec 60 }
    catch { if ($i -eq 3) { Die "Could not read the latest $repo release from GitHub ($($_.Exception.Message)). If it says 403 or rate limit, wait an hour and run the install line again." }; Start-Sleep -Seconds (5 * $i) }
  }
  $a = @($rel.assets | Where-Object { $_.name -match $pattern }) | Select-Object -First 1
  if (-not $a) { Die "The latest $repo release has no file matching $pattern. Report it at github.com/IshervonsAI/IVC/issues." }
  $sum = $null
  if ($a.PSObject.Properties['digest'] -and "$($a.digest)" -match '^sha256:([0-9a-fA-F]{64})$') { $sum = $Matches[1] }
  elseif ("$($rel.body)" -match ([regex]::Escape($a.name) + '[^0-9a-fA-F\r\n]*([0-9a-fA-F]{64})')) { $sum = $Matches[1] }
  return [pscustomobject]@{ Name = $a.name; Url = $a.browser_download_url; Sha = $sum; Tag = $rel.tag_name }
}

# Git for Windows keeps cmd\git.exe and bin\bash.exe at the top of its folder. Look at the folder itself
# and one level down, because a self-extractor may add a folder of its own (PortableGit).
function Find-GitRoot($root) {
  if (-not $root -or -not (Test-Path -LiteralPath $root)) { return $null }
  $cands = @($root) + @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
  foreach ($c in $cands) {
    if ((Test-Path -LiteralPath ([IO.Path]::Combine($c, 'cmd', 'git.exe'))) -and (Test-Path -LiteralPath ([IO.Path]::Combine($c, 'bin', 'bash.exe')))) { return $c }
  }
  return $null
}
# Files on disk are not proof: the program has to start and say its version.
function Test-GitRuns($root) {
  try {
    $o = & ([IO.Path]::Combine($root, 'cmd', 'git.exe')) --version 2>&1
    return ($LASTEXITCODE -eq 0 -and "$o" -match 'git version')
  } catch { return $false }
}
function Get-FolderSummary($d) {
  if (-not $d -or -not (Test-Path -LiteralPath $d)) { return 'missing' }
  $n = @(Get-ChildItem -LiteralPath $d -Force -ErrorAction SilentlyContinue | Select-Object -First 8 | ForEach-Object { $_.Name })
  if ($n.Count -eq 0) { return 'empty' }
  return ($n -join ', ')
}
# Unpacks into a staging folder, finds the Git folder wherever the unpacker put it, proves it runs, and only then moves it into place.
function Complete-GitInstall($stage, $others, $dest) {
  foreach ($c in @($stage) + @($others)) {
    $root = Find-GitRoot $c
    if (-not $root) { continue }
    if (Test-Path $dest) { Remove-Item -Recurse -Force $dest }
    Move-Item -LiteralPath $root -Destination $dest
    if (Test-GitRuns $dest) { return $true }
    Remove-Item -Recurse -Force $dest -ErrorAction SilentlyContinue
  }
  return $false
}
function Install-PortableGit {
  $pin = Pinned 'git'
  if ($pin) { $a = [pscustomobject]@{ Name = ($pin.Url -replace '^.*/', ''); Url = $pin.Url; Sha = $pin.Sha; Tag = $pin.Version } }
  else { $a = Get-GithubAsset 'git-for-windows/git' '^PortableGit-[0-9.]+(\.windows\.[0-9]+)?-64-bit\.7z\.exe$' }
  Info "Git for Windows $($a.Tag) (portable, about 60 MB) -> $Rt\git"
  $f = Join-Path $env:TEMP $a.Name
  Get-File $a.Url $f; Assert-Sha256 $f $a.Sha $a.Name
  $dest = Join-Path $Rt 'git'; $stage = Join-Path $Rt 'git.unpack'
  $default = Join-Path (Split-Path -Parent $f) 'PortableGit'   # where the self-extractor puts the files when it ignores the path it is given
  if ($IsLinux -or $IsMacOS) { & chmod +x $f }   # only for the automated tests, which run this on Linux
  $why = @(); $ok = $false
  # 7-Zip self-extractor: -y no questions, -gm2 no window, -InstallPath target (doubled backslashes).
  for ($try = 1; $try -le 2 -and -not $ok; $try++) {
    foreach ($d in @($stage, $dest, $default)) { if (Test-Path $d) { Remove-Item -Recurse -Force $d -ErrorAction SilentlyContinue } }
    New-Item -ItemType Directory -Force -Path $stage | Out-Null
    $p = Start-Process -FilePath $f -ArgumentList @('-y', '-gm2', ('-InstallPath="' + ($stage -replace '\\', '\\') + '"')) -Wait -PassThru
    $ok = Complete-GitInstall $stage @($default) $dest
    if (-not $ok) { $why += "self-extractor try $try exited $($p.ExitCode); $stage held: $(Get-FolderSummary $stage); $default held: $(Get-FolderSummary $default)" }
  }
  if (-not $ok) {
    # The self-extractor did not produce a Git that runs: use the same project's full archive (a plain .tar.bz2) instead.
    $script:SoftDie = $true
    try {
      Info "The Git self-extractor did not unpack here; trying Git for Windows' full archive instead (about 120 MB)."
      $b = Get-GithubAsset 'git-for-windows/git' '^Git-[0-9.]+(\.windows\.[0-9]+)?-64-bit\.tar\.bz2$'
      $tf = Join-Path $env:TEMP $b.Name
      Get-File $b.Url $tf; Assert-Sha256 $tf $b.Sha $b.Name
      foreach ($d in @($stage, $dest)) { if (Test-Path $d) { Remove-Item -Recurse -Force $d -ErrorAction SilentlyContinue } }
      New-Item -ItemType Directory -Force -Path $stage | Out-Null
      $tar = if ($env:SystemRoot -and (Test-Path (Join-Path $env:SystemRoot 'System32\tar.exe'))) { Join-Path $env:SystemRoot 'System32\tar.exe' } else { 'tar' }
      # Links the account may not create are reported by tar; what counts is a Git that runs.
      $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'   # Windows PowerShell 5.1 turns a native program's error text into a stop under 'Stop'
      try { $null = & $tar -xf $tf -C $stage 2>&1; $tcode = $LASTEXITCODE } finally { $ErrorActionPreference = $eap }
      Remove-Item $tf -Force -ErrorAction SilentlyContinue
      $ok = Complete-GitInstall $stage @() $dest
      if (-not $ok) { $why += "full archive: tar exited $tcode; $stage held: $(Get-FolderSummary $stage)" }
    } catch { $why += "full archive: $($_.Exception.Message)" } finally { $script:SoftDie = $false }
  }
  Remove-Item $f -Force -ErrorAction SilentlyContinue
  Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue
  if (-not $ok) { Die "Git for Windows could not be unpacked into $dest. What happened: $($why -join ' | '). Run the install line again; if it stops here again, send this message to feedback@ishervonsai.eu.org." }
}
function Install-PortableNode {
  $pin = Pinned 'node'
  if ($pin) { $url = $pin.Url; $want = $pin.Sha; $name = ($url -replace '^.*/', '') }
  else {
    $nsums = Get-Text "$NodeDist/SHASUMS256.txt"
    $line = ($nsums -split "`n" | Where-Object { $_ -match '\s(node-v[0-9.]+-win-x64\.zip)\s*$' } | Select-Object -First 1)
    if (-not $line) { Die "Could not find a Node.js 22 build for Windows at $NodeDist." }
    $want, $name = ($line.Trim() -split '\s+', 2); $url = "$NodeDist/$name"
  }
  Info "Node.js $($name -replace '^node-(v[0-9.]+)-.*$', '$1') (portable, about 30 MB) -> $Rt\node"
  $f = Join-Path $env:TEMP $name
  Get-File $url $f; Assert-Sha256 $f $want $name
  $tmp = Join-Path $Rt 'node.unpack'; if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
  Expand-Zip $f $tmp; Remove-Item $f -Force
  $dest = Join-Path $Rt 'node'; if (Test-Path $dest) { Remove-Item -Recurse -Force $dest }
  Move-Item (Join-Path $tmp ($name -replace '\.zip$', '')) $dest; Remove-Item -Recurse -Force $tmp
  if (-not (Test-Path (Join-Path $dest 'node.exe'))) { Die "Node.js could not be unpacked into $dest. Run the install line again." }
}
function Install-PortableUv {
  $name = 'uv-x86_64-pc-windows-msvc.zip'
  $pin = Pinned 'uv'
  if ($pin) { $url = $pin.Url; $want = $pin.Sha; $v = $pin.Version }
  else { $url = "$GhDl/astral-sh/uv/releases/latest/download/$name"; $want = ((Get-Text "$url.sha256").Trim() -split '\s+')[0]; $v = 'latest' }
  Info "uv $v (portable, about 20 MB) -> $Rt\uv"
  $f = Join-Path $env:TEMP $name
  Get-File $url $f; Assert-Sha256 $f $want $name
  $dest = Join-Path $Rt 'uv'; if (Test-Path $dest) { Remove-Item -Recurse -Force $dest }
  Expand-Zip $f $dest; Remove-Item $f -Force
  if (-not (Test-Path (Join-Path $dest 'uv.exe'))) { Die "uv could not be unpacked into $dest. Run the install line again." }
}
function Install-PrivatePython {
  Info "Python $PyVer (private copy managed by uv) -> $Rt\python"
  $env:UV_PYTHON_INSTALL_DIR = Join-Path $Rt 'python'
  $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
  & uv python install $PyVer 2>&1 | ForEach-Object { "    $_" } | Out-Host
  $code = $LASTEXITCODE
  $env:UV_PYTHON_PREFERENCE = 'only-managed'
  $py = (& uv python find --no-project $PyVer 2>$null | Select-Object -First 1)
  Remove-Item Env:UV_PYTHON_PREFERENCE -ErrorAction SilentlyContinue
  $ErrorActionPreference = $old
  if ($code -ne 0 -or -not $py -or -not (Test-Path "$py")) { Die "Python $PyVer could not be installed by uv (exit $code). Check the internet connection and run the install line again." }
  [IO.File]::WriteAllText((Join-Path $Rt 'python.dir'), (Split-Path -Parent "$py"))
}
function Test-NodeOk {
  if (-not (Have 'node')) { return $false }
  $nv = $null
  if (-not [version]::TryParse(((& node --version) -replace '^v', '').Trim(), [ref]$nv)) { return $false }
  # The AI gateway (OmniRoute 3.8.52) runs only on Node.js 22.22.2+ of the 22.x line or on 24+.
  return ($nv.Major -ge 24 -or ($nv.Major -eq 22 -and $nv -ge [version]'22.22.2'))
}
function Find-Bash {
  foreach ($p in @((Join-Path (Join-Path (Join-Path $Rt 'git') 'bin') 'bash.exe'), "$env:ProgramFiles\Git\bin\bash.exe", "$env:LOCALAPPDATA\Programs\Git\bin\bash.exe")) { if (Test-Path $p) { return $p } }
  return $null
}

Refresh-Path
Add-RuntimePath
if ((EnvOr 'IVC_NO_PREREQS' '') -ne '1') {
  Say 'Checking prerequisites (Git for Windows, Node.js 22+, Python 3, uv) - missing ones are downloaded into the IshervonsAI folder, no administrator rights needed'
  New-Item -ItemType Directory -Force -Path $Rt | Out-Null
  Load-Meta
  # IVC_FORCE_PRIVATE_TOOLS=1 (used by the release tests) ignores tools already on the computer.
  $force = (EnvOr 'IVC_FORCE_PRIVATE_TOOLS' '') -eq '1'
  if ($force -or -not (Have 'git') -or -not (Find-Bash)) { Install-PortableGit }
  if ($force -or -not (Test-NodeOk))     { Install-PortableNode }
  if ($force -or -not (Have 'uv'))       { Install-PortableUv }
  Add-RuntimePath
  if ($force -or -not (Test-RealPython)) { Install-PrivatePython; Add-RuntimePath }
  foreach ($c in @('git', 'node', 'npm', 'uv')) {
    if (-not (Have $c)) { Die "$c is still not available after installation. Close PowerShell, open a new one and run the install line again." }
  }
  if (-not (Test-NodeOk)) { Die "Node.js $(& node --version) is too old for the AI gateway (needs 22.22.2+ or 24+)." }
  if (-not (Find-Bash)) { Warn 'Git Bash was not found in the usual places; the platform will search PATH for bash.exe.' }
  Info ("git {0}; node {1}; uv {2}; python {3}" -f ((& git --version) -replace 'git version ', ''), (& node --version), ((& uv --version) -replace '^uv ', ''), ((& (Find-RealPython) --version 2>&1) -replace 'Python ', ''))
}

# --- 2. download -------------------------------------------------------------
Say 'Downloading the platform'
New-Item -ItemType Directory -Force -Path $Bin | Out-Null
try {
  Load-Meta
  # Keep the version being replaced, so IVC_ROLLBACK=1 can bring it back.
  if (Test-Path (Join-Path $Bin 'ivc.exe')) {
    $prev = Join-Path $Root 'previous'; New-Item -ItemType Directory -Force -Path $prev | Out-Null
    foreach ($n in @('ivc.exe', 'ivc-installer.exe')) { if (Test-Path (Join-Path $Bin $n)) { Copy-Item (Join-Path $Bin $n) $prev -Force } }
  }
  foreach ($name in @('ivc', 'ivc-installer')) {
    $asset = "$name-windows-amd64.exe"
    Info "$asset (about 10 MB)"
    $file = Join-Path $tmp $asset
    try { Fetch $asset $file } catch { Die "Could not download $asset from $dl. Check your internet connection and run the command again." }
    if (-not $sums.ContainsKey($asset)) { Die "$asset is not listed in SHA256SUMS." }
    $got = (Get-FileHash $file -Algorithm SHA256).Hash.ToLower()
    if ($got -ne $sums[$asset]) { Die "Checksum mismatch for $asset. The download is corrupt or tampered with; nothing was installed." }
    Stop-Platform
    Copy-Item $file (Join-Path $Bin "$name.exe") -Force
    try { Unblock-File (Join-Path $Bin "$name.exe") -ErrorAction SilentlyContinue } catch { }
  }
  # Extras: WhatsApp gateway kit, remote-access scripts, guides -> $Root\kit
  try {
    $extras = Join-Path $tmp 'extras.zip'
    Fetch 'ivc-extras.zip' $extras
    $got = (Get-FileHash $extras -Algorithm SHA256).Hash.ToLower()
    if ($sums.ContainsKey('ivc-extras.zip') -and $got -eq $sums['ivc-extras.zip']) {
      $unpacked = Join-Path $tmp 'extras'
      Expand-Archive $extras -DestinationPath $unpacked -Force
      Remove-Item (Join-Path $Root 'kit') -Recurse -Force -ErrorAction SilentlyContinue
      Move-Item (Join-Path $unpacked 'ivc-extras') (Join-Path $Root 'kit')
      Info ("Manuals and extras (user manual, WhatsApp kit, remote access): " + (Join-Path $Root 'kit'))
    } else { Warn 'extras checksum mismatch; skipped (the platform itself is unaffected)' }
  } catch { Warn 'extras not available in this release; skipped' }
} finally {
  Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
# The key has done its job. Forget it, so that nothing started below (the
# platform installer, the platform itself, the tools it runs) inherits it.
Remove-Item Env:IVC_TOKEN -ErrorAction SilentlyContinue
$Token = ''

if ((EnvOr 'IVC_DOWNLOAD_ONLY' '') -eq '1') {
  Info "Downloaded and verified into $Bin. Stopping here because IVC_DOWNLOAD_ONLY=1."
  return
}
Info ("Verified and installed: " + (& (Join-Path $Bin 'ivc.exe') version))

# The platform's bin folder goes FIRST so its python3 shim wins over the Store stub,
# then its private runtimes, then where npm and uv put the tools they install.
$npmGlobal = Join-Path $env:APPDATA 'npm'
$uvTools = Join-Path $env:USERPROFILE '.local\bin'
foreach ($d in @($npmGlobal, $uvTools)) { New-Item -ItemType Directory -Force -Path $d -ErrorAction SilentlyContinue | Out-Null }
$own = @($Bin) + @(Runtime-Dirs) + @($npmGlobal, $uvTools)
Set-UserPath $own
Refresh-Path
if ((EnvOr 'IVC_NO_PREREQS' '') -ne '1') { Write-Python3Shim }

# --- 3. platform installer ---------------------------------------------------
Say 'Running the platform installer (36 steps; usually 20 to 40 minutes)'
$log = Join-Path $Root 'install.log'
Info "Full log: $log"
$env:IVC_ROOT = $Root
# In Windows PowerShell 5.1 a line that a program writes to its error stream
# becomes a script-stopping error while ErrorActionPreference is 'Stop'. The
# installer reports problems there, so relax the setting for this one call and
# turn every line back into plain text; its exit code is what decides.
$prevEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
try {
  & (Join-Path $Bin 'ivc-installer.exe') -install -profile cloud -root $Root `
    -binary (Join-Path $Bin 'ivc.exe') -app-url "http://127.0.0.1:$Port" 2>&1 |
    ForEach-Object { "$_" } | Tee-Object -FilePath $log
  $rc = $LASTEXITCODE
} finally { $ErrorActionPreference = $prevEap }
if ($rc -ne 0) {
  # A short report on the Desktop, so a person who cannot read the screen in time still has something to send.
  try {
    $report = Join-Path ([Environment]::GetFolderPath('Desktop')) 'IshervonsAI-install-problem.txt'
    $src = Join-Path $Root 'PlatformEngine\Logs\install-detail.log'
    if (Test-Path $src) { Get-Content $src -Tail 400 | Set-Content -Path $report -Encoding UTF8; Info "A short report was saved on your Desktop: IshervonsAI-install-problem.txt. Send it to support." }
  } catch { }
  Die "The platform installer stopped (exit $rc). The reason is printed above; the full details are in $Root\PlatformEngine\Logs\install-detail.log."
}
# The portable tools the platform installer downloaded (ffmpeg, Pandoc, Go,
# cloudflared...) go on the user PATH too, so every new window finds them.
$ptools = Join-Path $Root 'PlatformEngine\Runtime\tools\paths.txt'
$extra = @(Join-Path $Root 'PlatformEngine\Runtime\bin')
if (Test-Path $ptools) { $extra += @(Get-Content $ptools | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
$own = @($own) + @($extra | Where-Object { Test-Path $_ })
Set-UserPath $own
Refresh-Path
Write-Text $PortFile "$Port" ([Text.Encoding]::ASCII)
Write-Text $ModeFile ($(if ($Team) { 'team' } else { 'single' })) ([Text.Encoding]::ASCII)
if (-not (Test-Path $Engine)) { $Engine = Join-Path $Bin 'ivc.exe' }

# --- 4. start + login start-up ----------------------------------------------
if ((EnvOr 'IVC_NO_START' '') -ne '1') {
  Say 'Starting the platform and adding it to your Startup folder'
  Stop-Platform
  $logs = Join-Path $Root 'PlatformEngine\Logs'
  New-Item -ItemType Directory -Force -Path $logs | Out-Null
  # A hidden launcher (no console window) that sets the root and starts the server.
  $vbs = @"
Set sh = CreateObject("WScript.Shell")
sh.Environment("Process")("IVC_ROOT") = "$Root"
sh.Environment("Process")("PATH") = "$($own -join ';');" & sh.ExpandEnvironmentStrings("%PATH%")
sh.Run """$Engine"" $ServeArgs", 0, False
"@
  Write-Text $Startup $vbs $EncVbs
  Start-Process -FilePath 'wscript.exe' -ArgumentList "`"$Startup`"" -WindowStyle Hidden

  Info "Waiting for the platform to answer on port $Port (the first start can take up to 5 minutes)"
  $up = $false
  $deadline = (Get-Date).AddMinutes(5)
  while ((Get-Date) -lt $deadline) {
    try { Invoke-WebRequest -UseBasicParsing "http://127.0.0.1:$Port/api/health" -TimeoutSec 2 | Out-Null; $up = $true; break }
    catch { Start-Sleep -Seconds 1 }
  }
  if (-not $up) { Die "The platform did not answer within 5 minutes. Restart the computer, wait a few minutes, then open http://127.0.0.1:$Port . If it still does not open, attach $log to an issue at github.com/IshervonsAI/IVC/issues." }
  # One-click helpers: Start and Check on the Desktop; Stop in the install folder.
  try {
    $desktop = [Environment]::GetFolderPath('Desktop')
    $stop = "@echo off`ntaskkill /IM ivc.exe /F >nul 2>&1`necho IshervonsAI VC stopped. Double-click Start IshervonsAI on the Desktop, or restart Windows, to start it again.`npause`n"
    Write-Text (Join-Path $Root 'Stop IshervonsAI.bat') $stop $EncBat
    # Start helper: starts the platform only if it is not already running,
    # waits until it answers, then opens the browser.
    $vbsArg = $Startup.Replace("'", "''")
    $startPs1 = @"
`$u = 'http://127.0.0.1:$Port'
function Test-Up { try { Invoke-WebRequest -UseBasicParsing (`$u + '/api/health') -TimeoutSec 2 | Out-Null; return `$true } catch { return `$false } }
if (-not (Test-Up)) {
  Write-Host 'Starting IshervonsAI VC. This can take up to 5 minutes. Please wait...'
  Start-Process -FilePath 'wscript.exe' -ArgumentList '"$vbsArg"' -WindowStyle Hidden
  `$deadline = (Get-Date).AddMinutes(5)
  while ((Get-Date) -lt `$deadline -and -not (Test-Up)) { Start-Sleep -Seconds 1 }
}
if (Test-Up) { Start-Process `$u }
else {
  Write-Host 'It did not start. Double-click IshervonsAI Doctor on the Desktop: it finds the problem and fixes it.'
  Read-Host 'Press Enter to close'
}
"@
    Write-Text (Join-Path $Root 'Start IshervonsAI.ps1') $startPs1 $EncPs1
    $startBat = "@echo off`ntitle IshervonsAI VC`npowershell -NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path $Root 'Start IshervonsAI.ps1')`"`n"
    Write-Text (Join-Path $Root 'Start IshervonsAI.bat') $startBat $EncBat
    Copy-Item (Join-Path $Root 'Start IshervonsAI.bat') (Join-Path $desktop 'Start IshervonsAI.bat') -Force
    $checkBat = "@echo off`ntitle IshervonsAI VC - Check`nset `"IVC_ROOT=$Root`"`nset `"PATH=$($own -join ';');%PATH%`"`n`"$(Join-Path $Bin 'ivc.exe')`" check -port $Port`necho.`npause`n"
    Write-Text (Join-Path $Root 'Check IshervonsAI.bat') $checkBat $EncBat
    Copy-Item (Join-Path $Root 'Check IshervonsAI.bat') (Join-Path $desktop 'Check IshervonsAI.bat') -Force
    # IshervonsAI Doctor: checks every part and fixes what it can by itself.
    $doctorBat = "@echo off`ntitle IshervonsAI Doctor`nset `"IVC_ROOT=$Root`"`nset `"PATH=$($own -join ';');%PATH%`"`n`"$(Join-Path $Bin 'ivc.exe')`" doctor -port $Port`necho.`npause`n"
    Write-Text (Join-Path $Root 'IshervonsAI Doctor.bat') $doctorBat $EncBat
    Copy-Item (Join-Path $Root 'IshervonsAI Doctor.bat') (Join-Path $desktop 'IshervonsAI Doctor.bat') -Force
  } catch { Warn "Could not create the Desktop shortcut (the app still works: open http://127.0.0.1:$Port)." }
  Start-Process "http://127.0.0.1:$Port"
}

Say 'Installed'
Write-Host "    Open:            http://127.0.0.1:$Port              (Builder - type or say what you need)"
Write-Host "                     http://127.0.0.1:$Port/controlroom  (Control Room - progress and checks)"
if ($Team) { Write-Host "    Team mode:       FIRST open the address above and create your organisation (name, email, password). Then click 'Team & sharing' (bottom right) to add colleagues." }
Write-Host '    Next step:       get free keys (list below), then paste them all into Gini or the Builder box'
try { & (Join-Path $Bin 'ivc.exe') free-keys } catch { }
Write-Host "    Check it works:  double-click  Check IshervonsAI  on your Desktop (plain-English report)"
Write-Host "    Something wrong: double-click  IshervonsAI Doctor  on your Desktop (finds and fixes problems by itself)"
Write-Host ("    Manuals:         " + (Join-Path $Root 'kit\docs') + "   (Installation, User and Test manuals)")
Write-Host ("    Uninstall:       double-click  " + (Join-Path $Root 'kit\UNINSTALL-Windows.bat'))
