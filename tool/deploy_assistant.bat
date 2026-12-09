@echo off
rem Stores the AI key on your Supabase server, adds the daily message allowance, and deploys the assistant.
cd /d "%~dp0\.."
echo.
echo This sends your Gemini API key straight to your Supabase project as a secret.
echo It is not saved in this folder or in the app.
echo If you already added AI_API_KEY in the Supabase dashboard, just press Enter to skip this step.
echo.
set TOKEN=
set /p TOKEN=Paste your Gemini API key from Google AI Studio and press Enter: 
if "%TOKEN%"=="" goto database
call npx -y supabase@latest secrets set AI_API_KEY=%TOKEN%
set TOKEN=
if errorlevel 1 goto failed
:database
echo.
echo Adding the assistant tables to the database.
call npx -y supabase@latest db push --remote
if errorlevel 1 goto failed
echo.
echo Deploying the assistant.
call npx -y supabase@latest functions deploy assistant --use-api
if errorlevel 1 goto failed
echo.
echo Done. The assistant is live.
pause
exit /b 0
:failed
echo.
echo Something went wrong. Copy the messages above and send them to Claude.
pause
exit /b 1
