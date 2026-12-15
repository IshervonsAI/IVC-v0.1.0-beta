@echo off
title IshervonsAI VC - Uninstall
echo.
echo  This stops IshervonsAI VC, removes it from Windows start-up and removes its
echo  private tools (Git, Node.js, Python and uv in the IshervonsAI folder).
echo  Your projects are KEPT unless you choose to delete them next.
echo.
set "DELETEALL="
set /p DELETEALL=Type YES in capital letters to ALSO delete all your projects, or just press Enter to keep them: 
set "IVC_UNINSTALL=1"
if "%DELETEALL%"=="YES" set "IVC_PURGE=1"
set "HERE=%~dp0"
rem A folder cannot be deleted while it is the current folder, so step out of it.
cd /d "%TEMP%"
rem Everything after this point is one block: if this file is inside the folder
rem being deleted, Windows has already read the block and still finishes it.
(
  powershell -NoProfile -ExecutionPolicy Bypass -File "%HERE%install.ps1"
  echo.
  echo  Done.
  pause
  exit
)
