@echo off
setlocal
if "%~1"=="" (
  powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0save-names.ps1" -Mode Ask
) else (
  powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0save-names.ps1" -Mode Ask -GameRoot "%~1"
)
set "result=%ERRORLEVEL%"
pause
exit /b %result%
