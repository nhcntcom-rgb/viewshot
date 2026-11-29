@echo off
rem Ky so viewshot bang YubiKey va xuat bo cai vao thu muc outputs.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0sign.ps1" %*
echo.
pause
