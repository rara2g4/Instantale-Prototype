@echo off
setlocal

cd /d "%~dp0server"

set "PYTHON=python"
set "VENV_PY=.venv\Scripts\python.exe"
set "VENV_ACTIVATE=.venv\Scripts\activate.bat"

%PYTHON% --version >nul 2>&1
if errorlevel 1 (
    echo Python was not found. Install Python 3.11 or newer and add it to PATH.
    pause
    exit /b 1
)

if not exist "%VENV_ACTIVATE%" (
    echo Creating virtual environment...
    %PYTHON% -m venv .venv
    if errorlevel 1 (
        echo Failed to create server\.venv.
        pause
        exit /b 1
    )
)

call "%VENV_ACTIVATE%"
if errorlevel 1 (
    echo Failed to activate server\.venv.
    pause
    exit /b 1
)

echo Installing Python dependencies...
%VENV_PY% -m pip install -r requirements.txt
if errorlevel 1 (
    echo Failed to install Python dependencies.
    pause
    exit /b 1
)

if not exist ".env" (
    if exist ".env.example" (
        copy ".env.example" ".env" >nul
        echo Created server\.env from server\.env.example.
    )
)

uvicorn main:app --reload --host 127.0.0.1 --port 8000
