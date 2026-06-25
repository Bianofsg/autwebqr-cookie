# ==============================================================================
# AUTWEBQR_COOKIE - INSTALADOR
# Instala em: C:\ProgramData\WinServices\AutWebQR_Cookie
# ==============================================================================

param(
    [string]$InstallDir = "C:\ProgramData\WinServices\AutWebQR_Cookie",
    [int]$Porta = 8787,
    [switch]$SemAtalhos,
    [switch]$SemFirewall
)

$ErrorActionPreference = "Stop"

$Origem = $PSScriptRoot
$ScriptsOrigem = Join-Path $Origem "scripts"
$AuthOrigem = Join-Path $Origem "AutWebQR_Cookie.py"
$ReadmeOrigem = Join-Path $Origem "README.md"
$DadosDir = Join-Path $InstallDir "dados"
$ScriptsDir = Join-Path $InstallDir "scripts"
$PS = "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe"

Write-Host ""
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  AUTWEBQR_COOKIE - INSTALACAO" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host ""

$Identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
$Principal = New-Object System.Security.Principal.WindowsPrincipal($Identity)
if (-not $Principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "ERRO: execute este instalador como Administrador." -ForegroundColor Red
    pause
    exit 1
}

if (-not (Test-Path $AuthOrigem)) {
    Write-Host "ERRO: AutWebQR_Cookie.py nao encontrado em $AuthOrigem" -ForegroundColor Red
    pause
    exit 1
}

if (-not (Test-Path $ScriptsOrigem)) {
    Write-Host "ERRO: pasta scripts nao encontrada em $ScriptsOrigem" -ForegroundColor Red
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

    $Achado = Get-ChildItem "C:\Program Files\Python*\python.exe" -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty FullName
    if ($Achado) { return $Achado }

    $Achado = Get-ChildItem "$env:LOCALAPPDATA\Programs\Python\Python*\python.exe" -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty FullName
    if ($Achado) { return $Achado }

    $Py = Get-Command python -ErrorAction SilentlyContinue
    if ($Py -and (Test-Path $Py.Source) -and ($Py.Source -notlike "*WindowsApps*")) { return $Py.Source }

    $PyLauncher = Get-Command py -ErrorAction SilentlyContinue
    if ($PyLauncher) { return $PyLauncher.Source }

    return $null
}

function Invoke-Python {
    param(
        [Parameter(Mandatory=$true)][string]$PythonExe,
        [Parameter(Mandatory=$true)][string[]]$Arguments
    )

    if ((Split-Path -Leaf $PythonExe).ToLowerInvariant() -eq "py.exe") {
        & $PythonExe -3 @Arguments
    } else {
        & $PythonExe @Arguments
    }
    return $LASTEXITCODE
}

function Invoke-PythonOutput {
    param(
        [Parameter(Mandatory=$true)][string]$PythonExe,
        [Parameter(Mandatory=$true)][string[]]$Arguments
    )

    if ((Split-Path -Leaf $PythonExe).ToLowerInvariant() -eq "py.exe") {
        $Output = & $PythonExe -3 @Arguments 2>&1
    } else {
        $Output = & $PythonExe @Arguments 2>&1
    }

    [pscustomobject]@{
        ExitCode = $LASTEXITCODE
        Output = (($Output | Out-String).Trim())
    }
}

function Aplicar-PermissoesAutenticador {
    try {
        icacls $InstallDir /inheritance:r | Out-Null
        icacls $InstallDir /grant "*S-1-5-32-544:(OI)(CI)F" | Out-Null
        icacls $InstallDir /grant "*S-1-5-18:(OI)(CI)F" | Out-Null
        icacls $InstallDir /grant "*S-1-5-32-545:(OI)(CI)RX" | Out-Null
        if (Test-Path $DadosDir) {
            icacls $DadosDir /grant "*S-1-5-32-545:(OI)(CI)M" | Out-Null
        }
    } catch {
        Write-Host "Aviso: nao foi possivel ajustar permissoes em $InstallDir." -ForegroundColor DarkYellow
    }
}

