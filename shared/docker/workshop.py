"""Run one Workshop batch while the entrypoint holds the shared update lock."""

import os
from pathlib import Path
import re
import select
import signal
import subprocess
import sys
from time import monotonic, sleep

APP = "107410"
ROOT = Path("/home/container/Steam/steamapps/workshop")
STALL = 300
ITEM_LIMIT = 7200
STATUS_INTERVAL = 15
ANSI = re.compile(rb"\x1b\[[0-9;]*m")
FATAL = re.compile(
    r"invalid password|password check for AppId|two.factor|steam guard code|"
    r"no subscription|access denied|failed to log ?in|login failed|"
    r"disk (?:full|write failure)|not enough disk space|no space left|"
    r"0x(?:202|212|606)\b", re.I)


class Failure(Exception):
    """Retryable session or download failure."""


class PermanentFailure(Failure):
    pass


class Log:
    """Read complete lines appended since this item was requested."""

    def __init__(self, path):
        self.path = path
        self.inode = None
        self.offset = 0
        if path.is_file():
            stat = path.stat()
            self.inode, self.offset = stat.st_ino, stat.st_size

    def lines(self):
        try:
            stream = self.path.open("rb")
        except FileNotFoundError:
            return
        with stream:
            stat = os.fstat(stream.fileno())
            if self.inode != stat.st_ino or stat.st_size < self.offset:
                self.inode, self.offset = stat.st_ino, 0
            stream.seek(self.offset)
            for line in stream:
                if not line.endswith(b"\n"):
                    break
                self.offset += len(line)
                yield line.decode(errors="replace").strip()


class Item:
    def __init__(self, item):
        self.id = item
        self.last_progress = self.last_report = monotonic()
        self.deadline = self.last_progress + ITEM_LIMIT
        self.received = 0
        self.confirmed = False
        self.patch = ROOT / "downloads" / f"state_{APP}_{APP}_{item}.patch"
        self.modified = None
        self.logs = [Log(Path(base) / "logs" / f"{name}_log.txt")
                     for base in ("Steam", "steamcmd") for name in ("workshop", "content")]

    def check(self):
        now = monotonic()
        # A slow or LAN-cached download may not emit regular network rates.
        try:
            modified = self.patch.stat().st_mtime_ns
        except FileNotFoundError:
            modified = None
        if modified is not None and modified != self.modified:
            self.last_progress = now
            self.modified = modified
        for log in self.logs:
            for line in log.lines():
                if log.path.name == "content_log.txt":
                    rate = re.search(r"[Dd]ownload rate: (\d+(?:\.\d+)?) ([KMGT]?bps)", line)
                    if rate and float(rate[1]) > 0:
                        print(f"[WORKSHOP] Steam download rate: {rate[1]} {rate[2]}")
                        self.last_progress = self.last_report = now
                elif f"[AppID {APP}]" in line:
                    result = re.search(rf"Download item {self.id} result\s*:\s*(.+)", line)
                    if result:
                        if FATAL.search(result[1]):
                            raise PermanentFailure(f"Item {self.id}: {result[1]}")
                        if result[1] != "OK":
                            raise Failure(f"Item {self.id}: {result[1]}")
                        self.confirmed = True
        if now >= self.deadline or now - self.last_progress >= STALL:
            raise Failure(f"Item {self.id} stalled or exceeded its time limit")
        if now - self.last_report >= 90:
            print(f"[WORKSHOP] Waiting for Steam progress on item {self.id}.")
            self.last_report = now

    def installed(self, status):
        row = re.search(rf"(?m)^\s*-\s*Item {self.id}\s*:\s*(.*)$", status)
        if not row:
            raise Failure(f"Steam omitted item {self.id} from Workshop status")
        if row[1].startswith("installed") and not re.search(r"required|downloading", row[1]):
            return True
        progress = re.search(r"(\d+)/(\d+) bytes", row[1])
        if progress:
            done, total = map(int, progress.groups())
            if self.received < done <= total:
                self.received = done
                self.last_progress = self.last_report = monotonic()
                scale = 1
                for unit in ("bytes", "KB", "MB", "GB", "TB", "PB", "EB"):
                    if total < scale * 1000 or unit == "EB":
                        break
                    scale *= 1000
                precision = 0 if scale == 1 else 2
                sizes = f"{done/scale:,.{precision}f}/{total/scale:,.{precision}f}"
                print(f"[WORKSHOP] Item {self.id}: {sizes} {unit} ({done/total:.1%})")
        return False


