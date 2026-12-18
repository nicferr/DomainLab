param(
    [Parameter(Mandatory)][string]$DomainName,
    [string]$NetBIOSName = '',
    [Parameter(Mandatory)][string]$AdminUsername,
    [Parameter(Mandatory)][string]$PrivateIp,
    [Parameter(Mandatory)][string]$AdminPassword,
    [Parameter(Mandatory)][string]$DsrmPassword,
    [string]$PrimaryDcName,
    [string]$PrimaryDcIp
)

$ErrorActionPreference = 'Stop'
$isReplica = -not [string]::IsNullOrWhiteSpace($PrimaryDcIp)
if (-not $isReplica -and [string]::IsNullOrWhiteSpace($NetBIOSName)) { throw 'A NetBIOS domain name is required when creating a new forest.' }
if ($isReplica -and ($PrivateIp -eq $PrimaryDcIp -or $env:COMPUTERNAME -ieq $PrimaryDcName)) { throw 'The two domain controllers must have distinct names and IP addresses.' }
# Enforce the lab's password length/complexity policy even for direct ARM deployments.
$passwordPattern = '^(?=.{12,123}$)(?:(?=.*[a-z])(?=.*[A-Z])(?=.*[0-9])|(?=.*[a-z])(?=.*[A-Z])(?=.*[\W_])|(?=.*[a-z])(?=.*[0-9])(?=.*[\W_])|(?=.*[A-Z])(?=.*[0-9])(?=.*[\W_])).+$'
if (-not [regex]::IsMatch($AdminPassword, $passwordPattern)) {
    throw 'The administrator password must contain 12 to 123 characters and at least three character classes.'
}
$dsrmPattern = $passwordPattern.Replace('{12,123}', '{8,123}')
if (-not [regex]::IsMatch($DsrmPassword, $dsrmPattern)) {
    throw 'The DSRM password must contain 8 to 123 characters and at least three character classes.'
}
if ($AdminPassword -ceq $DsrmPassword) {
    throw 'The DSRM password must be different from the administrator password.'
}

# On a fresh VM this account is local; it becomes a domain account.
$computer = Get-CimInstance Win32_ComputerSystem
if ($computer.DomainRole -ge 4) {
    if ($computer.Domain -ne $DomainName) {
        throw 'This VM is already a domain controller for another domain.'
    }
    Write-Output 'Already a domain controller for the requested domain.'
    return
}
if ($computer.PartOfDomain) {
    throw 'This VM is already joined to a domain. Use a fresh lab VM.'
}

$result = Install-WindowsFeature AD-Domain-Services -IncludeManagementTools
if (-not $result.Success -or $result.RestartNeeded -eq 'Yes') {
    throw 'AD DS role installation failed or requires a preliminary reboot.'
}
Import-Module ADDSDeployment
Import-Module ActiveDirectory

