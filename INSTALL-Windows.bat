@echo off
title IshervonsAI VC - Installer
echo.
echo  Installing IshervonsAI VC. Keep this window open until it says it is finished.
echo  Everything it needs is downloaded into your IshervonsAI folder.
echo  No administrator rights are needed.
echo.
if "%IVC_REPO%"=="" set "IVC_REPO=IshervonsAI/IVC"
set "HERE=%~dp0"
rem 1) The setup folder (IshervonsAI-Windows-Setup.zip): install from its own
rem    dist folder. The installer checks the IshervonsAI signature there too.
if exist "%HERE%dist\SHA256SUMS" if exist "%HERE%install.ps1" (
  set "IVC_DOWNLOAD_BASE=%HERE%dist"
  powershell -NoProfile -ExecutionPolicy Bypass -File "%HERE%install.ps1"
  goto done
)
rem 2) Just this file: the installer comes from the official repository.
powershell -NoProfile -ExecutionPolicy Bypass -Command "[Net.ServicePointManager]::SecurityProtocol='Tls12'; try { $s = irm ('https://raw.githubusercontent.com/' + $env:IVC_REPO + '/main/install.ps1') } catch { Write-Host 'The installer could not be downloaded. Check the internet connection and try again.' -ForegroundColor Red; exit 1 }; iex $s"
:done
echo.
pause
