import errno
import json
import os
import re
import subprocess
import sys
from contextlib import ExitStack
from time import monotonic
from typing import NamedTuple


PROC_CGROUP = "/proc/self/cgroup"
PROC_MOUNTINFO = "/proc/self/mountinfo"
PROC_MEMINFO = "/proc/meminfo"
DIRECTORY = os.O_PATH | os.O_DIRECTORY
PATH_LIMIT = 4096
PROC_LIMIT = 512 * 1024
LEVEL_LIMIT = 32
MOUNT_ATTEMPTS = 8
CGROUP_SECONDS = 0.25
FILESYSTEM_SECONDS = 1.0
MOUNT_ESCAPE = re.compile(rb"\\(040|011|012|134)")
FILESYSTEM_TARGETS = {"cwd_filesystem": ".", "nix_store_filesystem": "/nix/store"}
CGROUP_SOURCE = f"{PROC_CGROUP}, {PROC_MOUNTINFO}, and cgroup v2 controller files"
FS_SOURCE = (
    f"statvfs(f_bavail * f_frsize, f_favail), fstat, /proc/self/fd, /proc/self/fdinfo, and {PROC_MOUNTINFO}"
)


class ObservationError(Exception):
    pass


class Mount(NamedTuple):
    root: bytes
    point: bytes
    fs_type: str


def _fact(status, source, data=None, reason=None, *, truncated=False):
    fact = {"status": status, "source": source, "data": {} if data is None else data}
    if reason is not None:
        fact["reason"] = reason
    if truncated:
        fact["truncated"] = True
    return fact


def _reason(error):
    if isinstance(error, ObservationError):
        return error.args[0]
    return {
        errno.EACCES: "permission-denied",
        errno.EPERM: "permission-denied",
        errno.ENOENT: "missing",
        errno.ENOTDIR: "not-a-directory",
        errno.ELOOP: "symlink-or-path-loop",
        errno.ETIMEDOUT: "timeout",
    }.get(error.errno, "read-failed")


def _truncated(reason):
    return reason in {"byte-limit", "level-limit", "mount-attempt-limit"}


def _read(file, limit):
    value = file.read(limit + 1)
    if len(value) > limit:
        raise ObservationError("byte-limit")
    return value


def _read_proc(path, limit):
    with open(path, "rb") as file:
        return _read(file, limit)


def _uint(value):
    if not value.isdigit() or len(value) > 20 or int(value) >= 2**64:
        raise ObservationError("invalid-data")
    return int(value)


def _positive(value):
    number = _uint(value)
    if number == 0:
        raise ObservationError("invalid-data")
    return number


def _proc_value(value, key):
    values = [line[len(key) :].split() for line in value.split(b"\n") if line.startswith(key)]
    if not values:
        raise ObservationError("field-not-reported")
    if len(values) != 1:
        raise ObservationError("invalid-data")
    return values[0]


def _affinity():
    source = "sched_getaffinity(0)"
    try:
        cpus = sorted(os.sched_getaffinity(0))
    except OSError as error:
        return _fact("unavailable", source, reason=_reason(error))
    data = {"count": len(cpus), "cpu_ids": cpus[:1024]}
    if len(cpus) > len(data["cpu_ids"]):
        return _fact("partial", source, data, "cpu-list-limit", truncated=True)
    return _fact("ok", source, data)


def _mem_available():
    try:
        fields = _proc_value(_read_proc(PROC_MEMINFO, 64 * 1024), b"MemAvailable:")
        if len(fields) != 2 or fields[1] != b"kB":
            raise ObservationError("invalid-data")
        return _fact("ok", PROC_MEMINFO, {"mem_available_bytes": _uint(fields[0]) * 1024})
    except (ObservationError, OSError) as error:
        reason = _reason(error)
        return _fact("unavailable", PROC_MEMINFO, reason=reason, truncated=_truncated(reason))


def _mount_unescape(value):
    return MOUNT_ESCAPE.sub(lambda match: bytes([int(match[1], 8)]), value)


def _mounts(value):
    mounts = {}
    for line in value.split(b"\n"):
        if not line:
            continue
        left, sep, right = line.partition(b" - ")
        fields, tail = left.split(b" "), right.split(b" ")
        if not sep or len(fields) < 6 or len(tail) != 3 or not tail[0].isascii():
            raise ObservationError("invalid-mountinfo")
        mount_id = _positive(fields[0])
        if mount_id in mounts:
            raise ObservationError("invalid-mountinfo")
        mounts[mount_id] = Mount(
            _mount_unescape(fields[3]), _mount_unescape(fields[4]), tail[0].decode("ascii")
        )
    return mounts


def _path_parts(path):
    if len(path) > PATH_LIMIT:
        raise ObservationError("byte-limit")
    if path == b"/":
        return []
    parts = path[1:].split(b"/")
    if not path.startswith(b"/") or b"\0" in path or any(p in (b"", b".", b"..") for p in parts):
        raise ObservationError("unmappable-cgroup-path")
    return parts


