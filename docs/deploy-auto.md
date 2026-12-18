# Auto-deploy: update your Nook server after every merge

When this is set up, every change merged into `main` that passes CI is put on your Nook server automatically.
You don't have to log in to the server and run `git pull`.

It's optional and off until you add the settings below. Nothing changes for people who don't set it up.

## How it works

1. You merge a pull request into `main`.
2. CI runs the tests (the normal `CI` workflow).
3. If CI is green, the **Deploy** workflow (`.github/workflows/deploy.yml`) starts on a GitHub machine.
4. It connects to your server over SSH and runs `./deploy.sh <commit>` in your Nook folder.
5. `deploy.sh` then does the update:
   - It makes a backup first, in `backups/before-deploy/`; the last 5 are kept.
   - It fast-forwards to the new commit.
   - It rebuilds and restarts Nook.
   - It checks that the API, the web app and the game server answer.
6. If the new version doesn't start within 5 minutes, it **goes back to the version that was running**, restarts it,
   and the Deploy run turns red on GitHub. Nook keeps running the old version.

`deploy.sh` refuses to run when:
- someone edited files by hand on the server;
- the server isn't on `main`;
- the commit isn't on `main`;
- another deploy is running.

It does nothing if the server already has that commit.

You can also start a deploy yourself: GitHub → **Actions** → **Deploy** → **Run workflow** (on `main`).

## Which way to connect

| Your server | How GitHub reaches it |
|---|---|
| Cloud server (VM with a public address) | Plain SSH to its address. |
| Home PC | **Tailscale**: the GitHub machine joins your Tailscale network for the few minutes of the deploy. Nothing on your router changes. |

Never open router ports for this.

## Set it up

### The quick way (Linux or macOS server)

Nook must already be installed with `git clone` (see the README) and running, and the computer needs an SSH server.
Run this on the server:

```bash
cd ~/Nook
git pull
./deploy/enable-auto-deploy.sh
```

The script does steps 1 and part of 2 below for you:
- It checks Docker, the branch and the SSH server.
- It makes the deploy key and locks it so it can only run `deploy.sh`.
- It prints the exact secrets and variables to paste into GitHub. With Tailscale, it uses the Tailscale name.

You still create the `production` environment in GitHub yourself and paste those values in.

If the name it prints isn't how GitHub will reach the server (for example, a cloud server's public address), run it
again with the right one: `DEPLOY_HOST=203.0.113.7 ./deploy/enable-auto-deploy.sh`. For another SSH port, add `DEPLOY_PORT=2222`.

The manual steps follow, if you'd rather do it by hand.

### 1. On the server

Nook must already be installed with `git clone` (see the README) and running. Pull once by hand so `deploy.sh` exists:

```bash
cd ~/Nook
git pull
```

The user that GitHub logs in as must be able to run Docker without `sudo`:

```bash
sudo usermod -aG docker $USER   # then log out and in again
```

Make a key just for deploys, on any computer:

```bash
ssh-keygen -t ed25519 -N "" -C nook-deploy -f nook-deploy
```

This gives two files:
- `nook-deploy` is the private key. It goes into GitHub.
- `nook-deploy.pub` is the public key. It goes onto the server.

On the server, add **one line** to `~/.ssh/authorized_keys`. Put the start of the line first, then the whole content of
`nook-deploy.pub`:

```
restrict,command="/home/you/Nook/deploy.sh" ssh-ed25519 AAAA... nook-deploy
```

Use your real path instead of `/home/you/Nook`. This line limits what the key can do:
- It can only run `deploy.sh`.
- It can't open a shell, forward ports or copy files.
- Even if the key leaks, all it can do is update Nook to a commit that is already on `main`.

### 2. In GitHub

Go to your repo → **Settings** → **Environments** → **New environment**, and name it `production`.

Add these **secrets**:

| Secret | Value |
|---|---|
| `DEPLOY_SSH_KEY` | The whole content of the `nook-deploy` file (the private key). |
| `DEPLOY_KNOWN_HOSTS` | The output of `ssh-keyscan -p 22 your-server` run from a computer that can reach the server. For Tailscale, use the server's Tailscale name. |

