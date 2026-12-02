#!/usr/bin/env python3
import json
import os
import re
import sqlite3
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

HOME = Path.home()
OPENCODE_DB = HOME / ".local/share/opencode/opencode.db"
T3_DIR = HOME / ".t3/userdata"
ANTIGRAVITY_STATE = HOME / ".config/opencode/antigravity-turn-states.json"
CODEX_DIR = HOME / ".codex"
# Written by claude_status.sh from Claude Code hooks, one file per session.
CLAUDE_DIR = Path(os.environ.get("XDG_RUNTIME_DIR", "/tmp")) / "agent-status" / "claude"

# Urgency order when several agents are active: the one shown first.
STATE_RANK = {"error": 0, "waiting": 0, "working": 1, "done": 2, "idle": 3}

# A finished Claude turn reads "Done" this long, then the session stays
# listed as "Idle" until it ends. Idle sessions show only in the dashboard
# card; the bar badges count the rest.
CLAUDE_DONE_MS = 60000


def get_hyprland_windows():
    try:
        raw = subprocess.check_output(["hyprctl", "clients", "-j"], timeout=0.8)
        return json.loads(raw)
    except Exception:
        return []


def window_task(address, clients):
    """The window's title minus Claude Code's leading status glyph.

    Claude Code titles its terminal with a short summary of the session
    ("✳ Startup speed optimization"), which says more than the directory.
    Plain shell titles (a path, a program name) are not tasks.
    """
    if not address:
        return ""
    for c in clients:
        if c.get("address") == address:
            title = str(c.get("title", "")).strip()
            parts = title.split(" ", 1)
            # A single non-alphanumeric leading glyph is the status spinner.
            if len(parts) == 2 and len(parts[0]) == 1 and not parts[0].isalnum():
                title = parts[1].strip()
            if not title or title.startswith(("~", "/")) or title.lower() in ("claude", "claude code", "opencode", "zsh", "bash"):
                return ""
            return title
    return ""


def find_window(agent_name, title_hint, clients, pids=()):
    # A process ancestry (Claude Code) pins the exact terminal window.
    for pid in pids:
        for c in clients:
            if c.get("pid") == pid:
                return c.get("address", "")
    agent_lower = agent_name.lower()
    for c in clients:
        addr = c.get("address", "")
        c_class = str(c.get("class", "")).lower()
        c_title = str(c.get("title", "")).lower()

        if agent_lower == "opencode":
            if "oc |" in c_title or "opencode" in c_class or (title_hint and title_hint.lower() in c_title):
                return addr
        elif agent_lower == "t3code" or agent_lower == "t3":
            if "t3" in c_class or "t3code" in c_title:
                return addr
        elif agent_lower == "antigravity":
            if "antigravity" in c_class or "antigravity" in c_title:
                return addr
        elif agent_lower == "codex":
            if "codex" in c_class or "codex" in c_title:
                return addr
    return ""


def opencode_tui_running():
    """An OpenCode window is open (its `serve` daemon alone doesn't count)."""
    try:
        for entry in os.scandir("/proc"):
            if not entry.name.isdigit():
                continue
            try:
                with open(f"/proc/{entry.name}/comm") as stream:
                    if stream.read().strip() != "opencode":
                        continue
                with open(f"/proc/{entry.name}/cmdline", "rb") as stream:
                    args = stream.read().split(b"\0")
            except OSError:
                continue
            if b"serve" not in args:
                return True
    except OSError:
        pass
    return False


OPENCODE_STATUS_DIR = Path(os.environ.get("XDG_RUNTIME_DIR", "/tmp")) / "agent-status" / "opencode"


def ancestry(pid):
    """The process and its parents, nearest first (to find its terminal)."""
    chain = []
    while pid > 1 and pid not in chain and len(chain) < 16:
        chain.append(pid)
        pid = parent_of(pid)
    return chain


