$edge = "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe"
$svc  = "$env:SystemRoot\System32\svchost.exe"
$backup = Get-NetFirewallProfile | Select-Object Name, Enabled, DefaultOutboundAction
Get-NetAdapter | Where-Object Status -eq 'Disabled' | Enable-NetAdapter -Confirm:$false
try {
  Set-NetFirewallProfile -Profile Domain,Private,Public -Enabled True -DefaultOutboundAction Block
  New-NetFirewallRule -DisplayName "TMP-edge" -Direction Outbound -Program $edge -Action Allow -Profile Any | Out-Null
  New-NetFirewallRule -DisplayName "TMP-dns" -Direction Outbound -Program $svc -Protocol UDP -RemotePort 53 -Action Allow -Profile Any | Out-Null
  Start-Sleep 3
  Start-Process $edge "https://central.bitdefender.com/download?install_code=92a3ef40-3d4a-43d8-8f0b-b54ca83adb50&product=superapp"
  Read-Host "Baixe o instalador e depois aperte Enter aqui para restaurar o firewall"
}
finally {
  Get-NetFirewallRule -DisplayName "TMP-*" -ErrorAction SilentlyContinue | Remove-NetFirewallRule
  foreach ($p in $backup) { Set-NetFirewallProfile -Profile $p.Name -Enabled $p.Enabled -DefaultOutboundAction $p.DefaultOutboundAction }
  Get-NetAdapter | Where-Object Status -eq 'Up' | Disable-NetAdapter -Confirm:$false
}