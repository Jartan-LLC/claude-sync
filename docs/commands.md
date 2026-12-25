# Commands

Every command and flag, what `setup` checks, and what to do about errors whose message
leaves the fix out. `claude-sync help` prints the same commands and flags.

## Commands and flags

| Command | Does |
|---|---|
| `setup --volume NAME` | Syncs the Docker volume NAME that holds `~/.claude` |
| `setup --path DIR` | Syncs the directory DIR on this host |
| `setup` | Applies this version to the instance already set up, keeping its target |
| `upgrade` | Installs the newest release that is not breaking and applies it to every running instance on this host |
| `pair DEVICE-ID` | Syncs with the device DEVICE-ID; run on both devices |
| `unpair DEVICE-ID` | Removes the device DEVICE-ID from every device; run it on any device |
| `uninstall` | Removes claude-sync's container and Syncthing state, or its folder from your own Syncthing |
| `backup DIR` | Writes an archive of the whole synced folder to DIR, then removes older ones there |
| `restore ARCHIVE --volume NAME` | Extracts a backup over the Docker volume NAME |
| `restore ARCHIVE --path DIR` | Extracts a backup over the directory DIR on this machine |
| `status` | Shows how the instance is set up and syncs, its devices, and whether a newer release is out |
| `list` | Lists this host's instances and marks the one commands act on |
| `use NAME` | Makes later commands act on instance NAME |
| `version` | Prints claude-sync's version |
| `help` | Prints the commands and flags |