def check_opencode_plugin():
    """OpenCode tabs from the TUI plugin (opencode-agent-status/tui.js).

    One file per OpenCode window, listing its session tabs. None when no
    window has the plugin loaded, so the database fallback runs. A finished
    tab reads "Done" for a minute, then "Idle" while it stays open.
    """
    try:
        files = list(OPENCODE_STATUS_DIR.glob("*.json"))
    except OSError:
        return None
    now_ms = time.time() * 1000
    found = []
    windows = 0
    for path in files:
        try:
            data = json.loads(path.read_text())
        except (OSError, ValueError):
            continue
        pid = data.get("pid")
        tabs = data.get("tabs")
        if not isinstance(pid, int) or not isinstance(tabs, list):
            continue
        # The window closed without its exit handler running.
        if not os.path.exists(f"/proc/{pid}"):
            path.unlink(missing_ok=True)
            continue
        windows += 1
        pids = ancestry(pid)
        for tab in tabs:
            state = tab.get("state", "")
            updated = tab.get("time", 0)
            if state == "done" and now_ms - updated > CLAUDE_DONE_MS:
                state = "idle"
            if state not in STATE_RANK or not tab.get("session"):
                continue
            word = {"waiting": "Needs Input", "working": "Thinking", "done": "Done",
                    "idle": "Idle", "error": "Error"}[state]
            found.append({
                "active": True,
                "agent": "OpenCode",
                "id": "opencode:" + tab["session"],
                "state": state,
                "label": f"OpenCode · {word}",
                "title": os.path.basename(tab.get("cwd", "").rstrip("/")) or "OpenCode",
                "task": tab.get("title", ""),
                "time": updated,
                "pids": pids,
                # Writing the session id here makes that window show the tab.
                "focus": {"file": str(path.with_suffix(".focus")), "session": tab["session"]},
            })
    return found if windows else None


def check_opencode():
    if not OPENCODE_DB.exists():
        return None
    tui_open = opencode_tui_running()
    try:
        conn = sqlite3.connect(f"file:{OPENCODE_DB}?mode=ro", uri=True, timeout=0.15)
        cur = conn.cursor()
        cur.execute("PRAGMA query_only = ON")

        session = cur.execute(
            "SELECT id, title, agent, time_updated, time_idle, idle_outcome FROM session_v2 ORDER BY time_updated DESC LIMIT 1"
        ).fetchone()
        if not session:
            conn.close()
            return None

        sid, title, agent_type, time_updated, time_idle, outcome = session
        now_ms = time.time() * 1000
        time_idle = time_idle or 0

        # Nothing recent and no window open: nothing to show. An open window
        # keeps its last session listed (as idle, below).
        if now_ms - time_updated > 2 * 3600 * 1000 and not tui_open:
            conn.close()
            return None

        pending = cur.execute(
            "SELECT id, type, data FROM session_pending WHERE session_id=? LIMIT 1", (sid,)
        ).fetchone()

        conn.close()

        if pending:
            return {
                "active": True,
                "agent": "OpenCode",
                "state": "waiting",
                "label": "OpenCode · Needs Input",
                "title": title or "",
                "time": time_updated,
            }

        # If time_updated > time_idle, agent is actively thinking or executing tools
        if time_updated > time_idle:
            return {
                "active": True,
                "agent": "OpenCode",
                "state": "working",
                "label": "OpenCode · Thinking",
                "title": title or "",
                "time": time_updated,
            }

        # A finished turn reads "Done" for a minute, like Claude's.
        if now_ms - time_idle < CLAUDE_DONE_MS:
            return {
                "active": True,
                "agent": "OpenCode",
                "state": "done",
                "label": "OpenCode · Done",
                "title": title or "",
                "time": time_idle,
            }

        # Finished a while ago, but the window is still open.
        if tui_open:
            return {
                "active": True,
                "agent": "OpenCode",
                "state": "idle",
                "label": "OpenCode · Idle",
                "title": title or "",
                "time": time_idle,
            }
    except Exception:
        pass
    return None


T3_ACTIVE_RUNS = ("preparing", "starting", "running", "waiting")
T3_PROVIDERS = {"claudeAgent": "Claude", "codex": "Codex", "opencode": "OpenCode",
                "antigravity": "Antigravity"}


