@echo off
rem Runs TaskFlow against your Supabase project, using the keys in config.local.json.
cd /d "%~dp0\.."
if not exist config.local.json (
  echo config.local.json is missing. Ask Claude to create it, or copy config.example.json.
  pause
  exit /b 1
)
call flutter run --dart-define-from-file=config.local.json
pause
