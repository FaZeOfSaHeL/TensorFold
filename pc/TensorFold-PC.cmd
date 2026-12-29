@echo off
setlocal
title TensorFold PC 0.8.0
if exist "%ProgramFiles%\nodejs\node.exe" (
  "%ProgramFiles%\nodejs\node.exe" "%~dp0bridge.mjs"
) else (
  where.exe node.exe >nul 2>nul
  if errorlevel 1 (
    echo Bitte zuerst Node.js 22 oder neuer installieren.
  ) else (
    node.exe "%~dp0bridge.mjs"
  )
)
pause
