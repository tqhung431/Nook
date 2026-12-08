@echo off
rem Nook restore for Windows:  restore.cmd nook-backup-<date>.tar.gz
rem Puts a backup made with backup.cmd (or ./backup.sh) into this Nook: the database, songs and pictures, and (on a
rem new computer) the settings. It REPLACES this Nook's database, songs and pictures (it asks first).
rem A backup from an older Nook is fine: Nook updates the database by itself when it starts.
setlocal
cd /d "%~dp0"

if "%~1"=="" (
  echo Usage: restore.cmd nook-backup-^<date^>.tar.gz
  pause
  exit /b 1
)
if not exist "%~1" (
  echo Can't find %~1
  pause
  exit /b 1
)
docker info >nul 2>&1
if errorlevel 1 (
  echo Docker isn't running. Open Docker Desktop, wait until it says "running", then try again.
  pause
  exit /b 1
)

set "WORK=%TEMP%\nook-restore-%RANDOM%"
mkdir "%WORK%"
tar -xzf "%~1" -C "%WORK%"
if not exist "%WORK%\database.sql.gz" goto notbackup
if not exist "%WORK%\media.tar" goto notbackup
echo This backup:
type "%WORK%\manifest.txt" 2>nul
echo.

rem A new computer takes the backup's settings (same database password and admin passcode); an existing .env is kept
if not exist .env (
  if exist "%WORK%\env" (
    copy "%WORK%\env" .env >nul
    echo Using the backup's settings ^(.env^).
  ) else (
    copy .env.example .env >nul
  )
) else (
  echo Keeping this computer's .env ^(the backup's copy is not used^).
)

set /p "ANSWER=This replaces this Nook's database, songs and pictures with the backup. Continue? [y/N] "
if /i not "%ANSWER%"=="y" if /i not "%ANSWER%"=="yes" (
  echo Nothing changed.
  rmdir /s /q "%WORK%"
  pause
  exit /b 1
)

echo 1/4 Starting the database...
docker compose up -d --wait db valkey
if errorlevel 1 goto failed
docker compose stop api worker arena web >nul 2>&1

echo 2/4 Restoring the database...
docker compose exec -T db sh -c "psql -v ON_ERROR_STOP=1 -q -U \"$POSTGRES_USER\" -d \"$POSTGRES_DB\" -c \"DROP SCHEMA IF EXISTS drizzle CASCADE; DROP SCHEMA IF EXISTS public CASCADE; CREATE SCHEMA public;\""
if errorlevel 1 goto failed
docker compose exec -T db sh -c "gunzip | psql -v ON_ERROR_STOP=1 -q -U \"$POSTGRES_USER\" -d \"$POSTGRES_DB\" >/dev/null" < "%WORK%\database.sql.gz"
if errorlevel 1 goto failed

echo 3/4 Restoring songs and pictures...
docker compose build api
docker compose run --rm --no-deps -T --entrypoint sh api -c "find /app/media -mindepth 1 -delete && tar -C /app/media -xf -" < "%WORK%\media.tar"
if errorlevel 1 goto failed
docker compose exec -T valkey valkey-cli FLUSHALL >nul
rmdir /s /q "%WORK%"

echo 4/4 Starting Nook...
call start.cmd
exit /b 0

:notbackup
echo That file isn't a Nook backup (no database.sql.gz or media.tar inside).
rmdir /s /q "%WORK%"
pause
exit /b 1

:failed
echo.
echo The restore stopped. See the messages above. Run restore.cmd again once it's fixed.
if exist "%WORK%" rmdir /s /q "%WORK%"
pause
exit /b 1