def iso_ms(stamp):
    try:
        return datetime.fromisoformat(stamp).timestamp() * 1000
    except (TypeError, ValueError):
        return 0


def t3_pids():
    """Pids of the running T3 Code app (empty when it's closed)."""
    found = set()
    try:
        for entry in os.scandir("/proc"):
            if entry.name.isdigit():
                try:
                    with open(f"/proc/{entry.name}/comm") as stream:
                        if stream.read().strip() == "t3code":
                            found.add(int(entry.name))
                except OSError:
                    continue
    except OSError:
        pass
    return found


def check_t3(running):
    """Every T3 Code thread that is busy, waiting, just finished or has a live
    provider session, from T3's own database. None when it can't be read.

    T3 runs the claude CLI with the user's hooks, so its Claude threads also
    write hook files; the caller drops those in favour of these rows, which
    know the thread title and T3's own approval prompts.
    """
    db_path = T3_DIR / "statev2.sqlite"
    if not running or not db_path.exists():
        return None
    now_ms = time.time() * 1000
    cutoff = datetime.fromtimestamp((now_ms - CLAUDE_DONE_MS) / 1000, timezone.utc) \
        .strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z"
    try:
        conn = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True, timeout=0.15)
        cur = conn.cursor()
        cur.execute("PRAGMA query_only = ON")
        marks = ",".join("?" * len(T3_ACTIVE_RUNS))
        # (thread, state, time): a later row for a thread wins over an
        # earlier one only if it's more urgent, see below.
        events = []
        for thread, status, started in cur.execute(
                f"SELECT thread_id, status, requested_at FROM orchestration_v2_projection_runs"
                f" WHERE status IN ({marks})", T3_ACTIVE_RUNS):
            events.append((thread, "working", iso_ms(started)))
        for thread, created in cur.execute(
                "SELECT thread_id, created_at FROM orchestration_v2_projection_runtime_requests"
                " WHERE status = 'pending'"):
            events.append((thread, "waiting", iso_ms(created)))
        for thread, status, ended in cur.execute(
                "SELECT thread_id, status, completed_at FROM orchestration_v2_projection_runs"
                " WHERE completed_at >= ?", (cutoff,)):
            state = {"completed": "done", "failed": "error"}.get(status, "idle")
            events.append((thread, state, iso_ms(ended)))
        for thread, updated in cur.execute(
                "SELECT thread_id, updated_at FROM orchestration_v2_projection_provider_sessions"
                " WHERE status = 'ready'"):
            events.append((thread, "idle", iso_ms(updated)))

        threads = {}
        for thread, state, stamp in events:
            prev = threads.get(thread)
            if prev is None or STATE_RANK[state] < STATE_RANK[prev[0]] \
                    or (state == prev[0] and stamp > prev[1]):
                threads[thread] = (state, stamp)
        if not threads:
            conn.close()
            return []

        ids = list(threads)
        rows = cur.execute(
            f"""
            SELECT t.thread_id, t.title, COALESCE(pt.driver, t.default_provider), p.title
            FROM orchestration_v2_projection_threads t
            LEFT JOIN orchestration_v2_projection_provider_threads pt
              ON pt.provider_thread_id = t.active_provider_thread_id
            LEFT JOIN projection_projects p ON p.project_id = t.project_id
            WHERE t.thread_id IN ({",".join("?" * len(ids))})
              AND t.archived_at IS NULL AND t.deleted_at IS NULL
            """, ids).fetchall()
        conn.close()
    except sqlite3.Error:
        return None

    found = []
    for thread, title, driver, project in rows:
        state, stamp = threads[thread]
        word = {"waiting": "Needs Input", "working": "Working", "done": "Done",
                "idle": "Idle", "error": "Error"}[state]
        provider = T3_PROVIDERS.get(driver or "", (driver or "Agent").title())
        found.append({
            "active": True,
            "agent": "T3",
            "id": "t3:" + thread,
            "state": state,
            "label": f"T3 · {word}",
            "title": " · ".join(x for x in (provider, project) if x),
            "task": title or "",
            "time": stamp,
        })
    return found


