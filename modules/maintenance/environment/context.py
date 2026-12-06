import base64
import binascii
import json
import os
import re
import selectors
import signal
import subprocess
import sys
import time
import zlib

GIT = "@git@"
DIRENV = "@direnv@"
COMMAND_SECONDS = 2
COMMAND_BYTES = 64 * 1024
WATCH_BYTES = 256 * 1024
WATCH_COUNT = 2048

GIT_LAYOUT = (
    "GIT_DIR",
    "GIT_COMMON_DIR",
    "GIT_OBJECT_DIRECTORY",
    "GIT_WORK_TREE",
    "GIT_IMPLICIT_WORK_TREE",
    "GIT_CEILING_DIRECTORIES",
    "GIT_DISCOVERY_ACROSS_FILESYSTEM",
)
DIRENV_CONFIG = ("HOME", "PWD", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_DATA_HOME", "DIRENV_CONFIG")
AUTHORIZATION = {0: "allowed", 1: "not_allowed", 2: "denied"}


class ProbeError(Exception):
    def __init__(self, reason, status="unavailable", truncated=False):
        self.reason = reason
        self.status = status
        self.truncated = truncated


def fact(source, data, *, status="ok", reason=None, truncated=False):
    result = {"status": status, "source": source, "data": data}
    if reason is not None:
        result["reason"] = reason
    if truncated:
        result["truncated"] = True
    return result


def failed(source, data, error, *, partial=False):
    return fact(
        source, data, status="partial" if partial else error.status,
        reason=error.reason, truncated=error.truncated,
    )


def inherited(names):
    return {key: os.environ[key] for key in names if key in os.environ}


def run(argv, env):
    deadline = time.monotonic() + COMMAND_SECONDS
    streams = [bytearray(), bytearray()]
    remaining = COMMAND_BYTES
    try:
        process = subprocess.Popen(
            argv, env={"LC_ALL": "C", "PATH": "/dev/null", **env}, stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True,
        )
    except PermissionError as error:
        raise ProbeError("permission-denied") from error
    except OSError as error:
        raise ProbeError("spawn-failed") from error
    try:
        with selectors.DefaultSelector() as selector:
            selector.register(process.stdout, selectors.EVENT_READ, streams[0])
            selector.register(process.stderr, selectors.EVENT_READ, streams[1])
            while selector.get_map():
                seconds = deadline - time.monotonic()
                ready = selector.select(seconds) if seconds > 0 else []
                if not ready:
                    raise ProbeError("timeout")
                for key, _ in ready:
                    chunk = os.read(key.fd, min(8192, remaining + 1))
                    if not chunk:
                        selector.unregister(key.fileobj)
                    elif len(chunk) > remaining:
                        raise ProbeError("output-limit", truncated=True)
                    else:
                        key.data.extend(chunk)
                        remaining -= len(chunk)
        code = process.wait(timeout=max(0, deadline - time.monotonic()))
        return code, bytes(streams[0]), bytes(streams[1])
    except subprocess.TimeoutExpired as error:
        raise ProbeError("timeout") from error
    except OSError as error:
        raise ProbeError("read-failed") from error
    finally:
        if process.returncode is None:
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            try:
                process.wait(timeout=0.2)
            except subprocess.TimeoutExpired:
                pass
        process.stdout.close()
        process.stderr.close()


def path_evidence(probe, env):
    code, out, _ = run([sys.executable, "-IBS", __file__, probe], env)
    if code == 0 and out in (b"absent\n", b"fresh\n", b"stale\n"):
        return out[:-1].decode("ascii")
    if code == 1 and out in (
        b"git-discovery-inconclusive\n", b"rc-discovery-inconclusive\n", b"rc-not-watched\n", b"watcher-stat-failed\n",
    ):
        raise ProbeError(out[:-1].decode("ascii"), "unknown")
    raise ProbeError("path-check-failed", "unknown")


def absolute_path(value):
    return isinstance(value, str) and value.startswith("/") and "\0" not in value


def git_path(output):
    value = os.fsdecode(output.removesuffix(b"\n"))
    if not output.endswith(b"\n") or not absolute_path(value):
        raise ProbeError("invalid-git-output", "unknown")
    return value


def no_repository(error):
    return error == b"fatal: not a git repository (or any of the parent directories): .git\n" or (
        error.startswith(b"fatal: not a git repository (or any parent up to mount point ")
        and error.endswith(b")\nStopping at filesystem boundary (GIT_DISCOVERY_ACROSS_FILESYSTEM not set).\n")
    )


def verify_negative_discovery(probe):
    git = probe == "git-absence"
    markers = ((".git",), ("HEAD", "objects")) if git else ((".envrc",), (".env",))
    reason = "git-discovery-inconclusive" if git else "rc-discovery-inconclusive"

    def exists(path):
        try:
            os.lstat(path)
        except FileNotFoundError:
            return False
        return True

    try:
        path = os.getcwd()
        if not git and os.environ.get("PWD", path) != path:
            raise ProbeError(reason, "unknown")
        for _ in range(128):
            if any(all(exists(os.path.join(path, name)) for name in group) for group in markers):
                break
            parent = os.path.dirname(path)
            if path == parent:
                return
            path = parent
    except OSError as error:
        raise ProbeError(reason, "unknown") from error
    raise ProbeError(reason, "unknown")


def git_head(query):
    code, output, error = query("rev-parse", "--verify", "--quiet", "--end-of-options", "HEAD")
    if code == 0:
        if not re.fullmatch(rb"(?:[0-9a-f]{40}|[0-9a-f]{64})\n", output):
            raise ProbeError("invalid-git-output", "unknown")
        return {"state": "resolved", "oid": output[:-1].decode("ascii")}
    if code == 1 and not error:
        sym_code, sym_output, _ = query("symbolic-ref", "--quiet", "HEAD")
        ref = sym_output.removesuffix(b"\n")
        if sym_code == 0 and ref.startswith(b"refs/heads/") and b"\n" not in ref and b"\0" not in ref:
            ref = os.fsdecode(ref)
            exists, _, error = query("show-ref", "--exists", ref)
            if exists == 2 and error == b"error: reference does not exist\n":
                return {"state": "unborn", "ref": ref}
    raise ProbeError("git-head-unresolved", "unknown")


def workspace():
    source = f"{GIT} rev-parse / symbolic-ref / show-ref; lstat after negative discovery"
    layout = inherited(GIT_LAYOUT)
    env = {
        "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_CONFIG_GLOBAL": "/dev/null",
        "GIT_EXEC_PATH": "/dev/null",
        "GIT_OPTIONAL_LOCKS": "0",
        "GIT_NO_LAZY_FETCH": "1",
        **layout,
    }
    data = {"layout_env": sorted(layout), "config_scope": "repository-only"}

    def query(*args):
        return run([GIT, "--no-pager", "-c", "core.fsmonitor=false", *args], env)

    try:
        code, output, error = query("rev-parse", "--is-bare-repository", "--absolute-git-dir")
        if code != 0:
            if code == 128 and not layout.keys() & {"GIT_DIR", "GIT_COMMON_DIR", "GIT_OBJECT_DIRECTORY"} and no_repository(error):
                path_evidence("git-absence", {})
                return fact(source, data, status="not_applicable", reason="no-repository-discovered")
            raise ProbeError("git-discovery-failed")
        bare, _, directory = output.partition(b"\n")
        if bare not in (b"true", b"false"):
            raise ProbeError("invalid-git-output", "unknown")
        data.update(git_dir=git_path(directory), kind="bare" if bare == b"true" else "git-directory")
    except ProbeError as error:
        return failed(source, data, error)

    data.update(root=None, head={"state": "unknown"})
    root_error = None
    if data["kind"] != "bare":
        try:
            code, output, error = query("rev-parse", "--show-toplevel")
            if code == 0:
                data.update(root=git_path(output), kind="worktree")
            elif code != 128 or error != b"fatal: this operation must be run in a work tree\n":
                raise ProbeError("git-root-unresolved", "unknown")
        except ProbeError as error:
            root_error = error
    try:
        data["head"] = git_head(query)
    except ProbeError as error:
        if root_error is None or error.truncated:
            root_error = error
    return failed(source, data, root_error, partial=True) if root_error else fact(source, data)


def parse_watches(encoded):
    if not encoded:
        raise ProbeError("watchers-not-recorded", "unknown")
    if len(encoded) > COMMAND_BYTES:
        raise ProbeError("watcher-limit", "unknown", truncated=True)
    try:
        compressed = base64.b64decode(encoded.strip(), altchars=b"-_", validate=True)
        inflater = zlib.decompressobj()
        decoded = inflater.decompress(compressed, WATCH_BYTES + 1)
        if len(decoded) > WATCH_BYTES:
            raise ProbeError("watcher-limit", "unknown", truncated=True)
        if not inflater.eof or inflater.unused_data:
            raise ValueError
        records = json.loads(decoded)
        if not isinstance(records, list):
            raise ValueError
        if len(records) > WATCH_COUNT:
            raise ProbeError("watcher-limit", "unknown", truncated=True)
        watches = {}
        for item in records:
            path, exists, modtime = item["path"], item["exists"], item["modtime"]
            if (not absolute_path(path) or path in watches or type(exists) is not bool
                    or type(modtime) is not int or not -(2**63) <= modtime < 2**63):
                raise ValueError
            watches[path] = (exists, modtime)
        return watches
    except (binascii.Error, zlib.error, ValueError, RecursionError, TypeError, KeyError) as error:
        raise ProbeError("invalid-watchers", "unknown") from error


def watcher_state(watches, rc):
    if rc not in watches or not watches[rc][0]:
        raise ProbeError("rc-not-watched", "unknown")
    unreadable = False
    for path, (existed, modtime) in watches.items():
        try:
            mtime_ns = max(os.lstat(path).st_mtime_ns, os.stat(path).st_mtime_ns)
        except FileNotFoundError:
            if existed:
                return "stale"
        except (OSError, UnicodeError):
            unreadable = True
        else:
            if not existed or mtime_ns // 1_000_000_000 != modtime:
                return "stale"
    if unreadable:
        raise ProbeError("watcher-stat-failed", "unknown")
    return "fresh"


def rc_path(value):
    return absolute_path(value) and os.path.basename(value) in (".envrc", ".env")


def environment():
    source = f"{DIRENV} status --json; lstat after negative discovery; inherited DIRENV_WATCHES and lstat/stat for freshness"
    data = {
        "found_state": "unknown", "found_rc": None, "authorization": "unknown",
        "loaded_state": "unknown", "loaded_rc": None, "matches_found_rc": None,
        "freshness": "unknown", "freshness_scope": "recorded-watchers-existence-and-mtime-seconds",
    }
    env = inherited(DIRENV_CONFIG)
    marker = os.environ.get("DIRENV_FILE")
    watches = watch_error = None
    if marker:
        try:
            if not rc_path(marker):
                raise ProbeError("invalid-loaded-rc-marker", "unknown")
            encoded = os.environ.get("DIRENV_WATCHES")
            watches = parse_watches(encoded)
            env.update(DIRENV_FILE=marker, DIRENV_WATCHES=encoded)
        except ProbeError as error:
            watch_error = error

    try:
        code, output, _ = run([DIRENV, "status", "--json"], env)
        if code != 0:
            raise ProbeError("direnv-status-failed")
        state = json.loads(output)["state"]
        if not isinstance(state, dict):
            raise ValueError
    except ProbeError as error:
        return failed(source, data, error)
    except (ValueError, RecursionError, TypeError, KeyError):
        return fact(source, data, status="unknown", reason="invalid-direnv-output")

    issue = watch_error
    found = state.get("foundRC", False)
    loaded = state.get("loadedRC", False)
    if found is None:
        try:
            path_evidence("direnv-absence", inherited(("PWD",)))
            data.update(found_state="not_found", authorization="not_applicable")
        except ProbeError as error:
            issue = issue or error
    elif isinstance(found, dict) and rc_path(found.get("path")):
        allowed = found.get("allowed")
        authorization = AUTHORIZATION.get(allowed, "unknown") if type(allowed) is int else "unknown"
        data.update(found_state="found", found_rc=found["path"], authorization=authorization)
        if authorization == "unknown":
            issue = issue or ProbeError("unknown-direnv-authorization", "unknown")
    else:
        issue = issue or ProbeError("invalid-direnv-found-rc", "unknown")

    if not marker and loaded is None:
        data.update(loaded_state="not_recorded", freshness="not_applicable")
    elif watches is not None and isinstance(loaded, dict) and loaded.get("path") == marker:
        data.update(loaded_state="reported", loaded_rc=marker)
        if data["found_state"] != "unknown":
            data["matches_found_rc"] = marker == data["found_rc"]
        if data["matches_found_rc"]:
            data["watcher_count"] = len(watches)
            try:
                data["freshness"] = path_evidence(
                    "watcher-freshness", {"DIRENV_FILE": marker, "DIRENV_WATCHES": encoded},
                )
            except ProbeError as error:
                issue = issue or error
        elif data["matches_found_rc"] is False:
            issue = issue or ProbeError("different-rc", "unknown")
    else:
        issue = issue or ProbeError("loaded-rc-unavailable", "unknown")
    return failed(source, data, issue, partial=True) if issue else fact(source, data)


def collect_context():
    try:
        process = fact("os.getcwd", {"cwd": os.getcwd()})
    except OSError:
        process = fact("os.getcwd", {"cwd": None}, status="unavailable", reason="cwd-unavailable")
    value = os.environ.get("IN_NIX_SHELL")
    if value in ("pure", "impure"):
        hint = fact("inherited IN_NIX_SHELL", {"hint": value})
    else:
        hint = fact(
            "inherited IN_NIX_SHELL", {"hint": None}, status="unknown",
            reason="hint-not-set" if value is None else "unrecognized-hint",
        )
    return {"process": process, "workspace": workspace(), "environment": environment(), "nix_shell": hint}


if __name__ == "__main__":
    try:
        if sys.argv[1:] in (["git-absence"], ["direnv-absence"]):
            verify_negative_discovery(sys.argv[1])
            print("absent")
        elif sys.argv[1:] == ["watcher-freshness"]:
            print(watcher_state(parse_watches(os.environ.get("DIRENV_WATCHES")), os.environ.get("DIRENV_FILE")))
        else:
            raise SystemExit(2)
    except ProbeError as error:
        print(error.reason)
        raise SystemExit(1)
