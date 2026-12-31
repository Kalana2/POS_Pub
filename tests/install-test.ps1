# Installs the setup file on a Windows machine with nothing else and checks PLAN step 10 (run in CI, as administrator):
# the service runs as its own account and answers, the data folder is locked, a shop made on the old version is kept and
# encrypted by the update (v0.11), a database that cannot be encrypted brings the old version back, recover-key works,
# installing again keeps the shop and backs up the database first, the service comes back after a restart, and
# uninstalling keeps the data. $OldSetup is the last version before encryption, 0.10.2.
param([Parameter(Mandatory)] [string] $Setup, [Parameter(Mandatory)] [string] $OldSetup)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$data = Join-Path $env:ProgramData 'POS'
$app = Join-Path ${env:ProgramFiles} 'Restaurant POS'
$base = 'http://127.0.0.1:3000'

function Check([bool] $ok, [string] $what) {
  if (-not $ok) {
    Write-Host "FAIL $what"
    # The service keeps its own logs open, so they are read with sharing allowed.
    $logs = @(Get-ChildItem (Join-Path $data 'logs') -File -ErrorAction SilentlyContinue) + @(Get-ChildItem $env:TEMP -Filter 'pos-install-*.log' -File)
    foreach ($file in $logs) {
      Write-Host "--- $($file.FullName)"
      try {
        $stream = [IO.File]::Open($file.FullName, 'Open', 'Read', 'ReadWrite')
        try { (New-Object IO.StreamReader($stream)).ReadToEnd() -split "`n" | Select-Object -Last 40 | ForEach-Object { Write-Host $_ } } finally { $stream.Dispose() }
      } catch { Write-Host "cannot read: $_"; icacls $file.FullName | Write-Host }
    }
    exit 1
  }
  Write-Host "PASS $what"
}
# A silent setup takes the recovery passphrase from here (pos.iss); 0.10.2 ignores it.
$passphrase = 'smoke test recovery phrase'
$env:POS_RECOVERY_PASSPHRASE = $passphrase
function Install([string] $log, [string] $file = $Setup) {
  Write-Host "installing $(Split-Path -Leaf $file) ($log)"
  $p = Start-Process -FilePath $file -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=$log" -PassThru
  # A setup that hangs must fail here with its logs, not run into the job's time limit with none.
  if (-not $p.WaitForExit(600000)) { Get-CimInstance Win32_Process | Where-Object { $_.Name -match 'node|powershell|POS-Setup|is-|pos-service' } | ForEach-Object { Write-Host "running: $($_.ProcessId) $($_.CommandLine)" } }
  Check ($p.HasExited) 'the setup finishes within 10 minutes'
  if ($p.ExitCode -ne 0) { Get-CimInstance Win32_Process -Filter "Name='node.exe'" | ForEach-Object { Write-Host "node: $($_.ProcessId) parent $($_.ParentProcessId) $($_.ExecutablePath) $($_.CommandLine)" } }
  Check ($p.ExitCode -eq 0) "setup exit code $($p.ExitCode)"
}
# One browser-like session, so the device cookie from the setup is sent again, as the cashier screen does.
$web = New-Object Microsoft.PowerShell.Commands.WebRequestSession
function Api([string] $method, [string] $path, $body) {
  $json = if ($null -ne $body) { $body | ConvertTo-Json -Compress } else { $null }
  Invoke-RestMethod -Method $method -Uri "$base$path" -ContentType 'application/json' -Body $json -TimeoutSec 10 -WebSession $web
}
function Test-PlainDatabase([string] $file) {
  $bytes = New-Object byte[] 16
  $stream = [IO.File]::Open($file, 'Open', 'Read', 'ReadWrite') # the POS may have it open
  try { $read = $stream.Read($bytes, 0, 16) } finally { $stream.Dispose() }
  return $read -eq 16 -and [Text.Encoding]::ASCII.GetString($bytes, 0, 15) -eq 'SQLite format 3'
}
function Stop-Pos {
  Write-Host 'stopping the service'
  Stop-Service -Name 'pos' -Force
  (Get-Service -Name 'pos').WaitForStatus('Stopped', [TimeSpan]::FromSeconds(60))
}
$database = Join-Path $data 'pos.db'
function Wait-Pos {
  for ($i = 0; $i -lt 30; $i++) { try { if ((Invoke-WebRequest -UseBasicParsing -TimeoutSec 5 "$base/api/brand").StatusCode -eq 200) { return $true } } catch { Start-Sleep 2 } }
  return $false
}

