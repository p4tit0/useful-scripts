#Requires -RunAsAdministrator
<#
.SYNOPSIS
  Downloads an installer from a web page using Edge while all other programs are
  blocked from the network by Windows Firewall. Restores the firewall afterwards.
.PARAMETER Url
  Page that offers the download (e.g. a Bitdefender Central install link).
#>
param(
  [Parameter(Mandatory = $true)][string]$Url
)

$edge = "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe"
if (-not (Test-Path $edge)) { $edge = "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe" }
if (-not (Test-Path $edge)) { Write-Error "Microsoft Edge was not found."; return }

$svc  = "$env:SystemRoot\System32\svchost.exe"
$dl   = Join-Path $env:TEMP "bd_dl"
$prof = Join-Path $env:TEMP "bd_prof"
New-Item -ItemType Directory -Force $dl | Out-Null

function Send-Cdp($ws, $id, $method, $params) {
  $json = @{ id = $id; method = $method; params = $params } | ConvertTo-Json -Depth 6 -Compress
  $seg  = [System.ArraySegment[byte]]::new([Text.Encoding]::UTF8.GetBytes($json))
  $ws.SendAsync($seg, 'Text', $true, [Threading.CancellationToken]::None).Wait()
}

$backup = Get-NetFirewallProfile | Select-Object Name, Enabled, DefaultOutboundAction
$proc = $null
$file = $null
try {
  Write-Host "Enabling network adapters..."
  Get-NetAdapter | Where-Object Status -eq 'Disabled' | Enable-NetAdapter -Confirm:$false

  Write-Host "Blocking all outbound traffic except Edge and DNS..."
  Set-NetFirewallProfile -Profile Domain,Private,Public -Enabled True -DefaultOutboundAction Block
  New-NetFirewallRule -DisplayName "TMP-edge" -Direction Outbound -Program $edge -Action Allow -Profile Any | Out-Null
  New-NetFirewallRule -DisplayName "TMP-dns" -Direction Outbound -Program $svc -Protocol UDP -RemotePort 53 -Action Allow -Profile Any | Out-Null
  Start-Sleep 3

  Write-Host "Starting Edge with a clean temporary profile..."
  $proc = Start-Process $edge -PassThru -ArgumentList `
    "--remote-debugging-port=9222", "--remote-allow-origins=*", "--user-data-dir=`"$prof`"", "--no-first-run", "about:blank"
  Start-Sleep 5

  $page = Invoke-RestMethod http://127.0.0.1:9222/json | Where-Object type -eq 'page' | Select-Object -First 1
  $ws = [System.Net.WebSockets.ClientWebSocket]::new()
  $ws.ConnectAsync([uri]$page.webSocketDebuggerUrl, [Threading.CancellationToken]::None).Wait()

  Send-Cdp $ws 1 "Browser.setDownloadBehavior" @{ behavior = "allow"; downloadPath = $dl }
  Write-Host "Opening the download page..."
  Send-Cdp $ws 2 "Page.navigate" @{ url = $Url }
  Start-Sleep 10

  $js = "(()=>{const b=[...document.querySelectorAll('button,a')].find(e=>!e.disabled&&/download|install/i.test(e.innerText));if(b){b.click();return 'ok'}return 'not found'})()"
  Send-Cdp $ws 3 "Runtime.evaluate" @{ expression = $js }

  Write-Host "Waiting for the download (up to 3 minutes)."
  Write-Host "If nothing happens, click the download button in the Edge window."
  $deadline = (Get-Date).AddMinutes(3)
  do {
    Start-Sleep 3
    $file = Get-ChildItem $dl -Filter *.exe -ErrorAction SilentlyContinue | Select-Object -First 1
  } until ($file -or (Get-Date) -gt $deadline)
}
finally {
  Write-Host "Restoring firewall and network settings..."
  if ($proc) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
  Get-NetFirewallRule -DisplayName "TMP-*" -ErrorAction SilentlyContinue | Remove-NetFirewallRule
  foreach ($p in $backup) {
    Set-NetFirewallProfile -Profile $p.Name -Enabled $p.Enabled -DefaultOutboundAction $p.DefaultOutboundAction
  }
  Get-NetAdapter | Where-Object Status -eq 'Up' | Disable-NetAdapter -Confirm:$false
  Remove-Item $prof -Recurse -Force -ErrorAction SilentlyContinue
  Write-Host "Network adapters disabled again."
}

if ($file) {
  Write-Host "Downloaded: $($file.FullName)"
  Write-Host "Digital signature (Status must be Valid and the signer must be Bitdefender):"
  Get-AuthenticodeSignature $file.FullName | Format-List Status, SignerCertificate
} else {
  Write-Warning "No .exe was downloaded to $dl"
}
