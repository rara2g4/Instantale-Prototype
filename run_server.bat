@echo off
setlocal

cd /d "%~dp0server"

if not exist ".venv\Scripts\activate.bat" (
    echo server\.venv was not found.
    echo Run initial setup first:
    echo   cd server
    echo   python -m venv .venv
    echo   .venv\Scripts\activate
    echo   pip install -r requirements.txt
    exit /b 1
)

call ".venv\Scripts\activate.bat"
uvicorn main:app --reload --host 127.0.0.1 --port 8000
