# Run on the server, by restore-sessions: reads the records Claude leaves
# for each of its running processes and says which Claude sessions to
# start again after the server went down, and which to leave, and why.
# Prints one line per record, tab-separated, oldest first:
#
#   restore <started ms> <tmux name> <folder> <session id>
#   skip    <started ms> <tmux name> <why>
#   note    <why a shutdown cannot be told>, first, when the journal cannot
#           say when the server last went down
#
# Claude writes ~/.claude/sessions/<pid>.json as it starts and removes it
# when it ends cleanly, so the ones a crash leaves behind are the Claudes
# that were running. The format is Claude Code's own and undocumented; a
# record missing what is needed is skipped and said, never guessed at.
#
# A record is left when:
#   - its Claude still runs: the server never went down, or this is the
#     second run of a restore and that session is back already;
#   - it is from a boot before the last one: its session was restored or
#     dropped then, and a record of it stayed behind;
#   - it ran outside tmux, so there is no session to give back;
#   - a later record holds the same tmux name or the same session;
#   - tmux already runs a session under that name;
#   - its folder is gone, or Claude kept no transcript of it to resume.
#
# Claude takes its record away whenever it ends cleanly, and a shutdown —
# not a crash or a power cut — ends every Claude cleanly: then there are
# no records to read. For that, the hooks write each conversation down
# under its tmux session, in ~/.ai-sessions/conversations/<session id>
# (once ~/.ai-sessions/sessions, still read), and keep it while it can
# matter; the ones that were running are the ones whose
# transcripts were last written as the boot before this one came to its
# end, since a Claude told to end writes its transcript a last time. The
# journal says when that was. A conversation already brought back by a
# record, or under a name a record holds, is not brought back again.
#
# Nothing here starts anything. Only the standard library: the server
# needs python3 and nothing more.
import glob
import json
import os
import subprocess
import sys

HOME = os.path.expanduser("~")
RECORDS = os.path.join(HOME, ".claude", "sessions")
PROJECTS = os.path.join(HOME, ".claude", "projects")
NAMES = os.path.join(HOME, ".ai-sessions", "conversations")
# Where the records were kept before; read too, until it is gone.
OLD_NAMES = os.path.join(HOME, ".ai-sessions", "sessions")

# A transcript last written this many seconds or less before the boot
# before this one ended was running as it ended. A shutdown gives the
# Claudes their warning a minute or so before the journal stops, and
# stopping everything else can take minutes more.
SHUTDOWN_SECONDS = 300

# Two boot times, each worked out to the second from a process's start,
# that lie this close are the same boot.
SAME_BOOT_SECONDS = 120


def boot_time():
    """When this boot began, in seconds since the epoch; None off Linux."""
    try:
        with open("/proc/stat") as f:
            for line in f:
                if line.startswith("btime "):
                    return int(line.split()[1])
    except OSError:
        pass
    return None


def record_boot(r):
    """When the boot a record's Claude started in began. Linux records say
    when the process started, in clock ticks since boot; subtracting that
    from when it started gives the boot. None when the record cannot say."""
    try:
        ticks = int(r["procStart"])
        return r["startedAt"] / 1000 - ticks / os.sysconf("SC_CLK_TCK")
    except (KeyError, ValueError, TypeError, OSError):
        return None


def still_running(r):
    """True when the record's own process runs: its pid lives and, where
    the record says when it started, it is the same process, not a later
    one that was handed the same pid."""
    pid = r.get("pid")
    if not isinstance(pid, int):
        return False
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        pass
    try:
        with open("/proc/%d/stat" % pid) as f:
            fields = f.read().rsplit(")", 1)[1].split()
        return str(r.get("procStart")) == fields[19]
    except (OSError, IndexError):
        return True


def tmux_sessions():
    try:
        out = subprocess.run(["tmux", "list-sessions", "-F", "#{session_name}"],
                             capture_output=True, text=True).stdout
    except OSError:
        return set()
    return set(out.splitlines())


def transcript(session_id):
    found = glob.glob(os.path.join(PROJECTS, "*", session_id + ".jsonl"))
    return found[0] if found else None


def has_transcript(session_id):
    return transcript(session_id) is not None


def previous_boot_end():
    """When the boot before this one ended, in seconds since the epoch, as
    the journal says, and None; or None and why the journal cannot say."""
    try:
        done = subprocess.run(["journalctl", "--list-boots", "-o", "json", "-n", "2"],
                              capture_output=True, text=True)
    except OSError:
        return None, "the server has no systemd journal to say when it last went down"
    try:
        boots = json.loads(done.stdout)
    except ValueError:
        boots = None
    if not isinstance(boots, list) or not boots:
        return None, ("%s cannot read the server's journal, which says when it last went down"
                      " — add it to the adm or systemd-journal group" % os.environ.get("USER", "this user"))
    before = [b for b in boots if isinstance(b, dict) and b.get("index") == -1 and b.get("last_entry")]
    if not before:
        why = ("the journal holds no boot before this one: it is not kept across restarts"
               " — create /var/log/journal to keep it" if not os.path.isdir("/var/log/journal")
               else "the journal holds no boot before this one: the server has not restarted since it began keeping it")
        return None, why
    return before[0]["last_entry"] / 1e6, None


