#!/usr/bin/env sh
# Update Nook on this computer to the newest "main", safely. GitHub Actions runs it over SSH after every merge that
# passed CI (.github/workflows/deploy.yml, setup: docs/deploy-auto.md). You can also run it by hand:  ./deploy.sh
#
#   1. checks this folder is a clean copy of main (nothing edited by hand that an update would overwrite)
#   2. makes a backup first (backups/before-deploy/, the last 5 are kept)
#   3. moves to the new code, rebuilds and restarts Nook (like start.sh)
#   4. checks the API, the website and the game server answer; if not, goes back to the code it had before,
#      starts that again, and fails (so GitHub shows a red ✗)
#
# The commit to deploy can be given ("./deploy.sh 1a2b3c4"); it must be on main. With an SSH key restricted to this
# script (command="…/deploy.sh" in authorized_keys), the commit arrives in SSH_ORIGINAL_COMMAND instead.
set -e
cd "$(dirname "$0")"

want=${1:-}
if [ -z "$want" ] && [ -n "${SSH_ORIGINAL_COMMAND:-}" ]; then want=${SSH_ORIGINAL_COMMAND##* }; fi
case "$want" in
  *[!0-9a-f]*) want="" ;; # anything but a commit id (e.g. the script's own path) means "the newest main"
esac

say() { echo "[deploy] $*"; }

# One deploy at a time (two merges close together)
if ! mkdir .deploy-lock 2>/dev/null; then
  say "Another deploy is running (or one crashed: remove the .deploy-lock folder). Stopping."
  exit 1
fi
trap 'rmdir .deploy-lock 2>/dev/null || true' EXIT

if ! docker info >/dev/null 2>&1; then
  say "Docker isn't running (or this user may not use it: add it to the docker group)."
  exit 1
fi
if [ "$(git rev-parse --abbrev-ref HEAD)" != "main" ]; then
  say "This copy of Nook is on branch '$(git rev-parse --abbrev-ref HEAD)', not main. Run: git checkout main"
  exit 1
fi
if ! git diff --quiet || ! git diff --cached --quiet; then
  say "Files were changed by hand here (git status shows them). Commit or undo them first: git stash"
  exit 1
fi

git fetch --quiet origin main
target=$(git rev-parse origin/main)
if [ -n "$want" ]; then
  if ! git merge-base --is-ancestor "$want" origin/main 2>/dev/null; then
    say "Commit $want isn't on main. Stopping."
    exit 1
  fi
  if git merge-base --is-ancestor "$want" HEAD; then
    say "Already running $want or newer ($(git rev-parse --short HEAD)). Nothing to do."
    exit 0
  fi
  target=$want
fi
before=$(git rev-parse HEAD)
if [ "$before" = "$target" ]; then
  say "Already up to date ($(git rev-parse --short HEAD))."
  exit 0
fi
say "Updating $(git rev-parse --short "$before") → $(git rev-parse --short "$target")"
git log --oneline "$before..$target" | sed 's/^/[deploy]   /' | head -20

say "Backing up first..."
mkdir -p backups/before-deploy
./backup.sh backups/before-deploy >/dev/null
ls -1t backups/before-deploy/nook-backup-*.tar.gz | tail -n +6 | xargs rm -f
say "Backup: $(ls -1t backups/before-deploy/nook-backup-*.tar.gz | head -1)"

start() {
  docker compose up -d --build --remove-orphans
  # Caddy reads the Caddyfile through a file mount: recreate it so a changed Caddyfile takes effect (as start.sh)
  docker compose up -d --no-deps --force-recreate caddy
}

# Answering = the API's health check passes, and the website and game server reply (from inside Docker's network,
# so it works whatever ports and addresses Caddy uses)
healthy() {
  docker compose exec -T api node -e "
    const get = (u) => fetch(u).then((r) => { if (!r.ok) throw new Error(u + ' ' + r.status); });
    Promise.all([get('http://127.0.0.1:4000/health'), get('http://web:3000/'), get('http://arena:4100/health')])
      .then(() => process.exit(0), (e) => { console.error(String(e)); process.exit(1); });" >/dev/null 2>&1
}
wait_healthy() {
  i=0
  while [ $i -lt $((${DEPLOY_WAIT_SECONDS:-300} / 5)) ]; do # up to 5 minutes (the API runs database updates first)
    if healthy; then return 0; fi
    i=$((i + 1))
    sleep 5
  done
  return 1
}

git merge --quiet --ff-only "$target"
say "Building and restarting..."
if start && wait_healthy; then
  say "Done: Nook runs $(git rev-parse --short HEAD)."
  exit 0
fi

say "The new version didn't start properly. Going back to $(git rev-parse --short "$before")..."
docker compose logs --tail 30 api web arena 2>/dev/null | sed 's/^/[deploy]   /' || true
git reset --quiet --hard "$before"
start || true
if wait_healthy; then
  say "Back on $(git rev-parse --short "$before") and running. The update was NOT applied."
else
  say "The old version doesn't answer either. Check: docker compose ps, docker compose logs api"
fi
say "If the database must go back too: ./restore.sh $(ls -1t backups/before-deploy/nook-backup-*.tar.gz | head -1)"
exit 1
