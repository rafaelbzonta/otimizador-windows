@echo off
title Otimizador do Windows
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Otimizador.ps1"
if errorlevel 1 pause