# The only blank, non-system 10 GiB disk must be the dedicated persistent AD DS disk.
# Never initialize the OS or temporary disk, and fail rather than guess if ambiguous.
$disks = @(Get-Disk | Where-Object { $_.PartitionStyle -eq 'RAW' -and -not $_.IsBoot -and -not $_.IsSystem -and [math]::Abs($_.Size - 10GB) -lt 1MB })
if ($disks.Count -ne 1) { throw 'Expected exactly one blank 10 GiB AD DS data disk. Inspect the attached disks.' }
$disk = $disks[0]
if ($disk.IsOffline) { Set-Disk -Number $disk.Number -IsOffline $false }
if ($disk.IsReadOnly) { Set-Disk -Number $disk.Number -IsReadOnly $false }
Initialize-Disk -Number $disk.Number -PartitionStyle GPT -ErrorAction Stop
# Prefer F:; if it is already used, select another unused drive letter.
$letter = @('F','G','H','I','J','K','L','M','N','O','P','Q','R','S','T','U','V','W','X','Y','Z') | Where-Object { -not (Get-PSDrive -Name $_ -ErrorAction SilentlyContinue) -and -not (Get-Volume -DriveLetter $_ -ErrorAction SilentlyContinue) } | Select-Object -First 1
if (-not $letter) { throw 'No available drive letter for the AD DS data disk.' }
$partition = New-Partition -DiskNumber $disk.Number -UseMaximumSize -DriveLetter $letter
$partition | Format-Volume -FileSystem NTFS -NewFileSystemLabel 'ADDS' -Confirm:$false | Out-Null
$root = "${letter}:\"
$databasePath = Join-Path $root 'NTDS'
$logPath = Join-Path $root 'Logs'
$sysvolPath = Join-Path $root 'SYSVOL'
# Replica DC must use the first DC for DNS until initial AD replication completes.
if ($isReplica) {
    $interface = Get-NetIPAddress -IPAddress $PrivateIp -AddressFamily IPv4 -ErrorAction Stop | Select-Object -First 1
    Set-DnsClientServerAddress -InterfaceIndex $interface.InterfaceIndex -ServerAddresses $PrimaryDcIp
    Clear-DnsClientCache
    $secureAdmin = ConvertTo-SecureString $AdminPassword -AsPlainText -Force
    $credential = New-Object System.Management.Automation.PSCredential ("$AdminUsername@$DomainName", $secureAdmin)
    $sourceDc = "$PrimaryDcName.$DomainName"
    $deadline = (Get-Date).AddMinutes(30)
    $ready = $false
    while ((Get-Date) -lt $deadline) {
        try {
            Resolve-DnsName -Name "_ldap._tcp.dc._msdcs.$DomainName" -Type SRV -Server $PrimaryDcIp -ErrorAction Stop | Out-Null
            $domain = Get-ADDomain -Identity $DomainName -Server $sourceDc -Credential $credential -ErrorAction Stop
            $user = Get-ADUser -Identity $AdminUsername -Server $sourceDc -Credential $credential -ErrorAction Stop
            $groupSid = "$($domain.DomainSID.Value)-512"
            $admins = Get-ADGroupMember -Identity $groupSid -Server $sourceDc -Credential $credential -ErrorAction Stop
            if ($admins | Where-Object SID -eq $user.SID) {
                if (Test-NetConnection -ComputerName $sourceDc -Port 445 -InformationLevel Quiet -WarningAction SilentlyContinue) { $ready = $true; break }
            }
        }
        catch { }
        Start-Sleep -Seconds 30
    }
    if (-not $ready) { throw 'The primary domain controller did not become ready for replication.' }
}

# Only non-secret values are stored for the post-reboot task.
$folder = Join-Path $env:ProgramData 'DomainLab'
if (Test-Path $folder) { throw 'A previous DomainLab setup directory exists. Use a fresh lab VM or inspect the previous installation.' }
New-Item -ItemType Directory -Path $folder -Force | Out-Null
# Protect the elevated startup script against modification by standard users.
& icacls.exe $folder /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Unable to protect the DomainLab task directory.' }
$settings = @{
    DomainName = $DomainName
    AdminUsername = $AdminUsername
    PrivateIp = $PrivateIp
    PrimaryDcIp = $PrimaryDcIp
}
$settings | ConvertTo-Json | Set-Content (Join-Path $folder 'settings.json') -Encoding UTF8
$statePath = Join-Path $folder 'state.txt'
Set-Content $statePath 'PROMOTION_IN_PROGRESS'

# The task runs as SYSTEM after reboot, not as the administrator.
$completeScript = @'
$ErrorActionPreference = 'Stop'
$folder = Join-Path $env:ProgramData 'DomainLab'
$settings = Get-Content (Join-Path $folder 'settings.json') -Raw | ConvertFrom-Json
$state = Join-Path $folder 'state.txt'
$deadline = (Get-Date).AddMinutes(20)

