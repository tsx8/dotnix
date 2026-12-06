from __future__ import annotations

import errno
import os
import selectors
import signal
import subprocess
import time
from dataclasses import dataclass

STDOUT_MAX_BYTES = 512 * 1024
STDERR_MAX_BYTES = 8 * 1024
_ENV = {"LC_ALL": "C", "LANG": "C", "SYSTEMD_COLORS": "0"}


@dataclass(frozen=True)
class Capture:
    stdout: bytes = b""
    returncode: int | None = None
    reason: str | None = None
    truncated: bool = False
    diagnostic: str | None = None

    def failure(self) -> str:
        return self.reason or self.diagnostic or "command-failed"


def os_error(error: OSError) -> str:
    if error.errno in (errno.EACCES, errno.EPERM):
        return "permission-denied"
    if error.errno == errno.ENOENT:
        return "not-found"
    return "io-error"


def _diagnostic(stderr: bytearray) -> str | None:
    message = stderr.lower().strip()
    if not message:
        return None
    if any(
        phrase in message
        for phrase in (
            b"permission denied",
            b"access denied",
            b"operation not permitted",
            b"insufficient permissions",
            b"authentication required",
        )
    ):
        return "permission-denied"
    if any(
        phrase in message
        for phrase in (
            b"failed to connect to bus",
            b"failed to connect to system scope bus",
            b"failed to connect to user scope bus",
            b"failed to get d-bus connection",
        )
    ):
        return "bus-unavailable"
    if b"no journal files were found" in message:
        return "journal-unavailable"
    if b"no journal boot entry found" in message or b"no such boot id" in message:
        return "boot-not-visible"
    return "command-warning"


def run(
    command: list[str],
    *,
    user_manager: bool = False,
    timeout: float = 10.0,
    stdout_limit: int = STDOUT_MAX_BYTES,
) -> Capture:
    if not os.path.isabs(command[0]):
        return Capture(reason="command-not-configured")
    env = _ENV.copy()
    if user_manager:
        local_user_runtime = f"/run/user/{os.geteuid()}"
        if os.environ.get("XDG_RUNTIME_DIR") == local_user_runtime:
            env["XDG_RUNTIME_DIR"] = local_user_runtime
        local_user_bus = f"unix:path={local_user_runtime}/bus"
        if os.environ.get("DBUS_SESSION_BUS_ADDRESS") == local_user_bus:
            env["DBUS_SESSION_BUS_ADDRESS"] = local_user_bus
    deadline = time.monotonic() + timeout
    try:
        process = subprocess.Popen(
            command,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            env=env,
            start_new_session=True,
        )
    except FileNotFoundError:
        return Capture(reason="command-not-found")
    except OSError as error:
        return Capture(reason=os_error(error))

    stdout, stderr = bytearray(), bytearray()
    reason = None
    assert process.stdout is not None and process.stderr is not None
    with process.stdout, process.stderr, selectors.DefaultSelector() as selector:
        try:
            for stream, buffer, limit, name in (
                (process.stdout, stdout, stdout_limit, "stdout"),
                (process.stderr, stderr, STDERR_MAX_BYTES, "stderr"),
            ):
                os.set_blocking(stream.fileno(), False)
                selector.register(stream, selectors.EVENT_READ, (buffer, limit, name))

            while selector.get_map() and reason is None:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise subprocess.TimeoutExpired(command, timeout)
                for key, _ in selector.select(remaining):
                    buffer, limit, name = key.data
                    capacity = limit - len(buffer)
                    chunk = os.read(key.fd, min(64 * 1024, capacity + 1))
                    if not chunk:
                        selector.unregister(key.fd)
                        continue
                    buffer.extend(chunk[:capacity])
                    if len(chunk) > capacity:
                        reason = f"{name}-limit"
                        break
            if reason is None:
                process.wait(timeout=max(0.0, deadline - time.monotonic()))
        except subprocess.TimeoutExpired:
            reason = "timeout"
        except OSError:
            reason = "capture-failed"
        finally:
            if reason is not None:
                try:
                    os.killpg(process.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                try:
                    process.wait(timeout=0.25)
                except subprocess.TimeoutExpired:
                    pass

    diagnostic = _diagnostic(stderr)
    if process.returncode not in (None, 0) and diagnostic == "command-warning":
        diagnostic = "command-failed"
    return Capture(
        stdout=bytes(stdout),
        returncode=process.returncode,
        reason=reason,
        truncated=reason in ("stdout-limit", "stderr-limit", "timeout", "capture-failed"),
        diagnostic=diagnostic,
    )
