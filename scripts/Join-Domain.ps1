param(
    [Parameter(Mandatory)][string]$DomainName,
    [Parameter(Mandatory)][string]$DomainController,
    [Parameter(Mandatory)][string]$AdminUsername,
    [Parameter(Mandatory)][string]$AdminPassword
)

$ErrorActionPreference = 'Stop'
$computer = Get-CimInstance Win32_ComputerSystem
if ($computer.PartOfDomain) {
    if ($computer.Domain -ne $DomainName) {
        throw 'This VM is already joined to another domain.'
    }
    Write-Output 'Already joined to the requested domain.'
    return
}

# Wait until the DC is advertising LDAP and its SYSVOL service is reachable.
$deadline = (Get-Date).AddMinutes(30)
$ready = $false
$dcFqdn = "$DomainController.$DomainName"
while ((Get-Date) -lt $deadline) {
    try {
        Resolve-DnsName -Name "_ldap._tcp.dc._msdcs.$DomainName" -Type SRV -ErrorAction Stop | Out-Null
        $ldap = Test-NetConnection -ComputerName $dcFqdn -Port 389 -InformationLevel Quiet -WarningAction SilentlyContinue
        $smb = Test-NetConnection -ComputerName $dcFqdn -Port 445 -InformationLevel Quiet -WarningAction SilentlyContinue
        $ready = $ldap -and $smb
        if ($ready) { break }
    }
    catch {
        # The domain may still be starting following promotion and reboot.
    }
    Start-Sleep -Seconds 30
}
if (-not $ready) { throw 'The domain controller did not become reachable within 30 minutes.' }

# The setup task on the DC may need a little more time to grant Domain Admins.
$securePassword = ConvertTo-SecureString $AdminPassword -AsPlainText -Force
$credential = New-Object System.Management.Automation.PSCredential ("$AdminUsername@$DomainName", $securePassword)
$joined = $false
for ($attempt = 1; $attempt -le 3; $attempt++) {
    try {
        Add-Computer -DomainName $DomainName -Server $dcFqdn -Credential $credential -Force -ErrorAction Stop
        $joined = $true
        break
    }
    catch {
        if ($attempt -eq 3) { throw 'Domain join failed. Check DC readiness, credentials, DNS and computer name.' }
        Start-Sleep -Seconds 60
    }
}
if (-not $joined) { throw 'Domain join did not succeed.' }

# Reboot after the Run Command has had time to return its status.
& shutdown.exe /r /t 120 /c 'DomainLab: restart required to complete domain join'
if ($LASTEXITCODE -ne 0) { throw 'Unable to schedule the required reboot.' }
Write-Output 'Domain join succeeded. Restart scheduled.'
