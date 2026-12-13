# ai-sessions

Remote access to Claude Code sessions: the way from your own machine into
the sessions a server keeps running.

Made for Claude Code, and for any use of it. A session is whatever Claude
is doing in a folder on the server; nothing here assumes code. Runs on
macOS and Linux.

Where it stops: it holds no session of its own and starts nothing on its
own account. It reaches the server only while you run it, keeps nothing on
your machine beyond the files it writes into the sessions folder, and
knows nothing about what happens inside a session. Where the server is
reached through Tailscale, it reads what Tailscale knows to say why a link
is lost; it never configures Tailscale.

## The server

Any machine you can reach over SSH, wherever it is hosted. It needs:

- SSH login with your key. Put your public key on it once
  (`ssh-copy-id user@host`) and confirm `ssh user@host` gets in without a
  password. No other SSH configuration is needed.
- tmux (`apt install tmux`, or your platform's equivalent). Every session
  lives inside tmux; that is what lets it outlive your connection.
- Claude Code, installed for the login user and signed in.
- python3, for `restore-sessions` only; most distributions ship it.
- For a restore after a shutdown, not only a crash: a systemd journal kept
  across restarts (`/var/log/journal`, Ubuntu's default) that the login
  user can read (a member of `adm` or `systemd-journal`, as Ubuntu's first
  user is). `run-check` says whether the server has it.
- An address that does not change. Which one depends on where you work
  from — the next section.

## Two ways to reach it

The tool reaches the server through one ssh command, so either way is a
matter of what the config's `SERVER` points at. Nothing else differs.

**On the server's own network.** Your machine and the server share a LAN.

- Server: a fixed address on that network. Give it a reservation on the
  router or a static IP, so it does not move under the config.
- Your machine: nothing to install. bash and ssh, which macOS and Linux
  ship.
- Config: `SERVER="user@192.168.1.20"`, or the LAN hostname.

**From anywhere.** You work from an office, a café, another city; the
server stays where it is. [Tailscale](https://tailscale.com) gives both
machines a name and an address that hold on every network, and carries
ssh between them encrypted, with no port opened on your router. On the
server's own network the traffic still goes straight across the LAN.

- Server: Tailscale installed and logged in to your account. Have it
  start with the machine: on Linux its service does; on macOS the App
  Store build runs only once a user is logged in to the desktop, so log
  that user in at boot or use the standalone build from tailscale.com.
  Then, in Tailscale's admin console, disable key expiry for the server —
  or one day, months on, it quietly stops answering until someone at it
  logs in again.
- Your machine: Tailscale installed and logged in to the same account, and
  running whenever you want the server. Disable key expiry for it too, or
  every few months ssh stops working until you run `tailscale up` and log
  in again. Turning expiry off is safe for a machine you keep with you:
  what it guards against is a lost device that stays logged in, and a
  lost device is removed in the admin console in seconds, expiry or not.
- Config: `SERVER="user@myserver"` with the server's Tailscale machine
  name, and `TAILSCALE_NODE="myserver"` beside it, so the tool can ask
  Tailscale about the server when the link fails.

Start with the first and move to the second when you need it: the config
changes, the session files and everything else stay.

## Your machine

- A clone of this repository.
- `config.sample` copied to `config` beside it, with the server filled in
  as above. `config` is ignored by version control.
- Nothing to install beyond bash and ssh — and Tailscale, for the second
  way.

## Use

A session here is a tmux session on the server running one thing in one
folder — Claude, or your own shell — under the tmux name you give it.
Several projects on the server are several tmux sessions, one per
project, each in its own folder; two Claudes on one project are two tmux
sessions, and a dev server beside them is a third. The folder is
chosen when a tmux session is started, never in the config.

`scripts/add-claude` asks for a tmux name and a folder on the server,
relative to the login user's home or absolute, and starts Claude there
inside tmux, attached. A folder the server does not have is offered to
be created: type `yes` and it is made, and the session starts in it;
anything else and nothing is started. A name the server already runs a
tmux session under is refused, and nothing is started.
The tmux name becomes the file's name, so name a tmux session the way you
want to see it in the folder.

`scripts/add-shell` does the same with your own shell in place of Claude:
for what you run by hand, a dev server or a one-off command. It is a
session like the others — it outlives your connection, gets a file in the
sessions folder, and is attached again after a lost link — only its title
carries no dot, since no Claude is there to give one.

`scripts/watch-sessions` asks the server which tmux sessions it keeps
running and writes the sessions folder: one file per tmux session, named
after it. It keeps asking, on a clock the config can set, until you stop
it. Open a file and a terminal attaches to that tmux session; close the
window and it keeps running.

With `NUMBER_SESSIONS="true"`, as the sample ships, each file's name starts
with its place in the order the sessions were started: `001 notes`,
`002 recipes`, `003 notes-2`. The folder then lists them oldest first, so
after a string of sessions, each started from the one before, you still
see which came after which. The number is a place, not a name: when an
older session ends, the ones after it move up one on the next round. It
is only in the file's name; tmux, the watch window and the title bar keep
the name you gave. Numbered or not, each file is dated when its session
started, so sorting the folder by date gives the same order.

A closed lid, or any sleep, loses the link to the server but not the
session. The window says so and attaches again as soon as the server
answers, so it is back in the session moments after the lid opens, without
a hand. Only a window closed on purpose, or ctrl-c while it waits, ends it.
The loss is said once, and each try after it is a line under it ending in
what ssh said when it failed, so one outage reads as one block; a
forwarded port's window also says when the link is back and how long it
was gone. A link that stays lost is tried less and less often, and when the config
names the server in Tailscale, each try says what Tailscale knows:
Tailscale is off on this machine, the server is offline, its key has run
out, or this machine has lost its route into the tailnet — Tailscale up on
both ends, but packets for the server leaving by the ordinary interface,
as happens when a network service is restarted by hand or another VPN
takes the route; restarting Tailscale on this machine puts it back.
The watch window says the same under ssh's error when its round fails.

`scripts/forward-port` asks for a port and brings it here for as long as
its window is open: a web app a session runs on the server at 3000 opens
in your browser at localhost:3000, from any network. Close the window and
the port is gone; two ports are two windows. Ports and sessions never
share a window, so what is forwarded is exactly the port windows you see,
and closing a session touches no port. A lost link is mended the way a
session's is, and the port comes back with it.

`scripts/listen-ports` lets a session pick the ports. It asks for a
folder on the server, the way add-claude does, and leaves a probe there,
`ais-forward-ports.probe`. Its header tells whoever reads it to write port
numbers in it, one per line or several separated by spaces or commas,
with anything after a `#` taken as a note. For as long as the
listen-ports window is open, the file is read every few seconds (5, or
the config's `PORTS_REFRESH_SECONDS`): each port written in it opens here
as localhost at the same number, and a port taken out is let go. So a
session that wants three ports is told to write them in the probe, and
they arrive here without another window. `ais-forward-ports.status` beside
the probe says what became of each port: forwarded, taken on this
machine, or not a port. A taken port is tried again on each round. The
status file is removed when the window closes, so a session can tell
whether anyone is listening. The probe stays, ports and all, for the next
time. Every port rides on one link, which is mended after a lost link the
way a session's is, with the ports brought back on it.

`scripts/receive-files` and `scripts/send-files` carry files between
the server and the `tunnels` folder beside `sessions`. receive-files asks
for a folder on the server, the way add-claude asks for one, and brings
what is in it into `tunnels/from-server`. send-files takes what is in
`tunnels/to-server` to a folder on the server, offering to create one the
server does not have. Each then asks for one key: C copies, M moves. A
move empties the folder the files came from once they have all arrived,
and leaves the folder itself; the server's home folder, or its root, is
never moved from. A file already there under the same name is replaced.
The files ride through the same ssh as everything else, so the server
needs nothing more. Both folders are made when either script first runs,
and are ignored by version control.

Open the files in a terminal. The window's title bar carries the tmux
name, so two windows into two sessions are told apart at the top; tmux
sets it on every attach, whether the window came from add-claude, add-shell or from
a file here. A terminal that adds the name of the command a tab runs
(macOS Terminal does) adds the file's name, which is the tmux name again,
behind its number if the folder is numbered, so a tab too narrow for the
whole title still ends in the session's name.

After the name, a dot says what the session's Claude is doing: 🔵
working, 🔴 waiting on you — a question asked, a permission, a plan to
approve — 🟢 done, 🟣 done while background work still runs, and 🟠
stopped, a turn you broke off with escape. So a
row of tabs shows at a glance which ones want you. tmux's status line, at
the foot of the window, takes the same colours. No dot means Claude has
ended there, or was started without the dot. Claude says its state
itself, through hooks add-claude hands it as it starts; they join any
hooks of your own or a project's, and put nothing in the server's
settings. When a turn is over, though, no hook can say: another Stop
hook of yours may run for minutes or send Claude back to work, a message
sent while it was busy starts with no hook of its own, and escape runs
none at all. So the screen settles it: while Claude works its spinner
never rests, and once a working session's screen has been still for five
seconds, the turn is over — green, or orange when it was broken off.
Both arrive those few seconds late. A turn that ends while work it
started still runs in the background — agents, commands, monitors,
Claude's own or its agents' — is purple instead of green: the turn is
over and you can write, but Claude may carry on by itself once they
finish. It stays purple for as long as they run, however long that
takes, then turns green, or blue when Claude takes up what they did. A
tab purple for hours is worth a look: something may be stuck, or Claude
left a command running that never ends, such as a server. A server you
want beside a session belongs in its own session from add-shell. A session started before the
dot, or by hand, shows none until it is started again with add-claude.

The sessions folder is as fresh as the last time watch asked. A tmux
session started elsewhere shows up on the next round; a Claude started
outside tmux never does. On a server shared with others, the config can name
the tmux sessions to show; left empty, every tmux session is shown.

A session also makes files of its own while it works, ones that are not
part of the project it works in: notes, patches, a half-done run. With
the config's `SESSION_FILES` naming a folder on the server, every Claude
session started by add-claude or brought back by restore-sessions gets a
folder of its own in it, named after its tmux session, and is told as it
starts: its own working files go there when they must survive a reboot,
and in its scratchpad or `/tmp` when they can be lost. The project's own
files stay in the project. Pick a disk with room to spare: nothing in
that folder is ever deleted for you, since when a session's files are
done with is for the session, or you, to say. The line is said again
whenever Claude starts over — resumed, cleared, compacted — so it is
never forgotten. A folder that cannot be made is not named, and
run-check says why. A session started by hand, or before the key was
set, gets no folder until it is started again with add-claude. Renamed,
a session gets a new folder on its next start, and the old one stays.
Empty, the key makes no folder and says nothing.

## After the server restarts

tmux does not outlive a reboot or a power cut: every session is gone, and
the watch window says no tmux sessions run. Claude, though, leaves a
record of each Claude it was running, with the tmux name and the folder.

```sh
scripts/restore-sessions
```

reads those records on the server and shows which sessions it would
bring back, and which it leaves and why: a Claude that still runs, a
record from an earlier boot, a folder that is gone, a conversation with
no transcript to resume. Type `yes` and each comes back under its own
tmux name, in its folder, resuming its own conversation, with its dot, in
the order the sessions were first started, so the numbered files keep
their places. The sessions folder is then rewritten and, on macOS, each
restored session's file is opened in Terminal again — except where the
session's old window is still open: a window whose link was lost to the
restart does not close when it finds its session gone, but waits, and
attaches again by itself once the session is back, its scrollback intact. `--yes` skips the
question, `--no-open` the windows.

A shutdown — `shutdown`, `reboot`, rather than a crash or a power cut —
leaves no records: it ends every Claude cleanly, and Claude takes its
record away when it ends cleanly. For that, each Claude session's hooks
write its conversation down under its tmux session, in the restore
index, `~/.ai-sessions/restore-index/` on the server, and the restore brings back
those whose transcripts were last written as the boot before ended, as
the server's journal says — the Claudes that shutdown stopped. Where the
journal cannot say that, the restore says why, rather than finding
nothing. Only
sessions started or restored since this was added are written down; one
older than that is written down on its next prompt. A record in the
index is one small file per Claude conversation, so every new session and every
`/clear` adds one. One is taken away, as any session starts, once its tmux
session no longer runs and neither the record nor its transcript has been
written for 30 days, or the config's `RESTORE_INDEX_KEEP_DAYS`: a session
still running is never forgotten, however quiet.

Run it again and it starts only what is still missing; a server that
froze rather than rebooted keeps its sessions, and it finds nothing to do.
With `AUTO_RESTORE="true"` in the config, `watch-sessions` does this by
itself: each round it asks the server for its boot id, and the first round
that reaches a boot it has not seen runs the restore with `--yes`, once.
There is no wait to set — a server just up fails rounds like any lost link
until ssh answers, and the next round that gets in restores. A session you
end later in that boot stays ended. Nothing happens while no watch runs;
the header shows the setting and what the last automatic restore did. The
sample ships it `"false"`.

Sessions started with `add-shell` are not brought back: nothing records
them. The records are Claude Code's own and undocumented, so a later
Claude may change them; a record that does not read is skipped and said.

## Before a trip

```sh
scripts/run-check
```

asks, from your machine, whether the server is ready: the config loads,
ssh gets in, tmux and Claude are there, and — through Tailscale — the
server is online, this machine has a route to it, the path is direct
rather than relayed, and its key is not about to run out. One line per
question. Run it before leaving the server's network, or whenever a
session file will not attach and you want to know why.

## Develop

```sh
scripts/self-check
```
