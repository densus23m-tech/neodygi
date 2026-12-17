$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$hostDir = Join-Path ([Environment]::GetFolderPath("MyDocuments")) "VMwareBot\Host"
New-Item -ItemType Directory -Path $hostDir -Force | Out-Null
$uOpen = "https://raw.githubusercontent.com/densus23m-tech/neodygi/731b80e38f0f0929f499b5c1f52576b1a25e7122/locked-v404/TEST_OPEN_VM_V8.ps1"
$uPb   = "https://raw.githubusercontent.com/densus23m-tech/neodygi/a7d8a796b064496237e0a5959d423b8d333d8b37/locked-v404/TEST_PB_UPDATE_DAN_OPEN_VM.ps1"
Invoke-WebRequest -Uri $uOpen -OutFile (Join-Path $hostDir "OPEN_VM_V85.ps1") -UseBasicParsing -TimeoutSec 30
Copy-Item -LiteralPath (Join-Path $hostDir "OPEN_VM_V85.ps1") -Destination (Join-Path $hostDir "stage2_open_vm_v83_731b80e.ps1") -Force
Invoke-WebRequest -Uri $uPb -OutFile (Join-Path $hostDir "PB_UPDATE_OPEN_V31.ps1") -UseBasicParsing -TimeoutSec 30
Write-Output "SYNC_LOCAL_OPENVM_V87_OK on $env:COMPUTERNAME (0% touch Host/VM)"