while ((Get-Date) -lt $deadline) {
    try {
        $domain = Get-ADDomain -Identity $settings.DomainName -Server localhost
        if ((Get-Service NTDS).Status -ne 'Running' -or
            (Get-Service DNS).Status -ne 'Running') {
            throw 'Waiting for Active Directory and DNS.'
        }
        Get-SmbShare -Name SYSVOL -ErrorAction Stop | Out-Null
        Get-SmbShare -Name NETLOGON -ErrorAction Stop | Out-Null

        # Use the Azure recursive resolver for external and Azure names.
        Set-DnsServerForwarder -IPAddress '168.63.129.16' -ErrorAction Stop
        $interface = Get-NetIPAddress -IPAddress $settings.PrivateIp -AddressFamily IPv4 -ErrorAction Stop | Select-Object -First 1
        if ($settings.PrimaryDcIp) {
            Set-DnsClientServerAddress -InterfaceIndex $interface.InterfaceIndex -ServerAddresses @($settings.PrimaryDcIp, $settings.PrivateIp)
        } else {
            Set-DnsClientServerAddress -InterfaceIndex $interface.InterfaceIndex -ServerAddresses $settings.PrivateIp
        }
        Clear-DnsClientCache
        Resolve-DnsName -Name ("_ldap._tcp.dc._msdcs." + $settings.DomainName) -Type SRV -Server $settings.PrivateIp -ErrorAction Stop | Out-Null

        # The custom Azure local admin is migrated into AD on the first DC.
        # Explicitly ensure it belongs to Domain Admins (RID 512).
        $account = Get-ADUser -Identity $settings.AdminUsername -Server localhost
        $groupSid = "$($domain.DomainSID.Value)-512"
        $group = Get-ADGroup -Identity $groupSid -Server localhost
        if (-not $settings.PrimaryDcIp -and -not (Get-ADGroupMember -Identity $group -Server localhost | Where-Object SID -eq $account.SID)) {
            Add-ADGroupMember -Identity $group -Members $account -Server localhost
        }
        Set-Content $state 'READY'
        Unregister-ScheduledTask -TaskName 'DomainLab-CompleteADDS' -Confirm:$false
        exit 0
    }
    catch {
        # No credentials are passed to, or printed by, this task.
        Set-Content $state ('WAITING: ' + $_.Exception.Message)
        Start-Sleep -Seconds 20
    }
}
Set-Content $state 'FAILED: Active Directory did not become ready within 20 minutes.'
exit 1
'@
$completePath = Join-Path $folder 'Complete-ADDS.ps1'
Set-Content $completePath $completeScript -Encoding UTF8
$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $completePath + '"')
$trigger = New-ScheduledTaskTrigger -AtStartup
$taskSettings = New-ScheduledTaskSettingsSet -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 30)
Register-ScheduledTask -TaskName 'DomainLab-CompleteADDS' -Action $action -Trigger $trigger -Settings $taskSettings -User 'SYSTEM' -RunLevel Highest -Force | Out-Null

# Do not reboot while the Azure Run Command is still executing.
$secureDsrm = ConvertTo-SecureString $DsrmPassword -AsPlainText -Force
$paths = @{
    DatabasePath = $databasePath
    LogPath = $logPath
    SysvolPath = $sysvolPath
}
if ($isReplica) {
    Install-ADDSDomainController -DomainName $DomainName -Credential $credential -ReplicationSourceDC $sourceDc -InstallDns -CreateDnsDelegation:$false -SafeModeAdministratorPassword $secureDsrm -NoRebootOnCompletion:$true -Force @paths -ErrorAction Stop | Out-Null
} else {
    # Use the 2016 functional level so Server 2022 and 2025 DCs can coexist.
    Install-ADDSForest -DomainName $DomainName -DomainNetbiosName $NetBIOSName -ForestMode WinThreshold -DomainMode WinThreshold -InstallDNS -CreateDnsDelegation:$false -SafeModeAdministratorPassword $secureDsrm -NoRebootOnCompletion:$true -Force @paths -ErrorAction Stop | Out-Null
}
Set-Content $statePath 'REBOOT_PENDING'
& shutdown.exe /r /t 120 /c 'DomainLab: restart required to complete AD DS promotion'
if ($LASTEXITCODE -ne 0) { throw 'Unable to schedule the required reboot.' }
Write-Output 'AD DS promotion initiated. Reboot scheduled; see DomainLab state.txt after startup.'
