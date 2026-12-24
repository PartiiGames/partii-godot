# The native tests on Windows, headless: no window opens. From the repo's folder, in PowerShell 7:
#   tests/native/windows.ps1 -Dll <partii_godot.windows.x86_64.dll> -Sha256 <its sha256>
# Passes: "PASS" for each of the three, then "ALL PASS", exit 0. It talks to Partii's staging as a new guest, with the
# test game's publishable key that is in these tests. Only pass or fail and the checks' names are printed: no player,
# room code or other output, as the log may be public.
param([Parameter(Mandatory)] [string] $Dll, [Parameter(Mandatory)] [string] $Sha256)
$ErrorActionPreference = "Stop"
$zipSha512 = "3b2f0b4b3c490cb1a78db8fd2afc924412edab996b436c08e38957388976e9dfaf203cb50a8916036bc810f68da3dd6b9f16561e6549062ef225b4a97877081b"
if ((Get-FileHash $Dll -Algorithm SHA256).Hash -ne $Sha256) { Write-Output "FAIL: not the library that was asked for"; exit 1 }

$tmp = Join-Path ([IO.Path]::GetTempPath()) "partii-godot-test"
Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
New-Item $tmp -ItemType Directory | Out-Null
$ProgressPreference = "SilentlyContinue"
Invoke-WebRequest "https://github.com/godotengine/godot/releases/download/4.6-stable/Godot_v4.6-stable_win64.exe.zip" -OutFile "$tmp/godot.zip"
if ((Get-FileHash "$tmp/godot.zip" -Algorithm SHA512).Hash -ne $zipSha512) { Write-Output "FAIL: not Godot's own zip"; exit 1 }
Expand-Archive "$tmp/godot.zip" "$tmp/godot"
$godot = "$tmp/godot/Godot_v4.6-stable_win64_console.exe"

New-Item addons/partii/bin -ItemType Directory -Force | Out-Null
Copy-Item native/partii.gdextension addons/partii/
Copy-Item $Dll addons/partii/bin/partii_godot.windows.x86_64.dll
$env:PARTII_NO_KEYCHAIN = "1"

# Runs Godot with a cap; its output goes to a file, never to the log.
function Godot([int] $seconds, [string[]] $more) {
  $p = Start-Process $godot -ArgumentList (@("--headless", "--path", ".") + $more) -PassThru -NoNewWindow -RedirectStandardOutput "$tmp/out.txt" -RedirectStandardError "$tmp/err.txt"
  $null = $p.Handle
  if (-not $p.WaitForExit($seconds * 1000)) { $p.Kill($true); return "cap" }
  return $p.ExitCode
}
# Godot's first import with a new native library can crash at its end (4.6, on Linux too): the next ones are fine.
foreach ($i in 1..3) { $code = Godot 100 @("--import") }
Write-Output "import: exit $code"

$failed = 0
foreach ($t in "native/gdext_test", "native/autoload_test", "compat/old_game") {
  $code = Godot 140 @("res://tests/$t.tscn")
  $line = Get-Content "$tmp/out.txt" | Where-Object { $_ -match '^PROBE \{.*"ev":"result"' } | Select-Object -Last 1
  $r = if ($line) { $line.Substring(6) | ConvertFrom-Json } else { $null }
  if ($code -eq 0 -and $r -and $r.pass) { Write-Output "PASS $t"; continue }
  $failed++
  $no = if ($r) { ($r.checks.PSObject.Properties | Where-Object { $_.Value -is [bool] -and -not $_.Value }).Name -join ", " } else { "no result" }
  Write-Output "FAIL ${t}: exit $code; false: $no"
  # Godot's own words about the library, and nothing else of its output.
  Select-String -Path "$tmp/out.txt", "$tmp/err.txt" -Pattern "GDExtension|dynamic library|entry point|entry symbol" | ForEach-Object { $_.Line.Trim() } | Select-Object -Unique -First 5 | ForEach-Object { Write-Output "  $_" }
}
if ($failed) { Write-Output "$failed failed"; exit 1 }
Write-Output "ALL PASS"