def check_antigravity():
    if not ANTIGRAVITY_STATE.exists():
        return None
    try:
        data = json.loads(ANTIGRAVITY_STATE.read_text())
        now_ms = time.time() * 1000
        entries = data.get("entries", {})
        for eid, entry in entries.items():
            st = entry.get("state", {})
            updated = entry.get("updatedAt", 0)
            if now_ms - updated < 30000:
                if st.get("inToolLoop") or st.get("turnHasThinking") or st.get("lastModelHasThinking"):
                    return {
                        "active": True,
                        "agent": "Antigravity",
                        "state": "working",
                        "label": "Antigravity · Working",
                        "title": "Antigravity CLI",
                        "time": updated,
                    }
                elif now_ms - updated < 12000:
                    return {
                        "active": True,
                        "agent": "Antigravity",
                        "state": "done",
                        "label": "Antigravity · Done",
                        "title": "Antigravity CLI",
                        "time": updated,
                    }
    except Exception:
        pass
    return None


def check_claude():
    """Every live Claude Code session, from the hook-written status files."""
    found = []
    try:
        files = list(CLAUDE_DIR.glob("*.json"))
    except OSError:
        return found
    now_ms = time.time() * 1000
    for path in files:
        try:
            data = json.loads(path.read_text())
        except (OSError, ValueError):
            continue
        pids = [p for p in data.get("pids", []) if isinstance(p, int)]
        # pids[0] is the claude process: gone without a SessionEnd hook
        # (crash, killed terminal) means the session is over.
        if pids and not os.path.exists(f"/proc/{pids[0]}"):
            path.unlink(missing_ok=True)
            continue
        state = data.get("state", "")
        updated = data.get("time", 0)
        if state == "done" and now_ms - updated > CLAUDE_DONE_MS:
            state = "idle"
        if state not in STATE_RANK:
            continue
        project = os.path.basename(data.get("cwd", "").rstrip("/")) or "Claude"
        word = {"waiting": "Needs Input", "working": "Working", "done": "Done",
                "idle": "Idle", "error": "Error"}[state]
        found.append({
            "active": True,
            "agent": "Claude",
            "id": data.get("session") or path.stem,
            "state": state,
            "label": f"Claude · {word}",
            "title": project,
            "time": updated,
            "pids": pids,
            "cwd": data.get("cwd", ""),
        })
    return found


def parent_of(pid):
    try:
        with open(f"/proc/{pid}/stat") as stream:
            # The command can hold spaces and parentheses; fields follow ")".
            return int(stream.read().rsplit(")", 1)[1].split()[1])
    except (OSError, ValueError, IndexError):
        return 0


def daemon_attached_pids():
    """Pids of processes connected to a Claude Code daemon's control socket.

    A terminal client attached to the daemon is showing a session the daemon
    hosts (e.g. after a resume); that session's hooks run from the daemon,
    so their process ancestry never reaches the terminal window.
    """
    try:
        out = subprocess.run(["ss", "-xpH"], capture_output=True, text=True, timeout=0.8).stdout
    except (OSError, subprocess.TimeoutExpired):
        return set()
    owner = {}      # socket inode -> (local path, pids)
    peer_of = {}    # socket inode -> peer inode
    for line in out.splitlines():
        cols = line.split()
        if len(cols) < 8:
            continue
        # Netid State Recv-Q Send-Q Local LocalInode Peer PeerInode [users]
        local, inode, peer = cols[4], cols[5], cols[7]
        pids = {int(m) for m in re.findall(r"pid=(\d+)", line)}
        owner[inode] = (local, pids)
        peer_of[inode] = peer
    attached = set()
    for inode, (local, pids) in owner.items():
        peer = owner.get(peer_of.get(inode, ""))
        if peer and peer[0].endswith("/control.sock") and "cc-daemon" in peer[0]:
            attached |= pids
    return attached


def same_tree(a, b):
    """One folder is the other or inside it (a session's cwd moves as it
    works, so a resumed session may report a parent or child folder)."""
    if not a or not b:
        return False
    a, b = a.rstrip("/") + "/", b.rstrip("/") + "/"
    return a.startswith(b) or b.startswith(a)


