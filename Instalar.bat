@echo off
setlocal EnableExtensions EnableDelayedExpansion

set "BASE=%~dp0"
set "COUNT=0"

for %%F in ("%BASE%*.ps1") do (
    set /a COUNT+=1
    set "PS1_!COUNT!=%%~fF"
    set "NAME_!COUNT!=%%~nxF"
)

if "%COUNT%"=="0" (
    echo ERRO: nenhum arquivo .ps1 encontrado nesta pasta.
    echo Pasta: %BASE%
    pause
    exit /b 1
)

if "%COUNT%"=="1" (
    set "TARGET=!PS1_1!"
    goto RUN
)

echo.
echo Arquivos PowerShell encontrados nesta pasta:
echo.
for /L %%I in (1,1,%COUNT%) do (
    echo   %%I - !NAME_%%I!
)
echo.
set /p "CHOICE=Escolha o numero do script para executar como Administrador: "

if not defined CHOICE (
    echo ERRO: nenhuma opcao informada.
    pause
    exit /b 1
)

set "TARGET=!PS1_%CHOICE%!"
if not defined TARGET (
    echo ERRO: opcao invalida.
    pause
    exit /b 1
)

:RUN
echo.
echo Executando como Administrador:
echo %TARGET%
echo.

powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process powershell.exe -Verb RunAs -WorkingDirectory '%BASE%' -ArgumentList '-NoProfile -ExecutionPolicy Bypass -File ""%TARGET%""'"

endlocal