function New-Atalho {
    param(
        [Parameter(Mandatory=$true)][string]$Nome,
        [Parameter(Mandatory=$true)][string]$ScriptPath,
        [string]$IconLocation = "$env:WINDIR\System32\shell32.dll,44"
    )

    $Desktop = "$env:PUBLIC\Desktop"
    if (-not (Test-Path $Desktop)) { return }

    $Wsh = New-Object -ComObject WScript.Shell
    $Lnk = Join-Path $Desktop ($Nome + ".lnk")
    $S = $Wsh.CreateShortcut($Lnk)
    $S.TargetPath = $PS
    $S.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$ScriptPath`""
    $S.WorkingDirectory = Split-Path -Parent $ScriptPath
    $S.IconLocation = $IconLocation
    $S.Save()
}

function Get-SisPontoConfigPath {
    foreach ($C in @("C:\ProgramData\WinServices\App\config.json", "C:\ProgramData\WinServices\config.json")) {
        if (Test-Path -LiteralPath $C) { return $C }
    }
    return ""
}

function Set-ObjectProperty {
    param(
        [Parameter(Mandatory=$true)][object]$Object,
        [Parameter(Mandatory=$true)][string]$Name,
        [object]$Value
    )

    $Prop = $Object.PSObject.Properties[$Name]
    if ($Prop) {
        $Prop.Value = $Value
    } else {
        $Object | Add-Member -MemberType NoteProperty -Name $Name -Value $Value
    }
}

function Enable-SisPontoIntegrationCookie {
    $ConfigPath = Get-SisPontoConfigPath
    if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
        Write-Host "SisPonto nao encontrado. Integracao automatica ignorada." -ForegroundColor DarkGray
        return
    }

    try {
        $Raw = [System.IO.File]::ReadAllText($ConfigPath, [System.Text.UTF8Encoding]::new($false))
        $Config = $Raw | ConvertFrom-Json
        if (-not ($Config.PSObject.Properties.Name -contains "AutenticadorQR") -or -not $Config.AutenticadorQR) {
            $Config | Add-Member -MemberType NoteProperty -Name "AutenticadorQR" -Value ([pscustomobject]@{})
        }

        $Auth = $Config.AutenticadorQR
        Set-ObjectProperty -Object $Auth -Name "Ativo" -Value $true
        Set-ObjectProperty -Object $Auth -Name "Metodo" -Value "cookie"
        Set-ObjectProperty -Object $Auth -Name "Entrada" -Value $true
        Set-ObjectProperty -Object $Auth -Name "Saida" -Value $true
        Set-ObjectProperty -Object $Auth -Name "Almoco" -Value $true
        Set-ObjectProperty -Object $Auth -Name "PermitirSemSmartphone" -Value $false
        Set-ObjectProperty -Object $Auth -Name "MetodoAlternativo" -Value "bloquear"
        Set-ObjectProperty -Object $Auth -Name "TimeoutSegundos" -Value 60
        Set-ObjectProperty -Object $Auth -Name "Porta" -Value $Porta
        Set-ObjectProperty -Object $Auth -Name "PublicHost" -Value ""
        Set-ObjectProperty -Object $Auth -Name "Script" -Value (Join-Path $InstallDir "AutWebQR_Cookie.py")
        Set-ObjectProperty -Object $Auth -Name "Banco" -Value (Join-Path $DadosDir "authqr.db")
        Set-ObjectProperty -Object $Auth -Name "TlsCert" -Value ""
        Set-ObjectProperty -Object $Auth -Name "TlsKey" -Value ""
        Set-ObjectProperty -Object $Auth -Name "TokenDir" -Value ""
        Set-ObjectProperty -Object $Auth -Name "TokenSecret" -Value ""
        Set-ObjectProperty -Object $Auth -Name "ServerBaseUrl" -Value ""
        Set-ObjectProperty -Object $Auth -Name "ServerAgentDir" -Value ""

        [System.IO.File]::WriteAllText($ConfigPath, ($Config | ConvertTo-Json -Depth 8), [System.Text.UTF8Encoding]::new($false))
        Write-Host "SisPonto integrado ao AutWebQR_Cookie: $ConfigPath" -ForegroundColor Green
    } catch {
        Write-Host ("Aviso: nao foi possivel atualizar config do SisPonto: " + $_.Exception.Message) -ForegroundColor DarkYellow
    }
}

Write-Host "[1/6] Localizando Python..." -ForegroundColor Yellow
$PythonExe = Get-PythonExe
if (-not $PythonExe) {
    Write-Host "ERRO: Python nao encontrado. Instale o Python usado pelo SisPonto e rode novamente." -ForegroundColor Red
    pause
    exit 1
}
Write-Host "Python: $PythonExe" -ForegroundColor DarkGray

Write-Host "[2/6] Instalando dependencias de QR Code..." -ForegroundColor Yellow

$PipCheck = Invoke-PythonOutput -PythonExe $PythonExe -Arguments @("-m", "ensurepip", "--upgrade")
if ($PipCheck.ExitCode -ne 0) {
    Write-Host "Aviso: ensurepip falhou ou nao esta disponivel. Tentando usar pip existente." -ForegroundColor DarkYellow
    if ($PipCheck.Output) { Write-Host $PipCheck.Output -ForegroundColor DarkGray }
}

$PipUpgrade = Invoke-PythonOutput -PythonExe $PythonExe -Arguments @("-m", "pip", "install", "--upgrade", "pip")
if ($PipUpgrade.ExitCode -ne 0) {
    Write-Host "Aviso: nao foi possivel atualizar pip. Continuando com a versao atual." -ForegroundColor DarkYellow
    if ($PipUpgrade.Output) { Write-Host $PipUpgrade.Output -ForegroundColor DarkGray }
}

$InstallQr = Invoke-PythonOutput -PythonExe $PythonExe -Arguments @("-m", "pip", "install", "--upgrade", "qrcode", "pillow")
if ($InstallQr.ExitCode -ne 0) {
    Write-Host "ERRO: falha ao instalar qrcode/pillow. Verifique internet/permissao do pip." -ForegroundColor Red
    if ($InstallQr.Output) {
        Write-Host ""
        Write-Host $InstallQr.Output -ForegroundColor Gray
        Write-Host ""
    }
    pause
    exit 1
}

$ValidateQr = Invoke-PythonOutput -PythonExe $PythonExe -Arguments @("-c", "import qrcode; from PIL import Image; print('qrcode/pillow: OK')")
if ($ValidateQr.ExitCode -ne 0) {
    Write-Host "ERRO: dependencias foram instaladas, mas nao carregaram corretamente." -ForegroundColor Red
    if ($ValidateQr.Output) {
        Write-Host ""
        Write-Host $ValidateQr.Output -ForegroundColor Gray
        Write-Host ""
    }
    pause
    exit 1
}
if ($ValidateQr.Output) { Write-Host $ValidateQr.Output -ForegroundColor DarkGray }

Write-Host "[3/6] Copiando arquivos para $InstallDir..." -ForegroundColor Yellow
New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
New-Item -ItemType Directory -Path $DadosDir -Force | Out-Null
New-Item -ItemType Directory -Path $ScriptsDir -Force | Out-Null

Copy-Item -LiteralPath $AuthOrigem -Destination (Join-Path $InstallDir "AutWebQR_Cookie.py") -Force
Copy-Item -LiteralPath (Join-Path $ScriptsOrigem "testar_autenticacao.ps1") -Destination (Join-Path $ScriptsDir "testar_autenticacao.ps1") -Force
if (Test-Path $ReadmeOrigem) {
    Copy-Item -LiteralPath $ReadmeOrigem -Destination (Join-Path $InstallDir "README.md") -Force
}

$PareadorInstalado = Join-Path $ScriptsDir "parear_celular.ps1"
if (Test-Path $PareadorInstalado) {
    Remove-Item -LiteralPath $PareadorInstalado -Force
    Write-Host "Pareador local removido por seguranca: $PareadorInstalado" -ForegroundColor DarkGray
}

$DbPath = Join-Path $DadosDir "authqr.db"
if (-not (Test-Path $DbPath)) {
    Write-Host "Banco do autenticador sera criado no primeiro uso: $DbPath" -ForegroundColor DarkGray
} else {
    Write-Host "Banco existente preservado: $DbPath" -ForegroundColor DarkGray
}

Aplicar-PermissoesAutenticador

Write-Host "[4/6] Integrando SisPonto..." -ForegroundColor Yellow
Enable-SisPontoIntegrationCookie

Write-Host "[5/6] Configurando firewall..." -ForegroundColor Yellow
if ($SemFirewall) {
    Write-Host "Firewall ignorado por parametro -SemFirewall." -ForegroundColor DarkYellow
} else {
    try {
        $RuleName = "AutWebQR_Cookie - Porta $Porta"
        $Existente = Get-NetFirewallRule -DisplayName $RuleName -ErrorAction SilentlyContinue
        if ($Existente) {
            Set-NetFirewallRule -DisplayName $RuleName -Enabled True -Profile Any | Out-Null
        } else {
            New-NetFirewallRule `
                -DisplayName $RuleName `
                -Direction Inbound `
                -Action Allow `
                -Protocol TCP `
                -LocalPort $Porta `
                -Profile Any `
                -Description "Permite que o celular acesse o AutWebQR_Cookie na rede local." | Out-Null
        }
        Write-Host "Regra de firewall ativa para TCP/$Porta." -ForegroundColor DarkGray
    } catch {
        Write-Host "Aviso: nao foi possivel criar regra de firewall: $($_.Exception.Message)" -ForegroundColor DarkYellow
    }
}

