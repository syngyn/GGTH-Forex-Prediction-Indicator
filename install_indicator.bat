@echo off
setlocal enabledelayedexpansion

title GGTH Indicator Installer

echo.
echo  ================================================================
echo   GGTH FOREX SENTIMENT INDICATOR - Auto Installer
echo  ================================================================
echo.

REM -- Locate the .mq5 source file --
set "SCRIPT_DIR=%~dp0"
set "SRC=%SCRIPT_DIR%ForexSentimentIndicator.mq5"

echo   Looking for: !SRC!

if not exist "!SRC!" (
    echo.
    echo   ERROR: ForexSentimentIndicator.mq5 not found.
    echo   Make sure install_indicator.bat is in the same folder
    echo   as ForexSentimentIndicator.mq5 and try again.
    echo.
    goto :end
)
echo   Found source file OK.
echo.

REM ================================================================
REM  STEP 1 - Copy to all MT5 Indicators folders
REM ================================================================
echo  [1/3]  Searching for MetaTrader 5 terminal folders...

set "MT5_ROOT=%APPDATA%\MetaQuotes\Terminal"
set "COPY_COUNT=0"
set "LAST_IND_DIR="

if not exist "!MT5_ROOT!" (
    echo.
    echo   MetaQuotes folder not found at !MT5_ROOT!
    echo.
    echo   Copy ForexSentimentIndicator.mq5 manually to:
    echo     [Your MT5 Data Folder]\MQL5\Indicators\
    echo   In MT5: File - Open Data Folder - MQL5 - Indicators
    echo.
    goto :manual_steps
)

for /d %%D in ("!MT5_ROOT!\*") do (
    set "CHECK_DIR=%%D\MQL5\Indicators"
    if exist "!CHECK_DIR!" (
        echo   Found : %%D
        copy /Y "!SRC!" "!CHECK_DIR!\ForexSentimentIndicator.mq5" >nul 2>&1
        if !errorlevel! EQU 0 (
            echo          Copied OK
            set "LAST_IND_DIR=!CHECK_DIR!"
            set /a COPY_COUNT+=1
        ) else (
            echo          WARNING: Copy failed - close MetaTrader 5 and try again.
        )
    )
)

echo.
if !COPY_COUNT! EQU 0 (
    echo   No terminal Indicators folders found.
    echo   Copy ForexSentimentIndicator.mq5 manually to:
    echo     [Your MT5 Data Folder]\MQL5\Indicators\
    echo   In MT5: File - Open Data Folder - MQL5 - Indicators
    goto :manual_steps
)

echo   Copied to !COPY_COUNT! terminal folder(s).

REM ================================================================
REM  STEP 2 - Find MetaEditor and auto-compile
REM ================================================================
echo.
echo  [2/3]  Searching for MetaEditor...

set "METAEDITOR="

REM Registry 64-bit
for /f "tokens=2*" %%A in ('reg query "HKLM\SOFTWARE\MetaQuotes\MetaTrader 5" /v "InstallPath" 2^>nul') do set "REG_PATH=%%B"
if defined REG_PATH if exist "!REG_PATH!\metaeditor64.exe" set "METAEDITOR=!REG_PATH!\metaeditor64.exe"

REM Registry 32-bit on 64-bit OS
if not defined METAEDITOR (
    for /f "tokens=2*" %%A in ('reg query "HKLM\SOFTWARE\WOW6432Node\MetaQuotes\MetaTrader 5" /v "InstallPath" 2^>nul') do set "REG_PATH2=%%B"
    if defined REG_PATH2 if exist "!REG_PATH2!\metaeditor64.exe" set "METAEDITOR=!REG_PATH2!\metaeditor64.exe"
)

REM Common paths - one check per line
if not defined METAEDITOR if exist "%ProgramFiles%\MetaTrader 5\metaeditor64.exe"      set "METAEDITOR=%ProgramFiles%\MetaTrader 5\metaeditor64.exe"
if not defined METAEDITOR if exist "%ProgramFiles(x86)%\MetaTrader 5\metaeditor64.exe" set "METAEDITOR=%ProgramFiles(x86)%\MetaTrader 5\metaeditor64.exe"
if not defined METAEDITOR if exist "%ProgramFiles%\MetaTrader5\metaeditor64.exe"        set "METAEDITOR=%ProgramFiles%\MetaTrader5\metaeditor64.exe"
if not defined METAEDITOR if exist "C:\MT5\metaeditor64.exe"                            set "METAEDITOR=C:\MT5\metaeditor64.exe"

if not defined METAEDITOR (
    echo   MetaEditor not found - you will need to compile manually.
    echo   See Step 3 below.
    goto :manual_steps
)

echo   Found : !METAEDITOR!
if not defined LAST_IND_DIR goto :manual_steps

set "COMPILE_TARGET=!LAST_IND_DIR!\ForexSentimentIndicator.mq5"
set "LOG_FILE=%TEMP%\fsi_compile.log"
echo   Compiling...
"!METAEDITOR!" /compile:"!COMPILE_TARGET!" /log:"!LOG_FILE!" >nul 2>&1

echo.
if exist "!LAST_IND_DIR!\ForexSentimentIndicator.ex5" (
    echo   Compile successful - ForexSentimentIndicator.ex5 created.
) else (
    echo   Could not confirm compile. Check log: !LOG_FILE!
    echo   You can also compile manually: open MetaEditor with F4 in MT5 then press F7.
)

REM ================================================================
REM  STEP 3 - What to do next
REM ================================================================
:manual_steps
echo.
echo  ================================================================
echo   [3/3]  HOW TO ATTACH THE INDICATOR
echo  ================================================================
echo.

if not defined METAEDITOR (
    echo   COMPILE FIRST:
    echo   1. In MetaTrader 5, press F4 to open MetaEditor
    echo   2. File - Open - go to your MQL5\Indicators folder
    echo   3. Open ForexSentimentIndicator.mq5
    echo   4. Press F7 -- bottom bar must say: 0 errors, 0 warnings
    echo.
)

echo   ATTACH TO A CHART:
echo   1. Open MetaTrader 5
echo   2. Open any forex chart  (e.g. EURUSD H1)
echo   3. Press Ctrl+N to open the Navigator panel
echo   4. Expand Indicators and find ForexSentimentIndicator
echo   5. Double-click it or drag it onto the chart
echo   6. Leave default inputs and click OK
echo      The dashboard panel appears on the chart immediately
echo.
echo   Keep run_ggth_gui.bat running so data stays fresh.
echo.
echo  ================================================================

:end
echo.
pause
endlocal
