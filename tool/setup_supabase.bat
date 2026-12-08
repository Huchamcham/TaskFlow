@echo off
rem Links this folder to your hosted Supabase project and creates the database.
cd /d "%~dp0\.."
echo.
echo Step 1 of 3: sign in to Supabase. A browser window will open.
call npx -y supabase@latest login
if errorlevel 1 goto failed
echo.
echo Step 2 of 3: link this folder to your project.
set /p REF=Paste your Project ID (Project Settings, General) and press Enter: 
call npx -y supabase@latest link --project-ref %REF%
if errorlevel 1 goto failed
echo.
echo Step 3 of 3: create the tables, security rules, and file storage.
call npx -y supabase@latest db push --remote
if errorlevel 1 goto failed
echo.
echo Done. Your Supabase database is ready.
pause
exit /b 0
:failed
echo.
echo Something went wrong. Copy the messages above and send them to Claude.
pause
exit /b 1