| Flag | With | Does |
|---|---|---|
| `--use-host-syncthing` | `setup --path` | Uses the Syncthing already running as you on this host ([Using your own Syncthing](own-syncthing.md)) |
| `--private` | `setup`, not with `--use-host-syncthing` | Turns off global discovery, relays and NAT traversal ([Private networks](pairing.md#private-networks)) |
| `--public` | `setup`, not with `--use-host-syncthing` | Returns a private device to Syncthing's defaults |
| `--gui-port PORT` | `setup`, not with `--use-host-syncthing` | Fixes the web UI port, from 1024 to 65535 |
| `--sync-port PORT` | `setup`, not with `--use-host-syncthing` | Fixes the sync port, from 1024 to 65535 |
| `--backup-dir DIR` | `setup` | Runs `backup DIR` daily ([Daily backups](#daily-backups)) |
| `--no-backup` | `setup` | Removes the daily backup |
| `--keep` | `pair` | Keeps this device's files instead of joining ([Joining](pairing.md#joining)) |
| `--address tcp://HOST:PORT` | `pair` | Where to reach the other device; required when global discovery is off here (a `--private` device, or your own Syncthing with it off) |
| `--keep-weekly N` | `backup`, or `setup` with `--backup-dir` or an existing daily backup | Keeps the newest archive of each of the last N weeks that have one; default 4 |
| `--keep-monthly N` | `backup`, or `setup` with `--backup-dir` or an existing daily backup | Keeps the newest archive of each of the last N months that have one; default 6 |

A command acts on the instance `CLAUDE_SYNC_NAME` names or, when it is unset, on the one
selected with `use` (see [Several instances on one host](#several-instances-on-one-host)).

## setup

`setup` refuses a root-owned target: `chown` it to the user who runs Claude Code. It is
safe to re-run, rewrites `.stignore` each time from the ignore list built into claude-sync
and has Syncthing apply it at once, and prints this device's ID. It fails, with
Syncthing's message, if Syncthing cannot sync the folder, and fails too if Syncthing's API
never answers. It does not wait for Syncthing's first scan, which takes minutes on a large
`~/.claude`: while the scan goes on, it says so and gives the web UI's address to follow it.

In its own container, `setup` also prints the web UI port and the sync port: Syncthing's
usual 8384 and 22000, or free ports Syncthing picks on the first run when another program,
such as another Syncthing, holds those. `--gui-port` and `--sync-port` choose them
instead, and later runs keep them. Swapping the two ports with each other leaves the sync
port down for about a minute, until Syncthing retries it. If another program later takes
the web UI port, Syncthing cannot start its web UI and `setup` cannot move it: free that
port again.

With no `--volume` or `--path`, `setup` applies this version to the instance already set
up, with the target it syncs, as after an upgrade with `dnf`. Ports, `--private` and the
daily backup stay as they are unless given again. With your own Syncthing, it applies to
claude-sync's folder there. With no instance set up, it prints the usage, or, when Docker
is installed but cannot be reached, says so.

Each instance records the version of claude-sync that last set it up. When that version
is older than the one installed, `pair` and `unpair` say so, with the `setup` command to
run. They also do when the instance has no record, as one set up by 0.1.1 or earlier, or
records `dev`, as one set up from a checkout. They do not when one pre-release of a
version, such as 0.5.0-rc.1, set up the instance and another, such as 0.5.0-rc.2, is
installed: after installing it, run `setup` yourself.

## upgrade

```bash
claude-sync upgrade
```

Installs the newest release that is not breaking, then runs `setup`, with no target, for
each running instance on this host whose recorded version is older, missing or `dev`,
claude-sync's folder in your own Syncthing included. Run again, it catches up only the
instances an earlier run missed.

- It does not install a breaking release: it says the release is out and links its notes,
  which say how to upgrade by hand. A breaking release has a new major version, or a new
  minor version while the major is 0. Pre-releases are left out.
- Stopped instances, and instances with only their Syncthing state left, are listed and
  left as they are.
- It checks the download against the release's `claude-sync.sha256`. To check its
  attestation too, run `gh attestation verify` afterwards, as in
  [Check the download](install.md#check-the-download).
- An RPM install is upgraded with `sudo dnf upgrade --refresh claude-sync` (see
  [Upgrading](install.md#upgrading)).

## status

```bash
claude-sync status
```

Shows the instance `claude-sync list` marks, without changing anything:

```text
Instance:        claude-sync
Syncthing:       in container claude-sync
Syncs:           volume claude-data
Web UI:          http://127.0.0.1:8384
Device ID:       THIS-DEVICE-ID
Sync port:       22000
Network:         public
Folder:          idle
Conflict copies: 2
Backup:          daily to /home/user/claude-backups; timer enabled
Installed:       claude-sync 0.4.0
Newer release:   none
Devices:
  laptop LAPTOP-DEVICE-ID
    connected directly at tcp://192.168.1.20:22000; has 100% of the folder
  desktop DESKTOP-DEVICE-ID
    not connected, last seen 2026-11-06T18:02:11Z; has 97% of the folder, as far as this device knows
```

Conflict copies are explained in [Recovering files](recovering-files.md).

`Backup` shows the instance's daily backup, read-only: its target directory and whether
the timer is `enabled`, `disabled` or `absent`, or `none; timer absent` when there is no
daily backup. It never starts a stopped container.

## Several instances on one host

`CLAUDE_SYNC_NAME` names an instance: its container and the volume that holds its
Syncthing state. Under different names, one host can sync several `~/.claude` volumes or
directories, each as a device of its own:

```bash
CLAUDE_SYNC_NAME=claude-work claude-sync setup --volume work-claude
claude-sync use claude-work
claude-sync pair OTHER-ID
```

`claude-sync list` lists this host's instances and marks the one commands act on.
`claude-sync use NAME` makes later commands act on NAME, in every shell, until
`claude-sync use claude-sync` or `uninstall` of that instance. `CLAUDE_SYNC_NAME`, when
set, wins over the selection.

In `list`, `state only` is an instance whose container is gone but whose Syncthing state,
with its device ID, is left; `setup` under its name uses it again.

Each instance gets ports of its own, which `setup` and `status` print, as long as the
other instances are running when it first starts: Syncthing takes free ports only then.
Each needs a target of its own too: `setup` refuses a volume or directory that another
Syncthing container mounts, running or stopped. A name other than the default,
`claude-sync`, can't be combined with `--use-host-syncthing`, since your own Syncthing
holds one claude-sync folder; neither can `--gui-port` or `--sync-port`, since you set
that Syncthing's ports in Syncthing itself.

## uninstall

```bash
claude-sync uninstall
```

Removes the instance `claude-sync list` marks: its container with the anonymous volume it
has at `/var/syncthing`, this device's Syncthing state, including its device ID, and its
[daily backup](#daily-backups), whose archives stay. Your `~/.claude` is untouched; the
files Syncthing and claude-sync keep in it stay
([Caveats](caveats.md#syncthings-and-claude-syncs-files)). If another container uses that
anonymous volume, `uninstall` removes the rest and fails with [`kept volume`](#errors).

With your own Syncthing, see [Using your own Syncthing](own-syncthing.md#uninstall).

## backup

```bash
claude-sync backup ~/claude-backups
```

Writes the whole synced folder to an archive in the directory, such as
`claude-sync-20261107T120000Z.tar.gz` (the instance name and the time in UTC), then removes
older archives there. The archive is an ordinary file: copy it to any device and restore it
there.

- It holds everything in the folder, the files that do not sync included, such as this
  device's login in `.credentials.json`.
- With your own Syncthing, `backup` uses this host's `tar`. With a `tar` other than GNU or
  BusyBox, a backup taken while files change fails.

### Which archives it keeps

Of this instance's archives in the directory, `backup` keeps the one it just wrote, the
newest of each of the last `--keep-weekly` weeks that have one (default 4), and the newest
of each of the last `--keep-monthly` months that have one (default 6). 0 turns a rule off.
The counts choose how many weeks and months to keep, not how many archives each holds: of
the archives in a kept week or month, only the newest is kept. It removes the other
archives.

Give each device a directory of its own: two devices backing up the same instance name into
one directory remove each other's archives.

### Daily backups

```bash
claude-sync setup --backup-dir ~/claude-backups
```

Runs `backup` into the directory every day through a systemd user timer, so it needs
systemd. It keeps `backup`'s default `--keep-weekly` and `--keep-monthly`, or the values
given with `setup --keep-weekly N` and `--keep-monthly N`; later runs of `setup` keep
those values. Those counts choose how many weeks and months to keep, not how many
archives each holds: `backup` keeps only the newest archive of each week and month, so
daily runs within one week replace that week's archive rather than keeping every day's.
To keep every day's archive, run `backup` on a schedule of your own that writes each run
to a directory of its own.
The timer runs
while you are logged in, and a day missed while you were logged out runs at your next
login. Each instance has a timer of its own, named after it: `claude-sync-backup.timer`
for the default instance. Later runs of `setup` keep it; `setup --no-backup` and
`uninstall` remove it. A timer you disabled stays disabled until you give `--backup-dir`
again.

The timer runs `backup` in systemd's environment, which lacks what only your shell sets.
If `backup` needs such a variable, such as `DOCKER_HOST` for rootless Docker, or a `PATH`
that finds your own Syncthing, also set it in a `.conf` file in `~/.config/environment.d/`,
then run `systemctl --user daemon-reload` so that the next backup gets it.

## restore

```bash
claude-sync restore ~/claude-backups/claude-sync-20261107T120000Z.tar.gz --volume claude-data
claude-sync restore ~/claude-backups/claude-sync-20261107T120000Z.tar.gz --path ~/.claude
```

Extracts an archive over the target, on any device, whether or not claude-sync is set up
there. It overwrites the files the archive holds, those that do not sync included, and
removes nothing: files made since the backup stay.

- `--volume`: the volume must exist and not be owned by root, as for `setup`.
- `--path`: a directory on this machine. `restore` uses this machine's `tar` and needs no
  Docker.

In a folder that syncs, the restored files reach every device. [Recovering
files](recovering-files.md#from-a-backup) says what to do after a restore there, and how to
restore with `tar` alone.

## Environment variables

| Variable | Effect |
|---|---|
| `CLAUDE_SYNC_NAME` | The instance a command acts on. Unset, a command acts on the one selected with `use`, or on `claude-sync` when none is selected; see [Several instances on one host](#several-instances-on-one-host) |
| `XDG_CONFIG_HOME` | When set to an absolute path, claude-sync keeps the instance `use` selects in `$XDG_CONFIG_HOME/claude-sync/instance` and the daily backup timer's units in `$XDG_CONFIG_HOME/systemd/user`. Unset or relative, it uses `~/.config` instead. Set it the same way for every command, or one command won't find what another left there |

The other `CLAUDE_SYNC_*` variables in claude-sync's code are internal: claude-sync sets them
for Compose, or its tests use them.

## Errors

claude-sync exits 2 when the command line itself is wrong, such as an unknown argument, a
missing value or options that cannot go together. For an unknown command, or one missing
its argument, it prints the usage. It exits 1 for every other failure, including a check of
this host that comes first, such as whether the instance is set up.

| The message says | What to do |
|---|---|
| `Docker is required` | Install Docker Engine 25 or newer with its Compose plugin, or [use your own Syncthing](own-syncthing.md) with `--path` |
| `no Docker volume named` | Check the name with `docker volume ls` |
| `cannot read DIR` | The directory must exist on the host running Docker; run claude-sync on that host, not inside a container |
| `DIR is owned by root` | `chown` it to the user who runs Claude Code |
| `already set up for` | This instance syncs another target; run `uninstall` first, or, with claude-sync's own container, use another `CLAUDE_SYNC_NAME` |
| `port N is in use` | Give another `--gui-port` or `--sync-port` |
| `the web UI and sync ports would both be` | Give `--gui-port` and `--sync-port` different ports |
| `Syncthing cannot sync the folder:` | Syncthing's own reason follows; fix it, then rerun the command that failed (`pair` finishes a join) |
| `Syncthing is not running in container` | Rerun `setup` |
| `claude-sync is not set up on this device` | Run `setup` first |
| `not a device ID` | Copy the ID as the other device's `setup` printed it |
| `cannot add device` | Syncthing's reason follows; if it is about the ID, copy it again as the other device's `setup` printed it |
| `this device is private` | Give the other device's `--address` |
| `has no files to join` | Nothing was discarded. On the device whose files to start from, rerun `pair` with `--keep`; if that is this device, rerun the command the message prints. If the other device stopped with this message too, rerun `pair` there without `--keep`. See [Joining](pairing.md#joining) |
| `files here keep changing during the join` | Stop Claude Code on this device and rerun `pair` |
| `this device's own changes are still not undone` | Syncthing's web UI, at the address the message gives, shows the files left and why; fix that, then rerun `pair`. Meanwhile this device gets the other devices' changes but sends none of its own |
| `Syncthing cannot use the ignore list` | Syncthing's reason follows; if you edited claude-sync's ignore list, fix the pattern it names |
| `cannot reach Syncthing` | Check that claude-sync's container (`docker ps`) or your own Syncthing is running, then rerun; a join picks up where it stopped |
| `this device is still joining` | Finish the join with `pair`, then rerun `unpair` |
| `cannot reach the Syncthing on this host` | Start your own Syncthing, as the user who runs claude-sync |
| `claude-sync needs Syncthing 2 or newer` | Upgrade your own Syncthing |
| `already syncs` ... `which overlaps` | Choose a directory that none of your own Syncthing's folders syncs, inside or around |
| `already set up in the Syncthing on this host` | Add `--use-host-syncthing`, or run `uninstall` first |
| `already syncs claude-sync's folder; to sync this volume beside it` | Set `CLAUDE_SYNC_NAME` to another name for this instance |
| `container NAME already syncs` | Give this instance another target, or remove container NAME, which `docker ps -a` lists even when stopped; for a claude-sync instance, `CLAUDE_SYNC_NAME=NAME claude-sync uninstall` removes it |
| `paths containing a comma` or `a newline are not supported` | Choose or rename a directory without one |
| `is on the list of unpaired devices` | Run `pair` for that device on a device that already syncs, then rerun `pair` here |
| `this instance was last set up by` | Run the `setup` command the message gives, to apply the installed version |
| `runs from a checkout` | Update the checkout with git, then run `setup` to apply it |
| `not running from a file` | Save claude-sync to a file, as [Installing](install.md#single-file) does, and run that |
| `kept volume` | Docker's reason comes before it. The rest of the instance is removed; once no container uses the volume, remove it with the command the message gives |
| `belongs to the RPM package` | Run `sudo dnf upgrade --refresh claude-sync` as in [Upgrading](install.md#upgrading) |
| `cannot get the list of claude-sync's releases` | Check that this host reaches `api.github.com`; GitHub also [limits](https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api) how many such requests one address can make without a login |
| `cannot write to` ... `where claude-sync is` | Run `upgrade` as the user who owns that directory |
| `does not match the release's SHA-256` or `is not version` | Nothing was changed; run `upgrade` again later, and report it if it keeps failing |
| `setup failed for instance` | Fix what that instance's `setup` printed above, then rerun `upgrade` |
| `docker cannot be reached` | Start Docker, and check that `docker ps` works as this user; then rerun the command |
| `docker cannot list the instances in containers` | Start Docker, and check that `docker ps` works as this user; then rerun the command |
| `cannot inspect container` | Check that `docker ps` works as this user, then rerun `status` |
| `is in the synced folder` | Give `backup` or `setup --backup-dir` a directory outside the synced folder |
| `needs systemd's user manager` | Run `setup` in a login session as that user, not from `su` or `sudo`; without systemd, as on macOS, schedule `backup` another way |
| `cannot reach systemd's user manager` | Rerun the command in a login session as that user, not from `su`, `sudo` or cron |
| `could not search the synced folder` | find's message above names the directory. If the folder's owner cannot read it, `chown` it |
| `tar could not archive the synced folder` | tar's message above names the file. If the folder's owner cannot read it, `chown` it; if it was being written at that moment, rerun `backup` |
| `cannot read ARCHIVE as a backup` | The file is not a whole gzip tar archive, such as a copy cut short; copy it again |
| `could not restore all of` | tar's message above says why, such as a full disk. The files restored so far stay; fix it and rerun `restore` |
| `no instance named` | For a new instance, run `setup` with `CLAUDE_SYNC_NAME` set to its name first, then `use` |
| `does not hold a valid instance name` | Run `claude-sync use NAME` with a name `claude-sync list` shows, or `claude-sync use claude-sync` for the default instance |
