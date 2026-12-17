@echo off
setlocal
set "REPO_DIR=%~dp0"
if "%REPO_DIR:~-1%"=="\" set "REPO_DIR=%REPO_DIR:~0,-1%"
set "CLEAN_FLAG=0"
if /I "%~1"=="clean" set "CLEAN_FLAG=1"

wsl -d Ubuntu -e true >nul 2>&1
if errorlevel 1 (
    echo Ubuntu WSL distribution not found.
    echo Run this in PowerShell first, then re-run build-wsl.bat:
    echo   wsl --install -d Ubuntu
    pause
    exit /b 1
)

wsl -d Ubuntu -- bash -eu -c 'SRC="$(wslpath -u "$1")"; exec bash "${SRC%/}/scripts/wsl-build.sh" "$SRC" "$2"' _ "%REPO_DIR%" "%CLEAN_FLAG%"
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" (
    echo Build failed with exit code %RC%.
    pause
    exit /b %RC%
)

echo.
echo ISO ready at: %REPO_DIR%\kramer-os-1.0.iso
pause
