# Back up Nook, and move it to another computer

`backup.sh` / `backup.cmd` make **one file** with everything Nook needs; `restore.sh` / `restore.cmd` put it back,
on the same computer or a new one. Use them to move Nook (a new PC, a new server, a cloud VM and back), or to
keep a copy before something risky.

## What's in a backup

| In the file | What it is |
| --- | --- |
| `database.sql.gz` | the whole database: people and their PINs (only scrambled), devices, posts, comments, group and private chats, scores, game saves, habits, books, WatchList, admin log, reports |
| `media.tar` | uploaded songs, their covers, and chat pictures |
| `env` | your `.env`: database password, admin passcode, tunnel and other settings |
| `manifest.txt` | when it was made, from which Nook version, how many people and songs |

**Not included**, because Nook makes them again by itself: the AI models (downloaded again when the `ai` profile
starts), Valkey (only a cache and job queues), Caddy's certificates, and the built images.

The file holds **everyone's data and your passwords**: keep it private (it's saved readable only by you), and
delete old copies you don't need. `backups/` is ignored by git, so it never ends up on GitHub.

## Make a backup

Nook can keep running; people can keep using it.

```bash
cd Nook
./backup.sh                  # → backups/nook-backup-2026-12-08-1430.tar.gz
./backup.sh /mnt/usb         # or save it somewhere else
```

Windows: double-click `backup.cmd` (or `backup.cmd D:\somewhere`).

It takes seconds for the database; the songs take as long as copying them. It prints what's inside:

```
people: 12
songs: 86
database: 2.1M
media: 640M
Saved: backups/nook-backup-2026-12-08-1430.tar.gz (612M)
```

## Move Nook to another computer

**On the old computer**

```bash
cd Nook
./backup.sh
```

Copy the file to the new computer, for example from a cloud server to your PC:

```bash
scp you@old-server:Nook/backups/nook-backup-2026-12-08-1430.tar.gz .
```

(or a USB stick, or any file sharing you trust: remember it holds passwords.)

**On the new computer**

1. Install Docker (and Git), then get Nook: `git clone https://github.com/tqhung431/Nook.git && cd Nook`
2. Put the backup file in the `Nook` folder.
3. Restore it:

   ```bash
   ./restore.sh nook-backup-2026-12-08-1430.tar.gz
   ```

   Windows: `restore.cmd nook-backup-2026-12-08-1430.tar.gz`

It asks once before replacing anything, then: starts the database, loads the backup into it, puts the songs and
pictures back, clears the old cache, and starts Nook (the same as `./start.sh`). Done.

- **Settings:** on a new computer (no `.env` yet) the backup's `.env` is used, so the database password, admin
  passcode and other settings come along. If this computer already has a `.env`, that one is kept.
- **Check `.env` after a move** for settings that belonged to the old computer: `BIND_IP`, `COMPOSE_FILE` and
  `PROXY_PORT` (the nginx or quick-tunnel entrance), `COMPOSE_PROFILES`.
- **Older backups are fine:** Nook updates the database by itself when it starts, so a backup from an older Nook
  works with newer code. (Not the other way round: restore with the same or newer Nook.)
- **People:** everyone keeps their name, PIN, posts, chats, scores and saves. If Nook keeps the same address, every
  device stays signed in. At a new address, people open the new one and sign in with their name and PIN.
- **Turn the old one off** once the new one works (`docker compose down` on the old computer), so nobody keeps
  using the old copy by mistake.

**Remote access after a move:** Tailscale: install it on the new computer and run `tailscale serve --bg 80` there
(docs/stage-20.md). Quick tunnel: start `cloudflared` on the new computer; it gets a new address. Cloudflare Tunnel
with Access: move the tunnel's token (in `.env`, so it came along) and start the `tunnel` profile.

## Restore on the same computer

`./restore.sh <file>` also puts an older backup back on the same Nook. Everything added since that backup is gone
(it asks first). `--yes` skips the question, for scripts.

## Backups every night (optional)

Linux / macOS, with cron (`crontab -e`), every night at 3:15, keeping the last 7:

```
15 3 * * * cd /home/you/Nook && ./backup.sh >/dev/null 2>&1 && ls -1t backups/nook-backup-*.tar.gz | tail -n +8 | xargs -r rm
```

A backup on the same disk doesn't help if the disk dies: copy one to another place now and then.

## How it was tested

A full Nook in Docker (the same images as a real install): a person with a PIN, an uploaded song, a group post and
a chat picture; `./backup.sh`; then `docker compose down -v` and `.env` deleted (like a brand-new computer);
`./restore.sh … --yes`. After it: signing in with the name and PIN works (a wrong PIN doesn't), the song plays, the
post and the picture are there, the database password is the same, and a browser that was signed in before is still
signed in. Also tested: restoring over a Nook that has other data (it's replaced), backing up while Nook is stopped,
and refusing a file that isn't a Nook backup. CI does the backup → wipe → restore on every push (Docker job).

**Not tested:** the Windows scripts (`backup.cmd`, `restore.cmd`) on a real Windows PC, and a backup of many
gigabytes of songs (it's a plain copy, so it takes as long as copying the files).