Write-Host "[6/6] Criando atalhos..." -ForegroundColor Yellow
if ($SemAtalhos) {
    Write-Host "Atalhos ignorados por parametro -SemAtalhos." -ForegroundColor DarkYellow
} else {
    New-Atalho -Nome "AutWebQR_Cookie - Testar" -ScriptPath (Join-Path $ScriptsDir "testar_autenticacao.ps1")
    Write-Host "Atalho publico de pareamento nao foi criado por seguranca." -ForegroundColor DarkGray
}

Write-Host ""
Write-Host "============================================================" -ForegroundColor Green
Write-Host "  AUTWEBQR_COOKIE INSTALADO" -ForegroundColor Green
Write-Host "============================================================" -ForegroundColor Green
Write-Host ""
Write-Host "Pasta       : $InstallDir"
Write-Host "Script      : $InstallDir\AutWebQR_Cookie.py"
Write-Host "Banco       : $DbPath"
Write-Host "Teste       : $ScriptsDir\testar_autenticacao.ps1"
Write-Host "Porta       : $Porta"
Write-Host "Metodo      : cookie"
Write-Host ""
Write-Host "Pareamento  : use o script do gestor em um pendrive:"
Write-Host "              gestor_pendrive\parear_celular_gestor.ps1"
Write-Host ""
Write-Host "O pareador nao fica instalado na maquina por seguranca."
Write-Host ""
pause
