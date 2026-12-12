@echo off
rem Lanzador Windows para sc repara apt (delega en el .ps1 de esta carpeta)
setlocal
powershell -ExecutionPolicy Bypass -File "%~dp0sc-repara-apt.ps1" %*
exit /b %ERRORLEVEL%