Then add these **variables**:

| Variable | Value |
|---|---|
| `DEPLOY_HOST` | The server's address, or its Tailscale name (e.g. `nook-pc`). **Auto-deploy is off while this is empty.** |
| `DEPLOY_USER` | The user on the server. |
| `DEPLOY_PATH` | Optional: the Nook folder, if it isn't `Nook` in that user's home. |
| `DEPLOY_PORT` | Optional: the SSH port, if it isn't 22. |
| `DEPLOY_VIA_TAILSCALE` | `true` for a home PC behind Tailscale. |

Optional: in the `production` environment, tick **Required reviewers** and add yourself. Then every deploy waits for
you to press "Approve" on your phone.

### 3. Tailscale (home PC only)

1. Make sure SSH is on and Tailscale is installed on the home PC.
   - On Linux, run `sudo tailscale up --ssh=false`. The normal SSH server is used, not Tailscale SSH.
2. In the Tailscale admin console → **Access controls**, add a tag for GitHub's machines:
   ```json
   "tagOwners": { "tag:ci": ["autogroup:admin"] }
   ```
   Allow it to reach only port 22 of your PC. For example, in `"grants"` (or `"acls"`):
   ```json
   { "src": ["tag:ci"], "dst": ["nook-pc"], "ip": ["22"] }
   ```
3. In **Settings → Trust credentials**, make an OAuth client with the `auth_keys` write scope and the tag `tag:ci`.
4. In GitHub's `production` environment, add two more secrets:
   - `TS_OAUTH_CLIENT_ID`: the OAuth client's ID.
   - `TS_OAUTH_SECRET`: the OAuth client's secret.
5. Set the variable `DEPLOY_VIA_TAILSCALE` to `true`.

The GitHub machine joins as a temporary device and is removed when the run ends.

## Check that it works

GitHub → **Actions** → **Deploy** → **Run workflow**. The log ends with one of these lines:

- `Already up to date (abc1234). Nothing to do.`
- `Done: Nook runs abc1234.`

## When something goes wrong

- **Red Deploy run, "Going back to …":** the new version didn't start. The old one is running again.
  - The log shows the last lines from api, web and arena.
  - Fix the problem in a new commit; the next merge deploys again.
- **The database must go back too.** Code goes back automatically, but database changes (migrations) don't.
  - Migrations only add things, so the old code usually works with the newer database.
  - If it doesn't, restore the backup made just before the deploy. The run's log prints the exact command:
    `./restore.sh backups/before-deploy/nook-backup-….tar.gz`
- **"Files were changed by hand here":** someone edited files on the server.
  - Run `git status` there.
  - Then either commit the change somewhere safe, or undo it with `git stash`.
- **"Another deploy is running":** if no deploy is actually running, one crashed. Delete the `.deploy-lock` folder in Nook's folder.
- **"Permission denied (publickey)":** check the `authorized_keys` line and the `DEPLOY_USER` variable.
- **"Host key verification failed":** run `ssh-keyscan` again and update the `DEPLOY_KNOWN_HOSTS` secret.

## Without GitHub

`./deploy.sh` also works by hand on the server. It gets the newest `main` with the same backup, checks and rollback.

## How it was tested

`deploy.sh` was run against a real Docker install of Nook in the sandbox.

| Test | Result |
|---|---|
| A normal update | Backup made, updated, healthy. |
| A deliberately broken commit (the API exits at start) | Detected, rolled back to the previous version, all services healthy, exit code 1. |
| Edited file, a commit not on `main`, an already-deployed commit, a held lock | Each refused with a clear message. |
| The commit arriving through the forced SSH command (`SSH_ORIGINAL_COMMAND`) | Read correctly. |
| `enable-auto-deploy.sh` on a real SSH server, then SSH with only the printed key and known_hosts, as the workflow does | Deploy ran. Other commands, a shell and port forwarding were refused. A wrong host key was rejected. Running the script twice didn't add the key twice. |

Not tested:
- The workflow itself against a real server, because there isn't one reachable from here.
- The Tailscale step.
- SSH from GitHub's machines.

`actionlint` passes on the workflow.
