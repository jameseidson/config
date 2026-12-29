#!/usr/bin/env python3
"""Inject variables from a .env file into a config template."""

import argparse
from pathlib import Path
from string import Template


def load_env(path: Path) -> dict[str, str]:
    env: dict[str, str] = {}
    for raw_line in path.read_text().splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#"):
            continue
        key, sep, value = line.partition("=")
        if not sep:
            continue
        key, value = key.strip(), value.strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in ("'", '"'):
            value = value[1:-1]
        env[key] = value
    return env


def inject_env(env_path: Path, src: Path, dst: Path) -> None:
    env = load_env(env_path)
    output = Template(src.read_text()).substitute(env)

    if dst.parent.is_symlink():
        dst.parent.unlink()
    dst.parent.mkdir(parents=True, exist_ok=True)

    if dst.is_symlink():
        dst.unlink()
    dst.touch(mode=0o600, exist_ok=True)
    dst.chmod(0o600)
    dst.write_text(output)


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Inject .env variables into a template file."
    )
    parser.add_argument("env_file", type=Path, help="Path to .env file")
    parser.add_argument("src", type=Path, help="Path to template file")
    parser.add_argument("dst", type=Path, help="Path to output file")
    args = parser.parse_args()
    inject_env(args.env_file, args.src, args.dst)


if __name__ == "__main__":
    main()