Write-Host "running as $([Security.Principal.WindowsIdentity]::GetCurrent().Name), elevated: $(([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))"
# As a cashier could before the setup: a data folder and a database file that everyone may open. The setup must take them over.
New-Item -ItemType Directory -Force -Path $data | Out-Null
Set-Content -Path (Join-Path $data 'pos.db') -Value '' -NoNewline
icacls $data /grant '*S-1-1-0:(OI)(CI)F' | Out-Null
icacls (Join-Path $data 'pos.db') /inheritance:r /grant '*S-1-1-0:F' | Out-Null
# ---------- The last version before encryption, with a shop in it ----------
Install (Join-Path $env:TEMP 'pos-install-0.log') $OldSetup
Check (Wait-Pos) 'the old version answers'
$created = Api 'POST' '/api/setup' @{ restaurantName = 'Smoke Test Cafe'; adminName = 'Nimal'; pin = '482913' }
Check ($null -ne $created) 'a shop can be set up on the old version'
Check (Test-PlainDatabase $database) 'the old version keeps the database unencrypted'

# ---------- A database that cannot be encrypted: the update goes back to the old version and its database ----------
Stop-Pos
$keep = Join-Path $env:TEMP 'pos-real-db'
New-Item -ItemType Directory -Force -Path $keep | Out-Null
foreach ($name in 'pos.db', 'pos.db-wal', 'pos.db-shm') { if (Test-Path (Join-Path $data $name)) { Copy-Item -Force (Join-Path $data $name) $keep } }
[byte[]] $junk = [Text.Encoding]::ASCII.GetBytes("SQLite format 3`0") + [byte[]]::new(4080)
[IO.File]::WriteAllBytes($database, $junk)
foreach ($name in 'pos.db-wal', 'pos.db-shm') { Remove-Item -Force -ErrorAction SilentlyContinue (Join-Path $data $name) }
$junkHash = (Get-FileHash $database).Hash
Install (Join-Path $env:TEMP 'pos-install-1.log')
Check ((Get-Content (Join-Path $app 'app\package.json') -Raw | ConvertFrom-Json).version -eq '0.10.2') 'a database that cannot be encrypted brings the old version back'
Check ((Get-FileHash $database).Hash -eq $junkHash) 'and puts its database back as it was'
Check ((Get-Content (Join-Path $data 'logs\install.log') -Raw) -match 'could not be encrypted') 'the install log says why'
Stop-Pos
foreach ($name in 'pos.db', 'pos.db-wal', 'pos.db-shm') { Remove-Item -Force -ErrorAction SilentlyContinue (Join-Path $data $name) }
Copy-Item -Force (Join-Path $keep '*') $data
Start-Service -Name 'pos'
Check (Wait-Pos) 'the old version answers again with the real shop'

# ---------- The update: the shop is kept and encrypted ----------
Install (Join-Path $env:TEMP 'pos-install-2.log')
$service = Get-CimInstance Win32_Service -Filter "Name='pos'"
Check ($null -ne $service -and $service.State -eq 'Running') 'the service runs after the first install'
Check ($service.StartMode -eq 'Auto') 'the service starts with Windows'
Check ($service.StartName -eq 'NT SERVICE\pos') "the service runs as its own account ($($service.StartName))"
Check (Wait-Pos) 'the POS answers on this PC'
Check ((Invoke-WebRequest -UseBasicParsing "$base/").Content -match '<div id="root">') 'the cashier screen is served'
Check (-not (Test-Path (Join-Path $app 'tools')) -and -not (Get-ChildItem $app -Recurse -Filter 'make-licence*' -ErrorAction SilentlyContinue)) 'the licence key tool is not in the setup'
$desktop = [Environment]::GetFolderPath('CommonDesktopDirectory')
$link = Join-Path $desktop 'Restaurant POS.lnk'
Check (Test-Path $link) 'the desktop link is there'
Check (-not (Test-Path (Join-Path $desktop 'Restaurant POS.url'))) 'the old browser link is gone'
$shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($link)
Check ($shortcut.TargetPath -match 'msedge\.exe$' -and (Test-Path $shortcut.TargetPath)) "the desktop link opens Edge ($($shortcut.TargetPath))"
Check ($shortcut.Arguments -eq '--app=http://localhost:3000/ --start-fullscreen') "the desktop link opens the POS full screen ($($shortcut.Arguments))"
Check (($shortcut.IconLocation -match 'pos\.ico') -and (Test-Path (Join-Path $app 'pos.ico'))) "the desktop link shows the Auxin Labs icon ($($shortcut.IconLocation))"
Check (Test-Path (Join-Path ([Environment]::GetFolderPath('CommonPrograms')) 'Restaurant POS.lnk')) 'the Start menu link is there'

