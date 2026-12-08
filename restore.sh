#!/usr/bin/env sh
# Nook restore, for macOS and Linux:  ./restore.sh nook-backup-<date>.tar.gz
#
# Puts a backup made with ./backup.sh into this Nook: the database, songs and pictures, and (on a new computer)
# the settings. Use it to move Nook to another computer:
#   1. On the old computer:  ./backup.sh       and copy the file it makes to the new computer
#   2. On the new computer:  install Docker, get Nook (git clone), put the backup file in the Nook folder
#   3. On the new computer:  ./restore.sh nook-backup-<date>.tar.gz
#
# It REPLACES this Nook's database, songs and pictures with the backup's (it asks first; --yes skips the question).
# A backup from an older Nook is fine: Nook updates the database by itself when it starts.
set -e
cd "$(dirname "$0")"

file=$1
yes=$2
if [ -z "$file" ] || [ ! -f "$file" ]; then
  echo "Usage: ./restore.sh nook-backup-<date>.tar.gz [--yes]"
  exit 1
fi
if ! docker info >/dev/null 2>&1; then
  echo "Docker isn't running. Start Docker, then try again."
  exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
tar -xzf "$file" -C "$work"
if [ ! -s "$work/database.sql.gz" ] || [ ! -f "$work/media.tar" ]; then
  echo "That file isn't a Nook backup (no database.sql.gz or media.tar inside)."
  exit 1
fi
echo "This backup:"
cat "$work/manifest.txt" 2>/dev/null || true
echo

# Settings: a new computer takes the backup's .env (same database password, admin passcode, tunnel settings).
# An existing .env is kept: this computer's settings win.
if [ ! -f .env ] && [ -f "$work/env" ]; then
  cp "$work/env" .env
  echo "Using the backup's settings (.env)."
elif [ ! -f .env ]; then
  cp .env.example .env
  echo "Created .env from .env.example."
else
  echo "Keeping this computer's .env (the backup's copy is not used)."
fi

if [ "$yes" != "--yes" ]; then
  printf "This replaces this Nook's database, songs and pictures with the backup. Continue? [y/N] "
  read -r answer
  case "$answer" in y | Y | yes | YES) ;; *) echo "Nothing changed." && exit 1 ;; esac
fi

echo "1/4 Starting the database..."
docker compose up -d --wait db valkey
# Nothing may write while the database is replaced
docker compose stop api worker arena web >/dev/null 2>&1 || true

echo "2/4 Restoring the database..."
# Start from an empty database (Nook's tables live in "public", its migration history in "drizzle")
docker compose exec -T db sh -c 'psql -v ON_ERROR_STOP=1 -q -U "$POSTGRES_USER" -d "$POSTGRES_DB" \
  -c "DROP SCHEMA IF EXISTS drizzle CASCADE; DROP SCHEMA IF EXISTS public CASCADE; CREATE SCHEMA public;"'
docker compose exec -T db sh -c 'gunzip | psql -v ON_ERROR_STOP=1 -q -U "$POSTGRES_USER" -d "$POSTGRES_DB" >/dev/null' <"$work/database.sql.gz"

echo "3/4 Restoring songs and pictures..."
docker compose build -q api >/dev/null 2>&1 || docker compose build api
docker compose run --rm --no-deps -T --entrypoint sh api -c \
  'find /app/media -mindepth 1 -delete && tar -C /app/media -xf -' <"$work/media.tar"

# Cached sign-ins and queues belong to the old data
docker compose exec -T valkey valkey-cli FLUSHALL >/dev/null

echo "4/4 Starting Nook..."
./start.sh

echo
echo "Restored. Everyone keeps their name, PIN, posts, chats, scores and saves."
echo "At the same address, everyone's devices stay signed in. At a new address, people sign in there with name + PIN."
