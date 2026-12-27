#!/usr/bin/env python3
"""Check pacman and AUR updates, cache them for Ironbar, and open tofi / upgrade terminal."""

import argparse
import json
from pathlib import Path
import shlex
import shutil
import subprocess
import time

from _cache import CACHE_DIR, load_cached_json

UPDATES_CACHE = CACHE_DIR / "updates.json"
UPDATES_LOCK = CACHE_DIR / "updates.lock"
CACHE_TTL_SECONDS = 900  # 15 minutes
EMPTY_UPDATES = {"updated_at": 0, "repo": [], "aur": [], "count": 0}


def aur_helper() -> str | None:
    for name in ("yay", "paru"):
        if shutil.which(name):
            return name
    return None


def run_lines(cmd: list[str], timeout: float = 45.0) -> list[str]:
    try:
        res = subprocess.run(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=timeout,
            check=False,
        )
    except (OSError, subprocess.SubprocessError):
        return []
    return [line.strip() for line in res.stdout.splitlines() if line.strip()]


def fetch_updates() -> dict:
    repo = run_lines(["checkupdates"]) if shutil.which("checkupdates") else []
    helper = aur_helper()
    aur = run_lines([helper, "-Qua"]) if helper else []
    return {
        "updated_at": int(time.time()),
        "repo": repo,
        "aur": aur,
        "count": len(repo) + len(aur),
    }


def load_updates(force: bool = False, prefer_cache: bool = False) -> dict:
    return load_cached_json(
        UPDATES_CACHE,
        UPDATES_LOCK,
        CACHE_TTL_SECONDS,
        fetch_updates,
        force=force,
        prefer_cache=prefer_cache,
        default=EMPTY_UPDATES,
    ) or EMPTY_UPDATES


def run_in_terminal(cmd: str) -> None:
    script = shlex.quote(str(Path(__file__).resolve()))
    shell_cmd = (
        f"{cmd}; "
        f"{script} --force >/dev/null 2>&1 || true; "
        f"echo; read -rp 'Press Enter to close...'"
    )
    term_cmd = f"footclient bash -c {shlex.quote(shell_cmd)}"
    subprocess.run(
        ["swaymsg", "exec", "--", term_cmd],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        check=False,
    )


def open_menu() -> None:
    data = load_updates(prefer_cache=True)
    lines = list(data.get("repo", [])) + [f"[AUR] {pkg}" for pkg in data.get("aur", [])]
    count = len(lines)
    if not lines:
        lines = ["All packages up to date"]

    res = subprocess.run(
        ["tofi", "--prompt-text", f"updates ({count}): ", "--width", "520"],
        input="\n".join(lines) + "\n",
        stdout=subprocess.PIPE,
        text=True,
        check=False,
    )
    choice = res.stdout.strip()
    if res.returncode != 0 or not choice or choice == "All packages up to date":
        return

    if choice.startswith("[AUR] "):
        helper = aur_helper() or "yay"
        pkg = choice.removeprefix("[AUR] ").split()[0]
        run_in_terminal(f"{helper} -S {shlex.quote(pkg)}")
    else:
        pkg = choice.split()[0]
        run_in_terminal(f"sudo pacman -Syu {shlex.quote(pkg)}")


def open_upgrade() -> None:
    helper = aur_helper()
    run_in_terminal(f"{helper} -Syu" if helper else "sudo pacman -Syu")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--force", action="store_true", help="Force refresh cache")
    parser.add_argument("--bar-count", action="store_true", help="Print total out-of-date package count")
    parser.add_argument("--menu", action="store_true", help="Open tofi menu of out-of-date packages")
    parser.add_argument("--upgrade", action="store_true", help="Open terminal running full system upgrade")
    args = parser.parse_args()

    if args.menu:
        open_menu()
    elif args.upgrade:
        open_upgrade()
    elif args.bar_count:
        data = load_updates(force=args.force)
        print(data.get("count", 0))
    else:
        data = load_updates(force=args.force)
        print(json.dumps(data, indent=2))


if __name__ == "__main__":
    main()
