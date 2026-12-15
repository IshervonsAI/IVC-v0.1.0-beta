@echo off
title IshervonsAI VC - Installer (team server)
echo.
echo  TEAM SERVER MODE: several people will sign in with their own email and password.
echo  Use this ONLY on a PC or office network you trust (the connection is not encrypted).
echo  If you work alone, close this window and use INSTALL-Windows.bat instead.
echo.
pause
set "IVC_TEAM=1"
call "%~dp0INSTALL-Windows.bat"
