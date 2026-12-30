#!/usr/bin/env python3
"""secretbox: store secrets in the macOS Keychain, auto-collected from .env files."""
from __future__ import annotations

import argparse
import base64
import fcntl
import getpass
import json
import os
import re
import subprocess
import sys
import time
from contextlib import contextmanager
from pathlib import Path

SERVICE = os.environ.get("SECRETBOX_SERVICE", "secretbox")
HOME = Path(os.environ.get("SECRETBOX_HOME", Path.home() / ".secretbox"))
INDEX = HOME / "index.json"  # secret NAMES only, never values

NAME_RE = re.compile(r"[\w.\-]+(/[\w.\-]+)*", re.ASCII)
KEY_RE = re.compile(r"[A-Za-z_]\w*", re.ASCII)
QUOTED_RE = re.compile(r""""((?:\\.|[^"\\])*)"|'([^']*)'""")
MAX_BYTES = 2500  # `security -i` limits the length of a command line
SKIP_DIRS = {".git", "node_modules", "venv", ".venv", "dist", "build", "target"}
SKIP_SUFFIXES = (".example", ".sample", ".template", ".dist")


class SecretError(Exception):
    pass


# ---------- Keychain ----------

def kc_set(name: str, value: str) -> None:
    raw = value.encode()
    if len(raw) > MAX_BYTES:
        raise SecretError(f"{name}: values over {MAX_BYTES} bytes are not supported")
    # Send the command on stdin so the secret never shows up in `ps`.
    blob = base64.b64encode(raw).decode()
    cmd = f'add-generic-password -U -s "{SERVICE}" -a "{name}" -w "{blob}"\n'
    subprocess.run(["security", "-i"], input=cmd, text=True, capture_output=True)
    if kc_get(name) != value:  # `security -i` returns no error code, so read back to be sure
        raise SecretError(f"{name}: could not save to the Keychain")


def kc_get(name: str) -> str | None:
    r = subprocess.run(
        ["security", "find-generic-password", "-s", SERVICE, "-a", name, "-w"],
        text=True, capture_output=True,
    )
    if r.returncode == 44:  # not found
        return None
    if r.returncode != 0:
        raise SecretError(f"Keychain error: {r.stderr.strip()}")
    return base64.b64decode(r.stdout.strip()).decode()


def kc_delete(name: str) -> bool:
    r = subprocess.run(
        ["security", "delete-generic-password", "-s", SERVICE, "-a", name],
        capture_output=True,
    )
    return r.returncode == 0


# ---------- Index ----------

