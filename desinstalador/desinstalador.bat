@echo off
setlocal

set "SCRIPT=%~dp0desinstalador_AutWebQR_Cookie.ps1"

if not exist "%SCRIPT%" (
    echo ERRO: desinstalador_AutWebQR_Cookie.ps1 nao encontrado.
    pause
    exit /b 1
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process powershell.exe -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -File ""%SCRIPT%""'"

endlocal