def settle_claude_windows(agents, clients):
    """Window each Claude session, handing daemon-hosted ones their terminal.

    A resumed session gets a new id and runs from the daemon; the old id's
    status file lingers, tied to the terminal. When a session has no window
    of its own and an older session in the same folder tree sits in a terminal
    attached to the daemon, the new one takes that window and the old one is
    dropped. Any two sessions left on one window keep only the newest.
    """
    claude = [a for a in agents if a["agent"] == "Claude"]
    for a in claude:
        a["address"] = find_window("Claude", "", clients, a.get("pids", ()))
    dropped = set()
    if any(not a["address"] for a in claude):
        attached = daemon_attached_pids()
        for a in claude:
            if a["address"]:
                continue
            older = [o for o in claude
                     if o is not a and o["address"] and id(o) not in dropped
                     and same_tree(o.get("cwd", ""), a.get("cwd", ""))
                     and o.get("time", 0) < a.get("time", 0)
                     and (o.get("pids") or [0])[0] in attached]
            if older:
                previous = max(older, key=lambda o: o.get("time", 0))
                a["address"] = previous["address"]
                dropped.add(id(previous))
    newest = {}
    for a in claude:
        if id(a) in dropped or not a["address"]:
            continue
        if a["address"] not in newest or a.get("time", 0) > newest[a["address"]].get("time", 0):
            newest[a["address"]] = a
    return [a for a in agents
            if a["agent"] != "Claude"
            or (id(a) not in dropped and (not a["address"] or newest[a["address"]] is a))]


def poll_agents():
    plugin = check_opencode_plugin()
    agents = plugin if plugin is not None else [a for a in (check_opencode(),) if a]
    agents += [a for a in (check_antigravity(),) if a]
    t3_running = t3_pids()
    t3 = check_t3(t3_running)
    claude = check_claude()
    if t3 is not None:
        agents += t3
        claude = [a for a in claude if t3_running.isdisjoint(a["pids"])]
    agents += claude

    if not agents:
        return {
            "active": False,
            "agent": "",
            "state": "idle",
            "label": "",
            "title": "",
            "address": "",
            "count": 0,
            "agents": [],
        }

    # Most urgent first, newest first within a state.
    agents.sort(key=lambda a: (STATE_RANK.get(a["state"], 9), -float(a.get("time") or 0)))

    # The window list is only needed when something is shown.
    clients = get_hyprland_windows()
    listed = []
    agents = settle_claude_windows(agents, clients)
    for a in agents:
        address = a.get("address") if a["agent"] == "Claude" \
            else find_window(a["agent"], a.get("title", ""), clients, a.get("pids", ()))
        listed.append({
            # Stable per session, so the shell can tell a state change from a
            # different agent taking the first slot.
            "id": a.get("id") or a["agent"],
            "agent": a["agent"],
            "state": a["state"],
            "label": a["label"],
            "title": a.get("title", ""),
            # What the session is about, from its window title ("" if none).
            # Other agents report their session title directly.
            "task": window_task(address, clients) if a["agent"] == "Claude" else a.get("task", a.get("title", "")),
            "address": address,
            # Where to ask the app to show this session ({file, session}).
            "focus": a.get("focus"),
        })

    # Badges follow the busy agents only; `agents` lists idle sessions too.
    busy_listed = [a for a in listed if a["state"] != "idle"]
    if not busy_listed:
        return {
            "active": False,
            "agent": "",
            "state": "idle",
            "label": "",
            "title": "",
            "address": "",
            "count": 0,
            "agents": listed,
        }
    primary = dict(busy_listed[0])
    primary.update({"active": True, "count": len(busy_listed), "agents": listed})
    return primary


def main():
    last_output = ""
    while True:
        try:
            status = poll_agents()
            out_str = json.dumps(status)
            if out_str != last_output:
                print(out_str, flush=True)
                last_output = out_str
        except Exception:
            pass
        time.sleep(1.2)


if __name__ == "__main__":
    try:
        main()
    except (KeyboardInterrupt, BrokenPipeError):
        sys.exit(0)