def response(proc, log, item=None, limit=60):
    """Steam's prompt has no newline. Keep draining stdout during transfers."""
    deadline = monotonic() + limit
    data = bytearray()
    while monotonic() < deadline:
        if item:
            item.check()
        if not select.select([proc.stdout], [], [], 1)[0]:
            continue
        chunk = os.read(proc.stdout.fileno(), 65536)
        if not chunk:
            raise Failure("SteamCMD exited before its next prompt")
        # Steam prints the account name and ID before the first prompt.
        if item is not None:
            log.write(chunk)
        data.extend(chunk)
        if FATAL.search(ANSI.sub(b"", data[-len(chunk)-256:]).decode(errors="replace")):
            raise PermanentFailure("SteamCMD reported an account, subscription or disk error")
        if b"Steam>" not in data[-128:]:
            continue
        text = ANSI.sub(b"", data).decode(errors="replace")
        if not text.rstrip().endswith("Steam>"):
            continue
        return text
    raise Failure("SteamCMD did not return to its prompt")


def send(proc, command):
    proc.stdin.write((command + "\n").encode())
    proc.stdin.flush()


def download(proc, log, item_id):
    item = Item(item_id)
    print(f"[WORKSHOP] Downloading item {item_id}.")
    validate = " validate" if os.getenv("VALIDATE_MODS") == "1" else ""
    send(proc, f"workshop_download_item {APP} {item_id}{validate}")
    reply = response(proc, log, item, ITEM_LIMIT)
    timeout = re.search(rf"ERROR! Timeout downloading item {item_id}\b", reply)
    if timeout and "ERROR!" not in reply.replace(timeout[0], "", 1):
        # The command timed out, but Steam's Workshop job can still be running.
        # Neither quit nor enqueue another download until this job finishes.
        print(f"[WORKSHOP] Item {item_id}: command timed out; monitoring the existing job.")
        while True:
            send(proc, f"workshop_status {APP}")
            status = response(proc, log, item)
            if "ERROR!" in status:
                raise Failure(f"SteamCMD failed to check item {item_id}")
            item.check()
            if item.installed(status) and item.confirmed:
                break
            until = monotonic() + STATUS_INTERVAL
            while monotonic() < until:
                sleep(1)
                item.check()
                if item.confirmed:
                    break
    elif "ERROR!" in reply or not re.search(rf"Success[.!] Downloaded item {item_id}\b", reply):
        raise Failure(f"SteamCMD did not confirm Workshop item {item_id}")
    folder = ROOT / "content" / APP / item_id
    if not any((Path(base) / name).is_file()
               for base, _, files in os.walk(folder) for name in files):
        raise Failure(f"Missing or empty Workshop item: {item_id}")


def shutdown(proc):
    try:
        send(proc, "quit")
    except BrokenPipeError:
        pass
    try:
        proc.communicate(timeout=10)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        proc.wait(timeout=5)
        proc.stdout.close()


def run(command, ids, attempts):
    index = 0
    for attempt in range(1, attempts + 1):
        if attempt > 1:
            print(f"[UPDATE] Retrying SteamCMD ({attempt}/{attempts})...")
            sleep(3)
        with open("steamcmd/steamcmd.log", "wb", buffering=0) as log:
            proc = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                    stderr=subprocess.STDOUT, start_new_session=True, bufsize=0)
            try:
                login = response(proc, log, limit=120)
                if not re.search(r"Waiting for user info.*?OK|Logged in OK", login, re.S):
                    raise Failure("SteamCMD did not confirm login")
                while index < len(ids):
                    item_id = ids[index]
                    download(proc, log, item_id)
                    index += 1
                    print(f"[WORKSHOP] Item {item_id} downloaded successfully. ({index}/{len(ids)})")
            except (Failure, BrokenPipeError) as error:
                message = f"[ERROR] {error}"
                print(message)
                log.write(f"\n{message}\n".encode())
                if isinstance(error, PermanentFailure):
                    break
            finally:
                shutdown(proc)
            if index == len(ids):
                return proc.returncode == 0
    return False


def stop(signum, frame):
    raise SystemExit(128 + signum)


if __name__ == "__main__":
    for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, stop)
    command = ["numactl", "--physcpubind=" + sys.argv[1], "./steamcmd/steamcmd.sh",
               "+@ShutdownOnFailedCommand", "0", "+@NoPromptForPassword", "1",
               "+force_install_dir", "/home/container/Steam", "+login",
               os.environ["STEAM_USER"], os.environ["STEAM_PASS"]]
    ids = sys.argv[2:]
    print(f"[WORKSHOP] Checking {len(ids)} items in one SteamCMD session.")
    if not run(command, ids, int(os.environ["STEAMCMD_ATTEMPTS"])):
        sys.exit("[ERROR] SteamCMD update failed. Server startup cancelled. Check steamcmd/steamcmd.log.")