# At log-in: the Startup link runs open-pos.ps1, which waits for the POS and opens it full screen in Edge. Run it as Windows would.
$startup = Join-Path ([Environment]::GetFolderPath('CommonStartup')) 'Restaurant POS.lnk'
Check (Test-Path $startup) 'the POS opens by itself at every log-in (Startup link)'
$atLogin = (New-Object -ComObject WScript.Shell).CreateShortcut($startup)
Check ($atLogin.Arguments -match 'open-pos\.ps1' -and (Test-Path (Join-Path $app 'open-pos.ps1'))) "the Startup link runs open-pos.ps1 ($($atLogin.Arguments))"
Get-Process msedge -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Process -FilePath $atLogin.TargetPath -ArgumentList $atLogin.Arguments
$edgeRuns = $null
foreach ($i in 1..30) {
  Start-Sleep -Seconds 2
  $edgeRuns = Get-CimInstance Win32_Process -Filter "Name='msedge.exe'" | Where-Object { $_.CommandLine -match '--app=http://localhost:3000/' -and $_.CommandLine -match '--start-fullscreen' } | Select-Object -First 1
  if ($edgeRuns) { break }
}
Check ($null -ne $edgeRuns) 'at log-in Edge opens the POS as a full-screen app window'
# The window itself: as big as the screen. A CI machine may have no visible desktop, so this is reported, not required.
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public static class PosWindow {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);
}
"@
Start-Sleep -Seconds 8
$screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$window = Get-Process msedge -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
if ($window) {
  $rect = New-Object PosWindow+RECT
  [void][PosWindow]::GetWindowRect($window.MainWindowHandle, [ref]$rect)
  Write-Host "POS window '$($window.MainWindowTitle)': $($rect.Right - $rect.Left) x $($rect.Bottom - $rect.Top) on a $($screen.Width) x $($screen.Height) screen"
  try {
    $shot = New-Object System.Drawing.Bitmap $screen.Width, $screen.Height
    [System.Drawing.Graphics]::FromImage($shot).CopyFromScreen($screen.Location, [System.Drawing.Point]::Empty, $screen.Size)
    $shot.Save((Join-Path $env:RUNNER_TEMP 'pos-at-login.png'))
    Write-Host 'Screenshot saved for the CI artifact'
  } catch { Write-Host "No screenshot: $($_.Exception.Message)" }
} else { Write-Host 'Edge has no visible window here (no desktop session); the process check above passed' }
Get-Process msedge -ErrorAction SilentlyContinue | Stop-Process -Force

$sid = ((sc.exe showsid pos) -match 'SERVICE SID:' | Select-Object -First 1) -replace '.*SERVICE SID:\s*', ''
$sidOf = { param($rule) $rule.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value }
$acl = (Get-Acl $data).Access | ForEach-Object { & $sidOf $_ }
Check (-not ($acl -contains 'S-1-5-32-545') -and -not ($acl -contains 'S-1-1-0') -and -not ($acl -contains 'S-1-5-11')) "ordinary users cannot open the data folder ($($acl -join ', '))"
Check ($acl -contains $sid -and -not ($acl -contains 'S-1-5-19')) "only the service's own account can use the data folder"
$owner = { param($path) (Get-Acl $path).GetOwner([Security.Principal.SecurityIdentifier]).Value }
Check ((& $owner $data) -eq 'S-1-5-32-544') "administrators own the data folder ($(& $owner $data))"
$dbRules = (Get-Acl (Join-Path $data 'pos.db')).Access
Check (-not ($dbRules | Where-Object { -not $_.IsInherited }) -and -not ($dbRules | Where-Object { (& $sidOf $_) -eq 'S-1-1-0' })) 'a database file made before the setup keeps only the locked rules'

