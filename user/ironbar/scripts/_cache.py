"""Shared XDG paths and file-locked atomic JSON caching for Ironbar scripts."""

from collections.abc import Callable
import fcntl
import json
import os
from pathlib import Path
import tempfile
import time

CACHE_DIR = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / "ironbar"
CONFIG_DIR = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "ironbar"


def atomic_write_json(path: Path, data: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_path = tempfile.mkstemp(dir=path.parent, prefix=f".{path.name}.", suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f)
        os.replace(tmp_path, path)
    except Exception:
        try:
            os.unlink(tmp_path)
        except OSError:
            pass
        raise


def read_json(path: Path) -> dict | None:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return None


def load_cached_json(
    cache_path: Path,
    lock_path: Path,
    ttl_seconds: float,
    fetch: Callable[[], dict],
    *,
    force: bool = False,
    prefer_cache: bool = False,
    default: dict | None = None,
) -> dict | None:
    if prefer_cache and not force:
        cached = read_json(cache_path)
        if cached is not None:
            return cached

    lock_path.parent.mkdir(parents=True, exist_ok=True)
    with open(lock_path, "w", encoding="utf-8") as lock_f:
        fcntl.flock(lock_f, fcntl.LOCK_EX)
        if not force and cache_path.exists():
            age = time.time() - cache_path.stat().st_mtime
            if age < ttl_seconds:
                cached = read_json(cache_path)
                if cached is not None:
                    return cached
        try:
            data = fetch()
            atomic_write_json(cache_path, data)
            return data
        except Exception:
            cached = read_json(cache_path)
            return cached if cached is not None else default