def _memberships(value):
    v2 = None
    v1 = False
    for line in value.split(b"\n"):
        if not line:
            continue
        fields = line.split(b":", 2)
        if len(fields) != 3 or not fields[2].startswith(b"/"):
            raise ObservationError("invalid-membership")
        hierarchy, controllers, path = fields
        if hierarchy == b"0" and not controllers and v2 is None:
            v2 = path
        elif controllers and _positive(hierarchy):
            v1 = True
        else:
            raise ObservationError("invalid-membership")
    return v2, v1


def _mount_id(fd):
    fields = _proc_value(_read_proc(f"/proc/self/fdinfo/{fd}", 1024), b"mnt_id:")
    if len(fields) != 1:
        raise ObservationError("invalid-data")
    return _positive(fields[0])


def _directory(stack, mount_id, path, *, parent=None):
    fd = os.open(path, DIRECTORY | os.O_NOFOLLOW, dir_fd=parent)
    stack.callback(os.close, fd)
    if _mount_id(fd) != mount_id:
        raise ObservationError("mount-mismatch")
    return fd


def _control(fd, mount_id, name):
    flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK
    with os.fdopen(os.open(name, flags, dir_fd=fd), "rb") as file:
        if _mount_id(file.fileno()) != mount_id:
            raise ObservationError("mount-mismatch")
        return _read(file, 4096).strip()


def _cpu_limit(value):
    fields = value.split()
    if len(fields) != 2:
        raise ObservationError("invalid-data")
    quota, period = fields
    return {"quota_us": "max" if quota == b"max" else _positive(quota), "period_us": _positive(period)}


def _memory_limit(value):
    return "max" if value == b"max" else _uint(value)


def _cpuset(value):
    previous = -1
    for item in value.split(b",") if value else ():
        low, sep, high = item.partition(b"-")
        start = _uint(low)
        end = _uint(high) if sep else start
        if start <= previous or end < start:
            raise ObservationError("invalid-data")
        previous = end
    return value.decode("ascii")


CONTROLS = {
    "cpu.max": _cpu_limit,
    "memory.max": _memory_limit,
    "memory.current": _uint,
    "cpuset.cpus.effective": _cpuset,
}


def _levels(stack, mount_id, mount, suffix, deadline):
    if len(suffix) + 1 > LEVEL_LIMIT:
        raise ObservationError("level-limit")
    fds = [_directory(stack, mount_id, mount.point)]
    for name in suffix:
        if monotonic() >= deadline:
            raise ObservationError("timeout")
        fds.append(_directory(stack, mount_id, name, parent=fds[-1]))
    levels = []
    truncated = False
    for depth, fd in enumerate(reversed(fds)):
        if monotonic() >= deadline:
            return levels, "timeout", truncated
        level = {"parents_from_self": depth}
        errors = {}
        for name, parse in CONTROLS.items():
            try:
                level[name] = parse(_control(fd, mount_id, name))
            except (ObservationError, OSError) as error:
                errors[name] = _reason(error)
                truncated |= _truncated(errors[name])
        if errors:
            level["errors"] = errors
        levels.append(level)
    return levels, None, truncated


def _read_cgroup(data, mounts, parts, has_v1):
    choices = []
    failures = []
    for mount_id, mount in mounts.items():
        if mount.fs_type != "cgroup2":
            continue
        try:
            root = _path_parts(mount.root)
            _path_parts(mount.point)
        except ObservationError as error:
            failures.append(_reason(error))
            continue
        if parts[: len(root)] == root:
            choices.append((len(root), mount_id, mount))
    truncated = any(map(_truncated, failures))
    if not choices:
        reason = "unmappable-cgroup-mount" if failures else "no-visible-cgroup2-mount"
        return _fact("unavailable", CGROUP_SOURCE, data, reason, truncated=truncated)
    choices.sort()
    deadline = monotonic() + CGROUP_SECONDS
    for depth, mount_id, mount in choices[:MOUNT_ATTEMPTS]:
        try:
            if monotonic() >= deadline:
                raise ObservationError("timeout")
            with ExitStack() as stack:
                levels, stop, level_truncated = _levels(stack, mount_id, mount, parts[depth:], deadline)
        except (ObservationError, OSError) as error:
            failures.append(_reason(error))
            truncated |= _truncated(failures[-1])
            continue
        data.update(
            mount={"id": mount_id, "root": os.fsdecode(mount.root), "point": os.fsdecode(mount.point)},
            levels=levels,
            above_mount_root="outside-selected-mount" if depth else "unknown",
        )
        if failures:
            data["other_mount_errors"] = sorted(set(failures))
        reason = stop or ("v1-controllers-not-inspected" if has_v1 else "ancestor-coverage-incomplete")
        return _fact("partial", CGROUP_SOURCE, data, reason, truncated=truncated or level_truncated)
    reason = "mount-attempt-limit" if len(choices) > MOUNT_ATTEMPTS else failures[0]
    data["mount_errors"] = sorted(set(failures))
    return _fact("unavailable", CGROUP_SOURCE, data, reason, truncated=truncated or _truncated(reason))


