# ==============================================================================
# AUTWEBQR_COOKIE - DESINSTALADOR
# Remove instalacao em: C:\ProgramData\WinServices\AutWebQR_Cookie
# ==============================================================================

param(
    [string]$InstallDir = "C:\ProgramData\WinServices\AutWebQR_Cookie",
    [int]$Porta = 8787,
    [switch]$ApagarDados,
    [switch]$SemPause
)

$ErrorActionPreference = "Stop"
$script:SisPontoIntegrationStatus = "SisPonto nao encontrado ou sem integracao alterada."

Write-Host ""
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  AUTWEBQR_COOKIE - DESINSTALACAO" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host ""

$Identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
$Principal = New-Object System.Security.Principal.WindowsPrincipal($Identity)
if (-not $Principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "ERRO: execute este desinstalador como Administrador." -ForegroundColor Red
    if (-not $SemPause) { pause }
    exit 1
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

function Backup-SisPontoConfigIfExists {
    param([string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) { return }
    try {
        $ParentDir = Split-Path -Parent $InstallDir
        $BackupRoot = Join-Path $ParentDir "Backup"
        if (-not (Test-Path -LiteralPath $BackupRoot)) {
            New-Item -ItemType Directory -Path $BackupRoot -Force | Out-Null
        }
        $Stamp = Get-Date -Format "yyyyMMdd_HHmmss"
        Copy-Item -LiteralPath $Path -Destination (Join-Path $BackupRoot ("config_auth_cookie_" + $Stamp + ".json")) -Force
    } catch {}
}

function Disable-SisPontoIntegrationCookie {
    $ConfigPath = Get-SisPontoConfigPath
    if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
        Write-Host "SisPonto nao encontrado. Nada a desativar." -ForegroundColor DarkGray
        return
    }

    try {
        Backup-SisPontoConfigIfExists -Path $ConfigPath
        $Raw = [System.IO.File]::ReadAllText($ConfigPath, [System.Text.UTF8Encoding]::new($false))
        $Config = $Raw | ConvertFrom-Json
        if (-not ($Config.PSObject.Properties.Name -contains "AutenticadorQR") -or -not $Config.AutenticadorQR) {
            $script:SisPontoIntegrationStatus = "SisPonto sem secao AutenticadorQR. Nada a desativar."
            return
        }

        $Auth = $Config.AutenticadorQR
        $MetodoAtual = ""
        if ($Auth.PSObject.Properties.Name -contains "Metodo") {
            $MetodoAtual = ([string]$Auth.Metodo).ToLowerInvariant()
        }

        if ($MetodoAtual -ne "cookie") {
            $script:SisPontoIntegrationStatus = "SisPonto preservado: metodo atual do AutWebQR_Cookie e '$MetodoAtual', nao 'cookie'."
            Write-Host $script:SisPontoIntegrationStatus -ForegroundColor DarkGray
            return
        }

        Set-ObjectProperty -Object $Auth -Name "Ativo" -Value $false
        Set-ObjectProperty -Object $Auth -Name "Metodo" -Value ""
        Set-ObjectProperty -Object $Auth -Name "Script" -Value ""
        Set-ObjectProperty -Object $Auth -Name "Banco" -Value ""
        Set-ObjectProperty -Object $Auth -Name "TlsCert" -Value ""
        Set-ObjectProperty -Object $Auth -Name "TlsKey" -Value ""
        [System.IO.File]::WriteAllText($ConfigPath, ($Config | ConvertTo-Json -Depth 8), [System.Text.UTF8Encoding]::new($false))
        $script:SisPontoIntegrationStatus = "SisPonto configurado para rodar sem AutWebQR_Cookie: $ConfigPath"
        Write-Host $script:SisPontoIntegrationStatus -ForegroundColor Green
    } catch {
        Write-Host ("Aviso: nao foi possivel atualizar config do SisPonto: " + $_.Exception.Message) -ForegroundColor DarkYellow
    }
}

$DesktopPublico = "$env:PUBLIC\Desktop"
$Atalhos = @(
    Join-Path $DesktopPublico "AutWebQR_Cookie - Testar.lnk",
    Join-Path $DesktopPublico "AutWebQR_Cookie - Parear Celular legado.lnk",
    Join-Path $DesktopPublico "Autenticador - Testar QR.lnk",
    Join-Path $DesktopPublico "Autenticador - Parear Celular.lnk"
)

Write-Host "[1/5] Removendo atalhos..." -ForegroundColor Yellow
foreach ($Atalho in $Atalhos) {
    if (Test-Path $Atalho) {
        Remove-Item -LiteralPath $Atalho -Force -ErrorAction SilentlyContinue
        Write-Host "Removido: $Atalho" -ForegroundColor DarkGray
    }
}

Write-Host "[2/5] Removendo regra de firewall..." -ForegroundColor Yellow
try {
    $RuleName = "AutWebQR_Cookie - Porta $Porta"
    $Regras = @(Get-NetFirewallRule -DisplayName $RuleName -ErrorAction SilentlyContinue)
    $Regras += @(Get-NetFirewallRule -DisplayName ("Autenticador QR - Porta " + $Porta) -ErrorAction SilentlyContinue)
    $Regras = @($Regras | Sort-Object -Property Name -Unique)
    foreach ($Regra in $Regras) {
        Remove-NetFirewallRule -Name $Regra.Name -ErrorAction SilentlyContinue
    }
    if ($Regras.Count -gt 0) {
        Write-Host "Regra removida: $RuleName" -ForegroundColor DarkGray
    } else {
        Write-Host "Nenhuma regra encontrada para TCP/$Porta." -ForegroundColor DarkGray
    }
} catch {
    Write-Host "Aviso: nao foi possivel remover regra de firewall: $($_.Exception.Message)" -ForegroundColor DarkYellow
}

Write-Host "[3/5] Desativando integracao com SisPonto..." -ForegroundColor Yellow
Disable-SisPontoIntegrationCookie

Write-Host "[4/5] Tratando dados..." -ForegroundColor Yellow
$DadosDir = Join-Path $InstallDir "dados"
$DbPath = Join-Path $DadosDir "authqr.db"
$BackupRoot = Join-Path (Split-Path -Parent $InstallDir) "Backup"

if ((Test-Path $DbPath) -and (-not $ApagarDados)) {
    if (-not (Test-Path $BackupRoot)) {
        New-Item -ItemType Directory -Path $BackupRoot -Force | Out-Null
    }
    $Stamp = Get-Date -Format "yyyyMMdd_HHmmss"
    $BackupDb = Join-Path $BackupRoot "authqr_$Stamp.db"
    Copy-Item -LiteralPath $DbPath -Destination $BackupDb -Force
    Write-Host "Banco preservado em backup: $BackupDb" -ForegroundColor DarkGray
}

if ($ApagarDados) {
    Write-Host "Parametro -ApagarDados informado: banco e celulares pareados serao removidos." -ForegroundColor DarkYellow
}

Write-Host "[5/5] Removendo pasta instalada..." -ForegroundColor Yellow
if (Test-Path $InstallDir) {
    Remove-Item -LiteralPath $InstallDir -Recurse -Force
    Write-Host "Pasta removida: $InstallDir" -ForegroundColor DarkGray
} else {
    Write-Host "Pasta nao encontrada: $InstallDir" -ForegroundColor DarkGray
}

Write-Host ""
Write-Host "============================================================" -ForegroundColor Green
Write-Host "  AUTWEBQR_COOKIE DESINSTALADO" -ForegroundColor Green
Write-Host "============================================================" -ForegroundColor Green
Write-Host ""
Write-Host $script:SisPontoIntegrationStatus
Write-Host ""

if (-not $ApagarDados) {
    Write-Host "Observacao: se existia banco de dados, uma copia foi salva em:"
    Write-Host "  $BackupRoot"
    Write-Host ""
}

if (-not $SemPause) { pause }
