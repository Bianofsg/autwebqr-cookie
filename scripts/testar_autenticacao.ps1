$ErrorActionPreference = "Stop"

$BaseDir = Split-Path -Parent $PSScriptRoot
$AuthScript = Join-Path $BaseDir "AutWebQR_Cookie.py"
$DbPath = Join-Path $BaseDir "dados\authqr.db"

function Get-PythonExe {
    $Candidatos = @(
        "C:\Program Files\Python311\python.exe",
        "C:\Program Files\Python312\python.exe",
        "C:\Program Files\Python310\python.exe",
        "$env:LOCALAPPDATA\Programs\Python\Python311\python.exe",
        "$env:LOCALAPPDATA\Programs\Python\Python312\python.exe",
        "$env:LOCALAPPDATA\Programs\Python\Python310\python.exe"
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

$PythonExe = Get-PythonExe
if (-not $PythonExe) {
    Write-Host "Python nao encontrado." -ForegroundColor Red
    pause
    exit 1
}

if ((Split-Path -Leaf $PythonExe).ToLowerInvariant() -eq "py.exe") {
    & $PythonExe -3 $AuthScript --auth --acao "teste" --usuario $env:USERNAME --computador $env:COMPUTERNAME --db $DbPath --timeout 60
} else {
    & $PythonExe $AuthScript --auth --acao "teste" --usuario $env:USERNAME --computador $env:COMPUTERNAME --db $DbPath --timeout 60
}

if ($LASTEXITCODE -eq 0) {
    Write-Host "Autenticacao aprovada. Aqui o programa continuaria." -ForegroundColor Green
} else {
    Write-Host "Autenticacao negada ou expirada. Aqui o programa seria bloqueado." -ForegroundColor Red
}
pause
