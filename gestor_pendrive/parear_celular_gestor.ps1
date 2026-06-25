param(
    [string]$InstallDir = "C:\ProgramData\WinServices\AutWebQR_Cookie",
    [string]$NomeCelular = "Celular autorizado",
    [int]$Timeout = 120
)

$ErrorActionPreference = "Stop"

$Identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
$Principal = New-Object System.Security.Principal.WindowsPrincipal($Identity)
if (-not $Principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "ERRO: pareamento de celular exige executar como Administrador." -ForegroundColor Red
    Write-Host "Clique com o botao direito no PowerShell e escolha 'Executar como administrador'." -ForegroundColor Yellow
    pause
    exit 1
}

$AuthScript = Join-Path $InstallDir "AutWebQR_Cookie.py"
$DbPath = Join-Path $InstallDir "dados\authqr.db"

if (-not (Test-Path $AuthScript)) {
    Write-Host "ERRO: autenticador nao encontrado em $AuthScript" -ForegroundColor Red
    Write-Host "Instale o AutWebQR_Cookie antes de usar este pareador." -ForegroundColor Yellow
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

$PythonExe = Get-PythonExe
if (-not $PythonExe) {
    Write-Host "ERRO: Python nao encontrado." -ForegroundColor Red
    pause
    exit 1
}

Write-Host "Pareando celular no autenticador instalado..." -ForegroundColor Cyan
Write-Host "Instalacao: $InstallDir" -ForegroundColor DarkGray
Write-Host "Banco     : $DbPath" -ForegroundColor DarkGray

if ((Split-Path -Leaf $PythonExe).ToLowerInvariant() -eq "py.exe") {
    & $PythonExe -3 $AuthScript --pair --name $NomeCelular --db $DbPath --timeout $Timeout
} else {
    & $PythonExe $AuthScript --pair --name $NomeCelular --db $DbPath --timeout $Timeout
}

if ($LASTEXITCODE -eq 0) {
    Write-Host "Celular cadastrado com sucesso." -ForegroundColor Green
} else {
    Write-Host "Pareamento cancelado ou expirado." -ForegroundColor Yellow
}
pause
