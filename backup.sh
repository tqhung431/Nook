#!/usr/bin/env sh
# Nook backup, for macOS and Linux:  ./backup.sh            → backups/nook-backup-<date>.tar.gz
#                                     ./backup.sh <folder>   → saves it in that folder instead
#
# One file with everything needed to move Nook to another computer (restore it there with ./restore.sh):
#   database.sql.gz   the database: people, PINs, posts, chats, scores, game saves, habits, lists…
#   media.tar         uploaded songs, their covers, and chat pictures
#   env               your settings (.env): it has the database password and the admin passcode,
#                     so keep the backup somewhere private
#   manifest.txt      when it was made, from which Nook version, how much is in it
# Not in it (made again by themselves): the AI models, Valkey (cache and queues), Caddy's certificates.
#
# Nook can keep running while this runs. Takes seconds for the database; the songs take as long as copying them.
set -e
cd "$(dirname "$0")"

if ! docker info >/dev/null 2>&1; then
  echo "Docker isn't running. Start Docker, then try again."
  exit 1
fi

out_dir=${1:-backups}
mkdir -p "$out_dir"
stamp=$(date +%Y-%m-%d-%H%M)
file="$out_dir/nook-backup-$stamp.tar.gz"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# The database must be running to be copied (the rest of Nook doesn't have to be)
if ! docker compose exec -T db true >/dev/null 2>&1; then
  echo "Starting the database..."
  docker compose up -d --wait db
fi

echo "1/3 Saving the database..."
# pg_dump reads a consistent snapshot, so people can keep using Nook meanwhile.
# --no-owner/--no-privileges: the new computer's database user may have another name.
docker compose exec -T db bash -o pipefail -c \
  'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" --no-owner --no-privileges | gzip -6' >"$work/database.sql.gz"
if [ ! -s "$work/database.sql.gz" ]; then
  echo "The database copy came out empty. Nothing was saved."
  exit 1
fi

echo "2/3 Saving songs and pictures..."
# A short-lived copy of the API's container reads the media volume (works whether Nook is running or not)
docker compose run --rm --no-deps -T --entrypoint tar api -C /app/media -cf - . >"$work/media.tar"

echo "3/3 Saving your settings..."
if [ -f .env ]; then cp .env "$work/env"; else echo "(no .env here: Nook runs with its default settings)"; fi

people=$(docker compose exec -T db sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -tAc "select count(*) from users"' 2>/dev/null || echo "?")
songs=$(docker compose exec -T db sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -tAc "select count(*) from songs"' 2>/dev/null || echo "?")
{
  echo "Nook backup"
  echo "made: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "nook version (git): $(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
  echo "people: $people"
  echo "songs: $songs"
  echo "database: $(du -h "$work/database.sql.gz" | cut -f1)"
  echo "media: $(du -h "$work/media.tar" | cut -f1)"
} >"$work/manifest.txt"

tar -czf "$file" -C "$work" .
chmod 600 "$file" # it holds the passwords in .env

echo
cat "$work/manifest.txt"
echo
echo "Saved: $file ($(du -h "$file" | cut -f1))"
echo "Copy it to the new computer and run there:  ./restore.sh $(basename "$file")"
echo "Keep it private: it contains everyone's data and your .env passwords."
