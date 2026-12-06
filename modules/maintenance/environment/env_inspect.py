#!@python@ -IBS
import argparse
import json
import os
import sys
import time
from datetime import UTC, datetime

PROGRAM = "env-inspect"
VERSION = "@version@"


def utc_now():
    return datetime.now(UTC).isoformat(timespec="milliseconds").replace("+00:00", "Z")


def main():
    parser = argparse.ArgumentParser(
        prog=PROGRAM,
        description="Observe this invocation's execution context without loading project code.",
        epilog="Local evidence gaps appear in the result; this is not an atomic snapshot.",
    )
    commands = parser.add_subparsers(dest="command", required=True)
    context = commands.add_parser(
        "context",
        help="show cwd, Git, and direnv evidence",
        description="Show cwd, Git discovery with caller layout overrides, and direnv status. "
        "Git system/global and injected configuration are excluded. "
        "Direnv's recorded RC is not proof of successful loading; freshness only checks "
        "recorded watcher existence and second-resolution mtime for the matching RC.",
    )
    resources = commands.add_parser(
        "resources",
        help="show visible CPU, memory, and filesystem evidence",
        description="Show resource evidence for this process, not for the Nix daemon, "
        "remote builders, or other processes.",
    )
    for command in (context, resources):
        command.add_argument("--json", action="store_true", help="emit a compact JSON result")
    args = parser.parse_args()

    sys.path.append("@libexec@")
    if args.command == "context":
        from context import collect_context as collect
    else:
        from resources import collect_resources as collect

    started_at = utc_now()
    start = time.monotonic_ns()
    subject = {"kind": "current-process", "pid": os.getpid(), "uid": os.getuid(), "euid": os.geteuid()}
    facts = collect()
    result = {
        "schema": 1,
        "observer": {"program": PROGRAM, "version": VERSION, "source": os.path.realpath(__file__)},
        "subject": subject,
        "observation": {
            "started_at": started_at,
            "ended_at": utc_now(),
            "duration_ms": round((time.monotonic_ns() - start) / 1_000_000, 3),
        },
        "facts": facts,
    }
    print(json.dumps(result, separators=(",", ":")) if args.json else json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