def _cgroup(mounts, mount_error):
    data = {}
    try:
        data["namespace"] = os.readlink("/proc/self/ns/cgroup")
    except OSError as error:
        data["namespace_error"] = _reason(error)
    try:
        path, has_v1 = _memberships(_read_proc(PROC_CGROUP, 64 * 1024))
        if path is None:
            if has_v1:
                return _fact("unsupported", CGROUP_SOURCE, data | {"version": 1}, "cgroup-v1")
            raise ObservationError("membership-not-reported")
        data.update(version=2, has_v1_membership=has_v1)
        parts = _path_parts(path)
        data["path"] = os.fsdecode(path)
        if mount_error is not None:
            data["mountinfo_error"] = mount_error
            raise ObservationError("mountinfo-unavailable")
        return _read_cgroup(data, mounts, parts, has_v1)
    except (ObservationError, OSError) as error:
        reason = _reason(error)
        return _fact("unavailable", CGROUP_SOURCE, data, reason, truncated=_truncated(mount_error or reason))


def _filesystem_data(path):
    fd = os.open(path, DIRECTORY)
    try:
        space = os.statvfs(fd)
        device = os.fstat(fd).st_dev
        data = {
            "requested_path": path,
            "available_bytes": space.f_bavail * space.f_frsize,
            "available_inodes": space.f_favail if space.f_files else None,
            "read_only": bool(space.f_flag & os.ST_RDONLY),
            "device": f"{os.major(device)}:{os.minor(device)}",
            "statvfs_fsid": hex(space.f_fsid),
            "space_may_be_shared": True,
        }
        errors = {}
        if not space.f_files:
            errors["available_inodes"] = "inode-capacity-not-reported"
        try:
            resolved = os.readlink(f"/proc/self/fd/{fd}")
            if len(os.fsencode(resolved)) > PATH_LIMIT:
                raise ObservationError("byte-limit")
            data["resolved_path"] = resolved
        except (ObservationError, OSError) as error:
            errors["resolved_path"] = _reason(error)
        try:
            data["mount_id"] = _mount_id(fd)
        except (ObservationError, OSError) as error:
            errors["mount_id"] = _reason(error)
        if errors:
            data["errors"] = errors
        return data
    finally:
        os.close(fd)


def _probe_filesystem(path):
    probe = subprocess.Popen(
        [sys.executable, "-IBS", os.path.abspath(__file__), path],
        env={"LC_ALL": "C"},
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
    )
    try:
        raw, _ = probe.communicate(timeout=FILESYSTEM_SECONDS)
    except subprocess.TimeoutExpired:
        probe.kill()
        probe.stdout.close()
        try:
            probe.wait(timeout=0.02)
        except subprocess.TimeoutExpired:
            pass
        raise ObservationError("timeout") from None
    if probe.returncode != 0:
        raise ObservationError("filesystem-probe-failed")
    result = json.loads(raw)
    if "reason" in result:
        raise ObservationError(result["reason"])
    return result


def _filesystem(path, mounts, mount_error):
    data = {"requested_path": path}
    try:
        data = _probe_filesystem(path)
    except (ObservationError, OSError, ValueError) as error:
        reason = "invalid-probe-response" if isinstance(error, ValueError) else _reason(error)
        return _fact("unavailable", FS_SOURCE, data, reason, truncated=_truncated(reason))
    errors = data.get("errors", {})
    if "mount_id" in data:
        mount = mounts.get(data["mount_id"])
        if mount is None:
            errors["filesystem_type"] = mount_error or "mount-not-reported"
        else:
            data["filesystem_type"] = mount.fs_type
    if errors:
        data["errors"] = errors
        reason = next(iter(errors.values())) if len(errors) == 1 else "filesystem-details-incomplete"
        return _fact("partial", FS_SOURCE, data, reason, truncated=any(map(_truncated, errors.values())))
    return _fact("ok", FS_SOURCE, data)


def collect_resources() -> dict[str, dict]:
    mounts, mount_error = {}, None
    try:
        mounts = _mounts(_read_proc(PROC_MOUNTINFO, PROC_LIMIT))
    except (ObservationError, OSError) as error:
        mount_error = _reason(error)
    return {
        "cpu_affinity": _affinity(),
        "cgroup": _cgroup(mounts, mount_error),
        "mem_available": _mem_available(),
        **{key: _filesystem(path, mounts, mount_error) for key, path in FILESYSTEM_TARGETS.items()},
    }


if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in FILESYSTEM_TARGETS.values():
        raise SystemExit(2)
    try:
        data = _filesystem_data(sys.argv[1])
    except (ObservationError, OSError) as error:
        data = {"reason": _reason(error)}
    print(json.dumps(data))
