@echo off
setlocal EnableExtensions
set "APP_NAME=tma"
set "SRC_DIR=%~dp0"
if "%SRC_DIR:~-1%"=="\" set "SRC_DIR=%SRC_DIR:~0,-1%"
set "ROOT=%USERPROFILE%\TMWorks"
set "DEST=%ROOT%\%APP_NAME%"

if not exist "%SRC_DIR%\tma.exe" (
  echo install: tma.exe not found in %SRC_DIR%
  exit /b 1
)
if /I "%SRC_DIR%"=="%DEST%" (
  echo install: already running from the installed folder: %DEST%
  exit /b 0
)
if not exist "%ROOT%" mkdir "%ROOT%" >nul 2>nul
if exist "%DEST%" rmdir /s /q "%DEST%"
if exist "%DEST%" (
  echo install: cannot remove old installation: %DEST%
  exit /b 1
)
xcopy "%SRC_DIR%\*" "%DEST%\" /e /i /h /y /q >nul
if errorlevel 1 (
  echo install: copy failed
  exit /b 1
)
echo Installed tma to: %DEST%
echo Run: "%DEST%\tma.exe"
exit /b 0