Check (Test-Path $database) 'the database is in ProgramData\POS'
Check (-not (Test-PlainDatabase $database)) 'the update encrypted the database'
Check ((Test-Path (Join-Path $data 'db.key')) -and (Test-Path (Join-Path $data 'recovery.key'))) 'the key and its recovery copy are in the data folder'
Check ((& $owner (Join-Path $data 'db.key')) -eq 'S-1-5-32-544' -and (& $owner (Join-Path $data 'recovery.key')) -eq 'S-1-5-32-544') 'administrators own the key files, so the next setup keeps them'
$names = @(Api 'GET' '/api/login/names' $null)
Check ($names.Count -ge 1 -and $names[0].name -eq 'Nimal') 'the shop made on the old version is there after the update'
$licence = Api 'GET' '/api/licence' $null
Check ($licence.state -eq 'trial' -and $licence.shopCode -match '^[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{2}$' -and $licence.daysLeft -ge 1) "the updated shop starts its free trial ($($licence.state), $($licence.daysLeft) days, shop code $($licence.shopCode))"
$plain = @(Get-ChildItem -Force -Recurse -Filter 'pos.db' (Join-Path $data 'backups') | Where-Object { Test-PlainDatabase $_.FullName })
Check ($plain.Count -eq 0) "no unencrypted copy is left in backups ($($plain.FullName -join ', '))"

# ---------- recover-key: a new Windows cannot open db.key; the owner's passphrase puts it back ----------
# The passphrase goes in POS_RECOVERY_PASSPHRASE (set above); typing it is tested in test/dbkey.test.ts.
Stop-Pos
Remove-Item -Force (Join-Path $data 'db.key')
$env:POS_DATABASE = $database
$ErrorActionPreference = 'Continue'
$out = $null | & (Join-Path $app 'node\node.exe') (Join-Path $app 'app\dist\db-key.js') recover 2>&1
$recovered = $LASTEXITCODE -eq 0
$ErrorActionPreference = 'Stop'
Check $recovered "recover-key puts the key back with the passphrase ($out)"
Start-Service -Name 'pos'
Check (Wait-Pos) 'the POS answers with the recovered key'
$names = @(Api 'GET' '/api/login/names' $null)
Check ($names.Count -ge 1 -and $names[0].name -eq 'Nimal') 'the shop is there with the recovered key'

# Our team adds the Turso settings to pos-service.xml at the shop; installing again must keep them.
$config = Join-Path $app 'pos-service.xml'
Set-Content -Path (Join-Path $data 'turso-key') -Value 'not-a-real-key' -Encoding ASCII
$xml = Get-Content $config -Raw
$xml = $xml.Replace('<env name="NODE_ENV" value="production" />', '<env name="NODE_ENV" value="production" /><env name="POS_TURSO_URL" value="file:///C:/ProgramData/POS/turso-copy.db" /><env name="POS_TURSO_KEY_FILE" value="%ProgramData%\POS\turso-key" />')
Set-Content -Path $config -Value $xml -Encoding UTF8
Restart-Service -Name 'pos' -Force
Check (Wait-Pos) 'the POS answers with the Turso settings added'

Install (Join-Path $env:TEMP 'pos-install-3.log')
Check (-not ((Get-Content (Join-Path $data 'logs\install.log') -Raw) -match 'removed (db|recovery)\.key')) 'installing again keeps the key files'
$kept = Get-Content $config -Raw
Check ($kept.Contains('POS_TURSO_URL') -and $kept.Contains('POS_TURSO_KEY_FILE')) 'installing again keeps the Turso settings'
Check (Wait-Pos) 'the POS answers after installing again'
$names = @(Api 'GET' '/api/login/names' $null)
Check ($names.Count -ge 1 -and $names[0].name -eq 'Nimal') 'the shop is still there after installing again'
Check (@(Get-ChildItem (Join-Path $data 'backups') -Directory).Count -ge 1) 'the database was backed up before installing again'
Check (-not (Test-Path "$app.previous")) 'the copy of the old version is removed once the new one works'

Restart-Service -Name 'pos' -Force
Check (Wait-Pos) 'the POS answers after the service restarts'
Stop-Process -Name 'node' -Force
Start-Sleep -Seconds 15
Check (Wait-Pos) 'the POS comes back by itself after a crash'

$p = Start-Process -FilePath (Join-Path $app 'unins000.exe') -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART' -Wait -PassThru
Check ($p.ExitCode -eq 0) 'uninstall finishes'
Check ($null -eq (Get-Service -Name 'pos' -ErrorAction SilentlyContinue)) 'the service is removed'
Check (Test-Path (Join-Path $data 'pos.db')) 'uninstalling keeps the database'
Check (-not (Test-Path $link)) 'uninstalling removes the desktop link'
Check (-not (Test-Path $startup)) 'uninstalling removes the Startup link'
Write-Host 'All checks passed'
