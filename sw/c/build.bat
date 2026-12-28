@echo off
REM Builds main.c (+ hal.c, delay.s, crt0.s) into program.hex
REM Needs: cc65 (cl65 in PATH) and Python 3.
REM CPU_HZ must match top.v:  27000000 / CE_DIV   (CE_DIV = 4  ->  6750000)
set CPU_HZ=6750000

cl65 --cpu 6502 -t none -O -C fpga6502.cfg -D CPU_HZ=%CPU_HZ% -m program.map -o program.bin crt0.s main.c hal.c delay.s 
if errorlevel 1 exit /b 1
python ..\bin2hex.py program.bin program.hex
if errorlevel 1 exit /b 1
echo.
echo OK: program.hex written ^(see program.map for sizes^).
echo Copy it to the Gowin project folder and rebuild the FPGA.
