@echo off
set KLAYOUT_PATH="C:\Users\NEAL\AppData\Roaming\KLayout\klayout_app.exe"
if not exist %KLAYOUT_PATH% (
    echo [ERROR] KLayout executable not found at %KLAYOUT_PATH%
    echo Please verify your KLayout installation.
    pause
    exit /b 1
)
echo [INFO] Launching KLayout with layout/m68k_core.gds and layout/sky130.lyp...
start "" %KLAYOUT_PATH% "layout\m68k_core.gds" -l "layout\sky130.lyp"
