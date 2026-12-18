@echo off
rem Nook backup for Windows: double-click backup.cmd (saves in the "backups" folder), or run: backup.cmd D:\somewhere
rem One file with everything needed to move Nook to another computer: the database, uploaded songs and chat
rem pictures, and your settings (.env, which holds passwords: keep the backup private). Restore it with restore.cmd.
rem Not in it (made again by themselves): the AI models, Valkey (cache and queues), Caddy's certificates.
setlocal
cd /d "%~dp0"

docker info >nul 2>&1
if errorlevel 1 (
  echo Docker isn't running. Open Docker Desktop, wait until it says "running", then try again.
  pause
  exit /b 1
)

set "OUT=%~1"
if "%OUT%"=="" set "OUT=backups"
if not exist "%OUT%" mkdir "%OUT%"
for /f %%i in ('powershell -NoProfile -Command "Get-Date -Format yyyy-MM-dd-HHmm"') do set "STAMP=%%i"
set "FILE=%OUT%\nook-backup-%STAMP%.tar.gz"
set "WORK=%TEMP%\nook-backup-%STAMP%"
if exist "%WORK%" rmdir /s /q "%WORK%"
mkdir "%WORK%"

docker compose exec -T db true >nul 2>&1
if errorlevel 1 (
  echo Starting the database...
  docker compose up -d --wait db
)

echo 1/3 Saving the database...
docker compose exec -T db bash -o pipefail -c "pg_dump -U \"$POSTGRES_USER\" -d \"$POSTGRES_DB\" --no-owner --no-privileges | gzip -6" > "%WORK%\database.sql.gz"
if errorlevel 1 goto failed
for %%f in ("%WORK%\database.sql.gz") do if %%~zf==0 goto failed

echo 2/3 Saving songs and pictures...
docker compose run --rm --no-deps -T --entrypoint tar api -C /app/media -cf - . > "%WORK%\media.tar"
if errorlevel 1 goto failed

echo 3/3 Saving your settings...
if exist .env copy .env "%WORK%\env" >nul

(
  echo Nook backup
  echo made: %STAMP%
) > "%WORK%\manifest.txt"
for /f %%i in ('git rev-parse --short HEAD 2^>nul') do echo nook version ^(git^): %%i>> "%WORK%\manifest.txt"
for /f %%i in ('docker compose exec -T db sh -c "psql -U \"$POSTGRES_USER\" -d \"$POSTGRES_DB\" -tAc \"select count(*) from users\""') do echo people: %%i>> "%WORK%\manifest.txt"
for /f %%i in ('docker compose exec -T db sh -c "psql -U \"$POSTGRES_USER\" -d \"$POSTGRES_DB\" -tAc \"select count(*) from songs\""') do echo songs: %%i>> "%WORK%\manifest.txt"

rem tar.exe comes with Windows 10 (1803) and newer
tar -czf "%FILE%" -C "%WORK%" .
if errorlevel 1 goto failed
rmdir /s /q "%WORK%"

echo.
echo Saved: %FILE%
echo Copy it to the new computer and run there:  restore.cmd nook-backup-%STAMP%.tar.gz   (or ./restore.sh on Linux/macOS)
echo Keep it private: it contains everyone's data and your .env passwords.
pause
exit /b 0

:failed
echo.
echo The backup didn't work. See the messages above. Nothing was saved.
if exist "%WORK%" rmdir /s /q "%WORK%"
pause
exit /b 1
