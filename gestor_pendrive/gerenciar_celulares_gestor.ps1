param(
    [string]$InstallDir = "C:\ProgramData\WinServices\AutWebQR_Cookie"
)

$ErrorActionPreference = "Stop"

$Identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
$Principal = New-Object System.Security.Principal.WindowsPrincipal($Identity)
if (-not $Principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "ERRO: gerenciar celulares exige executar como Administrador." -ForegroundColor Red
    pause
    exit 1
}

$AuthScript = Join-Path $InstallDir "AutWebQR_Cookie.py"
$DbPath = Join-Path $InstallDir "dados\authqr.db"

if (-not (Test-Path $AuthScript)) {
    Write-Host "ERRO: autenticador nao encontrado em $AuthScript" -ForegroundColor Red
    pause
    exit 1
}

function Get-PythonExe {
    $Candidatos = @(
        "C:\Program Files\Python311\python.exe",
        "C:\Program Files\Python312\python.exe",
        "C:\Program Files\Python310\python.exe",
        "C:\Program Files\Python39\python.exe",
        "$env:LOCALAPPDATA\Programs\Python\Python311\python.exe",
        "$env:LOCALAPPDATA\Programs\Python\Python312\python.exe",
        "$env:LOCALAPPDATA\Programs\Python\Python310\python.exe",
        "$env:LOCALAPPDATA\Programs\Python\Python39\python.exe"
    )
    foreach ($C in $Candidatos) {
        if ($C -and (Test-Path $C)) { return $C }
    }
    $Py = Get-Command python -ErrorAction SilentlyContinue
    if ($Py -and (Test-Path $Py.Source) -and ($Py.Source -notlike "*WindowsApps*")) { return $Py.Source }
    $PyLauncher = Get-Command py -ErrorAction SilentlyContinue
    if ($PyLauncher) { return $PyLauncher.Source }
    return $null
}

function Invoke-AuthPython {
    param([string[]]$ArgsList)
    if ((Split-Path -Leaf $PythonExe).ToLowerInvariant() -eq "py.exe") {
        & $PythonExe -3 $AuthScript @ArgsList
    } else {
        & $PythonExe $AuthScript @ArgsList
    }
}

$PythonExe = Get-PythonExe
if (-not $PythonExe) {
    Write-Host "ERRO: Python nao encontrado." -ForegroundColor Red
    pause
    exit 1
}

while ($true) {
    Clear-Host
    Write-Host "AutWebQR_Cookie - Gestao de celulares" -ForegroundColor Cyan
    Write-Host "Instalacao: $InstallDir"
    Write-Host ""
    Write-Host "Celulares cadastrados:"
    Invoke-AuthPython -ArgsList @("--list-devices", "--db", $DbPath)
    Write-Host ""
    Write-Host "Opcoes:"
    Write-Host "  1 - Revogar celular"
    Write-Host "  2 - Atualizar lista"
    Write-Host "  0 - Sair"
    Write-Host ""
    $Opcao = Read-Host "Escolha"

    if ($Opcao -eq "0") { break }
    if ($Opcao -eq "2") { continue }
    if ($Opcao -eq "1") {
        $Id = Read-Host "Informe o ID do celular a revogar"
        if ($Id -match "^\d+$") {
            Invoke-AuthPython -ArgsList @("--revoke-device", $Id, "--db", $DbPath)
        } else {
            Write-Host "ID invalido." -ForegroundColor Yellow
        }
        pause
    }
}
