#!/usr/bin/env bash
# Run once on the Nook server to get it ready for auto-deploy (docs/deploy-auto.md):
#   ./deploy/enable-auto-deploy.sh
# It makes a deploy key that can only run deploy.sh, and prints what to paste into GitHub.
# Options (environment): DEPLOY_PORT (SSH port, default 22), DEPLOY_HOST (address GitHub uses; found if not given).
set -euo pipefail
cd "$(dirname "$0")/.."
dir=$(pwd)
port=${DEPLOY_PORT:-22}
fail() { echo "[setup] $*" >&2; exit 1; }

command -v git >/dev/null && command -v ssh-keygen >/dev/null || fail "Needs git and ssh-keygen (OpenSSH)."
docker info >/dev/null 2>&1 || fail "This user can't use Docker. Run: sudo usermod -aG docker $USER  then log out and in, and run this again."
[ "$(git rev-parse --abbrev-ref HEAD)" = main ] || fail "Nook here isn't on main. Run: git checkout main"
[ -x deploy.sh ] || fail "deploy.sh is missing. Run: git pull"
if command -v ss >/dev/null && ! ss -ltn | grep -qE "[:.]$port\s"; then
  fail "Nothing is listening for SSH on port $port. Install and start the SSH server first (Ubuntu: sudo apt install openssh-server)."
fi

# The key: made here, so the private part only goes from this computer into GitHub.
mkdir -p ~/.ssh && chmod 700 ~/.ssh
key=~/.ssh/nook-deploy
[ -f "$key" ] || ssh-keygen -q -t ed25519 -N "" -C nook-deploy -f "$key"
line="restrict,command=\"$dir/deploy.sh\" $(cat "$key.pub")"
touch ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys
if ! grep -qF "$(cut -d' ' -f2 "$key.pub")" ~/.ssh/authorized_keys; then
  echo "$line" >> ~/.ssh/authorized_keys
fi

# The address GitHub will use: the Tailscale name if Tailscale runs here, else this computer's name.
tailscale=false
host=${DEPLOY_HOST:-}
if [ -z "$host" ] && command -v tailscale >/dev/null && tailscale status >/dev/null 2>&1; then
  tailscale=true
  host=$(tailscale status --json 2>/dev/null | tr -d '\n ' | grep -o '"Self":{[^}]*"DNSName":"[^"]*"' | sed 's/.*"DNSName":"//; s/\.*"$//')
  host=${host%%.*}
fi
host=${host:-$(hostname)}
[ "$port" = 22 ] && name=$host || name="[$host]:$port"
known=$(for f in /etc/ssh/ssh_host_*_key.pub; do [ -r "$f" ] && echo "$name $(cut -d' ' -f1,2 "$f")"; done)
[ -n "$known" ] || fail "Couldn't read this computer's SSH host keys in /etc/ssh."

rel=${dir#"$HOME"/}
cat <<EOF

Ready. In GitHub: your repo → Settings → Environments → New environment "production", then add:

── Secret DEPLOY_SSH_KEY (everything between the lines) ──
$(cat "$key")
──
── Secret DEPLOY_KNOWN_HOSTS ──
$known
──
Variables:
  DEPLOY_HOST = $host
  DEPLOY_USER = $(id -un)
EOF
[ "$rel" = Nook ] || echo "  DEPLOY_PATH = $dir"
[ "$port" = 22 ] || echo "  DEPLOY_PORT = $port"
if $tailscale; then
  echo "  DEPLOY_VIA_TAILSCALE = true   (also add TS_OAUTH_CLIENT_ID and TS_OAUTH_SECRET: docs/deploy-auto.md step 3)"
fi
cat <<EOF

Keep the DEPLOY_SSH_KEY text private. It can only run deploy.sh on this computer.
To turn auto-deploy off again: delete the "nook-deploy" line in ~/.ssh/authorized_keys.
Then GitHub → Actions → Deploy → Run workflow to try it.
EOF