def written_down():
    """The conversations the hooks wrote down: (session id, tmux created
    seconds, folder, name)."""
    newest = {}
    for path in glob.glob(os.path.join(OLD_NAMES, "*")) + glob.glob(os.path.join(NAMES, "*")):
        try:
            when = os.path.getmtime(path)
            with open(path) as f:
                created, folder, name = f.readline().rstrip("\n").split("\t", 2)
            sid = os.path.basename(path)
            if sid not in newest or when > newest[sid][0]:
                newest[sid] = (when, (sid, int(created), folder, name))
        except (OSError, ValueError):
            continue
    return [entry for _, entry in newest.values()]


def running_at_shutdown(now_boot):
    """The written-down conversations whose transcripts were last written
    as the boot before this one ended: (created, name, folder, session
    id, why-not or None), newest first, one per name."""
    end, _ = previous_boot_end()
    if end is None:
        return []
    found = []
    for sid, created, folder, name in written_down():
        t = transcript(sid)
        try:
            when = os.path.getmtime(t) if t else None
        except OSError:
            when = None
        if when is None or not (end - SHUTDOWN_SECONDS <= when <= end):
            continue
        if now_boot is not None and when >= now_boot:
            continue
        found.append((when, created, name, folder, sid))
    found.sort(reverse=True)
    return [(created, name, folder, sid) for _, created, name, folder, sid in found]


def main():
    # Asked only whether the journal can say when the server last went
    # down, as run-check does: the answer, or why not, and nothing else.
    if sys.argv[1:] == ["--journal"]:
        _, why = previous_boot_end()
        print(why or "ok")
        return 0
    records = []
    for path in glob.glob(os.path.join(RECORDS, "*.json")):
        try:
            with open(path) as f:
                r = json.load(f)
            r["startedAt"] = int(r["startedAt"])
        except (OSError, ValueError, KeyError, TypeError):
            print("skip\t0\t%s\tunreadable record" % os.path.basename(path))
            continue
        # "<tmux name>:@window.%pane"; the name may hold a colon itself.
        tmux = r.get("tmux") or ""
        r["name"] = tmux.rsplit(":", 1)[0] if ":" in tmux else ""
        r["boot"] = record_boot(r)
        records.append(r)

    now_boot = boot_time()
    earlier = [r["boot"] for r in records if r["boot"] is not None
               and (now_boot is None or r["boot"] < now_boot - SAME_BOOT_SECONDS)]
    last_boot = max(earlier) if earlier else None
    running = tmux_sessions()
    names_taken, ids_taken = set(), set()

    # Newest first, so of two records under one name or one session the
    # later wins; printed oldest first, the order they are started in.
    lines = []
    for r in sorted(records, key=lambda r: r["startedAt"], reverse=True):
        name, sid, cwd = r["name"], r.get("sessionId") or "", r.get("cwd") or ""
        why = None
        if still_running(r):
            why = "its Claude still runs"
        elif not name:
            why = "it ran outside tmux"
        elif (r["boot"] is not None and last_boot is not None
              and abs(r["boot"] - last_boot) > SAME_BOOT_SECONDS
              and (now_boot is None or abs(r["boot"] - now_boot) > SAME_BOOT_SECONDS)):
            why = "it is from an earlier boot"
        elif name in names_taken or sid in ids_taken:
            why = "a later record holds the same name or session"
        elif name in running:
            why = "tmux already runs a session by that name"
        elif not sid:
            why = "the record names no session"
        elif not os.path.isdir(cwd):
            why = "its folder %s is gone" % cwd
        elif not has_transcript(sid):
            why = "Claude kept no transcript of it"
        if name and why != "it is from an earlier boot":
            names_taken.add(name)
            ids_taken.add(sid)
        if why:
            lines.append((r["startedAt"], "skip\t%d\t%s\t%s" % (r["startedAt"], name or "-", why)))
        else:
            lines.append((r["startedAt"], "restore\t%d\t%s\t%s\t%s" % (r["startedAt"], name, cwd, sid)))

    # After a shutdown: what the hooks wrote down, for what no record says.
    for created, name, folder, sid in running_at_shutdown(now_boot):
        ms = created * 1000
        why = None
        if name in names_taken or sid in ids_taken:
            continue
        elif name in running:
            why = "tmux already runs a session by that name"
        elif not os.path.isdir(folder):
            why = "its folder %s is gone" % folder
        names_taken.add(name)
        ids_taken.add(sid)
        if why:
            lines.append((ms, "skip\t%d\t%s\t%s" % (ms, name, why)))
        else:
            lines.append((ms, "restore\t%d\t%s\t%s\t%s" % (ms, name, folder, sid)))

    _, why = previous_boot_end()
    if why:
        print("note\t%s" % why)
    for _, line in sorted(lines):
        print(line)


if __name__ == "__main__":
    sys.exit(main())
