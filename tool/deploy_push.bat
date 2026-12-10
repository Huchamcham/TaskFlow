@echo off
rem Stores the Firebase key on your Supabase server, adds the push tables, and deploys the push function.
cd /d "%~dp0\.."
echo.
echo This sends your Firebase service account key straight to your Supabase project as a secret.
echo It is not copied into this folder or the app. Keep the downloaded .json file out of the taskflow folder.
echo If you already set FCM_SERVICE_ACCOUNT before, just press Enter to skip this step.
echo.
set KEYFILE=
set /p KEYFILE=Drag the downloaded Firebase key (.json) into this window, then press Enter: 
if "%KEYFILE%"=="" goto database
set KEYFILE=%KEYFILE:"=%
if not exist "%KEYFILE%" (
  echo That file was not found: %KEYFILE%
  goto failed
)
set ENCODED=
for /f "usebackq delims=" %%k in (`powershell -NoProfile -Command "[Convert]::ToBase64String([IO.File]::ReadAllBytes($env:KEYFILE))"`) do set ENCODED=%%k
if "%ENCODED%"=="" goto failed
call npx -y supabase@latest secrets set FCM_SERVICE_ACCOUNT=%ENCODED%
set ENCODED=
if errorlevel 1 goto failed
:database
echo.
echo Adding the push notification tables to the database.
call npx -y supabase@latest db push --remote
if errorlevel 1 goto failed
echo.
echo Deploying the push function.
call npx -y supabase@latest functions deploy push --use-api
if errorlevel 1 goto failed
echo.
echo Done. Push notifications are live.
pause
exit /b 0
:failed
echo.
echo Something went wrong. Copy the messages above and send them to Claude.
pause
exit /b 1
