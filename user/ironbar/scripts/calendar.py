#!/usr/bin/env python3
"""Open Google Calendar in a Chrome app window, or move the existing one to the current workspace."""

import fcntl
import itertools
import json
import os
import subprocess
import sys
import time
from pathlib import Path

from _cache import CACHE_DIR

LOCK_DIR = Path(os.environ.get("XDG_RUNTIME_DIR") or CACHE_DIR)
LOCK_FILE = LOCK_DIR / "ironbar-calendar.lock"
LAUNCH_WAIT_SECONDS = 5.0
POLL_INTERVAL_SECONDS = 0.1


def find_calendar_con_id(node: dict) -> int | None:
    app_id = node.get("app_id") or ""
    instance = (node.get("window_properties") or {}).get("instance") or ""

    if app_id.startswith("chrome-calendar.google.com") or instance.startswith("calendar.google.com"):
        return node.get("id")

    for child in itertools.chain(node.get("nodes", ()), node.get("floating_nodes", ())):
        found = find_calendar_con_id(child)
        if found is not None:
            return found
    return None


def get_calendar_con_id() -> int | None:
    tree = json.loads(subprocess.check_output(["swaymsg", "-t", "get_tree"], text=True))
    return find_calendar_con_id(tree)


def main() -> None:
    LOCK_DIR.mkdir(parents=True, exist_ok=True)
    with open(LOCK_FILE, "w", encoding="utf-8") as lock_f:
        try:
            fcntl.flock(lock_f, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            # Another invocation is already launching or focusing the calendar window.
            return

        try:
            con_id = get_calendar_con_id()
        except (subprocess.SubprocessError, json.JSONDecodeError):
            sys.exit(1)

        if con_id is not None:
            subprocess.run(
                ["swaymsg", f"[con_id={con_id}] move to workspace current, focus"],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                check=False,
            )
            return

        subprocess.run(
            ["swaymsg", "exec", "--", "google-chrome-stable --new-window --app=https://calendar.google.com"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=False,
        )

        # Hold the lock until the new window registers in Sway so rapid clicks don't spawn duplicates.
        deadline = time.monotonic() + LAUNCH_WAIT_SECONDS
        while time.monotonic() < deadline:
            time.sleep(POLL_INTERVAL_SECONDS)
            try:
                if get_calendar_con_id() is not None:
                    return
            except (subprocess.SubprocessError, json.JSONDecodeError):
                return


if __name__ == "__main__":
    main()
