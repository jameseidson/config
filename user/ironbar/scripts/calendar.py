#!/usr/bin/env python3
"""Open Google Calendar in a Chrome app window, or move the existing one to the current workspace."""

import itertools
import json
import subprocess
import sys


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


def main() -> None:
    try:
        tree = json.loads(subprocess.check_output(["swaymsg", "-t", "get_tree"], text=True))
    except (subprocess.SubprocessError, json.JSONDecodeError):
        sys.exit(1)

    con_id = find_calendar_con_id(tree)
    if con_id is not None:
        cmd = ["swaymsg", f"[con_id={con_id}] move to workspace current, focus"]
    else:
        cmd = ["swaymsg", "exec", "--", "google-chrome-stable --new-window --app=https://calendar.google.com"]
    subprocess.run(cmd, check=False)


if __name__ == "__main__":
    main()
