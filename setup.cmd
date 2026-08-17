@echo off
rem Double-click entry point for the agent-notify wizard.
rem powershell.exe (5.1) is used deliberately: the toast APIs in notify.ps1
rem are WinRT and cannot be loaded from PowerShell 7.
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0setup.ps1"
