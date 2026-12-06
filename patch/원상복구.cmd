@echo off
setlocal
if "%~1"=="" (
  powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0patch.ps1" -Mode Restore
) else (
  powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0patch.ps1" -Mode Restore -GameRoot "%~1"
)
set "patch_exit=%ERRORLEVEL%"
pause
exit /b %patch_exit%