@contextmanager
def index():
    """Read/write the name list, locked so `watch` and manual commands don't clobber each other."""
    HOME.mkdir(mode=0o700, parents=True, exist_ok=True)
    with open(HOME / "lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        names = set(json.loads(INDEX.read_text())) if INDEX.exists() else set()
        before = set(names)
        yield names
        if names != before:
            tmp = INDEX.with_suffix(".tmp")
            tmp.write_text(json.dumps(sorted(names), indent=1))
            tmp.chmod(0o600)
            tmp.replace(INDEX)


def save(name: str, value: str) -> str:
    """Save one secret. Returns 'new', 'updated' or 'same'."""
    if not NAME_RE.fullmatch(name):
        raise SecretError(f"Invalid name: {name!r} (use letters, digits, . _ - /)")
    old = kc_get(name)
    if old != value:
        kc_set(name, value)
    with index() as names:
        names.add(name)
    return "same" if old == value else "new" if old is None else "updated"


# ---------- .env ----------

def parse_env(path: Path) -> dict[str, str]:
    result = {}
    for line in path.read_text(encoding="utf-8-sig", errors="replace").splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        key = re.sub(r"^export\s+", "", key.strip())
        value = value.strip()
        if not KEY_RE.fullmatch(key):
            continue
        if value[:1] in ("'", '"'):
            m = QUOTED_RE.match(value)
            if not m:
                print(f"  skipped {key}: multi-line values are not supported", file=sys.stderr)
                continue
            if m[1] is not None:  # double quotes: unescape
                value = re.sub(r'\\(["\\$])', r"\1", m[1])
            else:  # single quotes: keep as is
                value = m[2]
        else:
            value = re.split(r"\s+#", value)[0]
        if value:
            result[key] = value
    return result


def is_env_file(name: str) -> bool:
    return (name == ".env" or name.startswith(".env.")) and not name.endswith(SKIP_SUFFIXES)


def clean(part: str) -> str:
    return re.sub(r"[^A-Za-z0-9_.\-]", "-", part) or "root"


def import_values(project: str, values: dict[str, str]) -> None:
    for key, value in values.items():
        name = f"{project}/{key}"
        try:
            status = save(name, value)
        except SecretError as e:
            print(f"  error {e}", file=sys.stderr)
            continue
        if status != "same":
            print(f"  {'+' if status == 'new' else '~'} {name}", flush=True)


def scan(root: Path) -> dict[Path, list[Path]]:
    """Return {folder: [its .env files]}."""
    found = {}
    for folder, dirs, files in os.walk(root):
        dirs[:] = [d for d in dirs if d not in SKIP_DIRS]
        envs = sorted(f for f in files if is_env_file(f))
        if envs:
            found[Path(folder)] = [Path(folder) / f for f in envs]
    return found


def project_of(root: Path, folder: Path) -> str:
    return "/".join(clean(p) for p in (root.name, *folder.relative_to(root).parts))


def watch_once(roots: list[Path], seen: dict) -> None:
    for root in roots:
        for folder, files in scan(root).items():
            try:
                stamp = [(str(f), f.stat().st_mtime_ns) for f in files]
                if seen.get(folder) == stamp:
                    continue
                values = {}
                for f in files:  # .env first, .env.local overrides it
                    values.update(parse_env(f))
            except OSError as e:
                print(f"  cannot read: {e}", file=sys.stderr)
                continue
            import_values(project_of(root, folder), values)
            seen[folder] = stamp


# ---------- Commands ----------

def cmd_set(args):
    if sys.stdin.isatty():
        value = getpass.getpass(f"Value for {args.name} (hidden): ")
    else:
        value = sys.stdin.read().rstrip("\n")
    if not value:
        raise SecretError("Empty value, nothing saved")
    print({"new": "Saved", "updated": "Updated", "same": "Unchanged"}[save(args.name, value)])


def cmd_get(args):
    value = kc_get(args.name)
    if value is None:
        raise SecretError(f"No secret named {args.name}")
    if args.copy:
        subprocess.run(["pbcopy"], input=value, text=True, check=True)
        print("Copied to clipboard")
    else:
        print(value)


def cmd_list(args):
    with index() as names:
        for name in sorted(names):
            print(name)


def cmd_rm(args):
    deleted = kc_delete(args.name)
    with index() as names:
        names.discard(args.name)
    if not deleted:
        raise SecretError(f"No secret named {args.name}")
    print("Deleted")


def cmd_import(args):
    path = Path(args.file).resolve()
    import_values(args.project or clean(path.parent.name), parse_env(path))


def cmd_run(args):
    command = args.command[1:] if args.command[:1] == ["--"] else args.command
    if not command:
        raise SecretError("Missing command to run")
    env = dict(os.environ)
    prefix = args.project + "/"
    with index() as names:
        mine = [n for n in names if n.startswith(prefix) and "/" not in n[len(prefix):]]
    if not mine:
        raise SecretError(f"Project {args.project} has no secrets")
    for name in mine:
        value = kc_get(name)
        if value is not None:
            env[name[len(prefix):]] = value
    os.execvpe(command[0], command, env)


def cmd_watch(args):
    roots = [Path(d).expanduser().resolve() for d in args.dirs]
    for root in roots:
        if not root.is_dir():
            raise SecretError(f"Not a directory: {root}")
    print(f"Watching {', '.join(map(str, roots))} (Ctrl+C to stop)", flush=True)
    seen: dict = {}
    parent = os.getppid()
    while True:
        watch_once(roots, seen)
        # Don't leave the watcher orphaned if the app dies.
        if args.once or (args.exit_with_parent and os.getppid() != parent):
            return
        time.sleep(args.interval)


def main(argv=None):
    p = argparse.ArgumentParser(prog="secretbox", description=__doc__)
    sub = p.add_subparsers(required=True, dest="cmd")

    s = sub.add_parser("set", help="save a secret")
    s.add_argument("name")
    s.set_defaults(func=cmd_set)

    s = sub.add_parser("get", help="read a secret")
    s.add_argument("name")
    s.add_argument("-c", "--copy", action="store_true", help="copy instead of printing")
    s.set_defaults(func=cmd_get)

    sub.add_parser("list", help="list secret names").set_defaults(func=cmd_list)

    s = sub.add_parser("rm", help="delete a secret")
    s.add_argument("name")
    s.set_defaults(func=cmd_rm)

    s = sub.add_parser("import", help="import a .env file")
    s.add_argument("file")
    s.add_argument("-p", "--project")
    s.set_defaults(func=cmd_import)

    s = sub.add_parser("watch", help="auto-save when .env files change")
    s.add_argument("dirs", nargs="+")
    s.add_argument("--interval", type=float, default=3)
    s.add_argument("--once", action="store_true", help="scan once and exit")
    s.add_argument("--exit-with-parent", action="store_true", help=argparse.SUPPRESS)
    s.set_defaults(func=cmd_watch)

    s = sub.add_parser("run", help="run a command with the project's secrets as environment variables")
    s.add_argument("project")
    s.add_argument("command", nargs=argparse.REMAINDER)
    s.set_defaults(func=cmd_run)

    args = p.parse_args(argv)
    try:
        args.func(args)
    except SecretError as e:
        sys.exit(f"secretbox: {e}")
    except KeyboardInterrupt:
        sys.exit(130)


if __name__ == "__main__":
    main()
