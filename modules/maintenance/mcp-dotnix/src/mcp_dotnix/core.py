from __future__ import annotations

import datetime as dt
import json
import os
import platform
import re
import socket
import time
from pathlib import Path
from typing import Generic, Literal, NotRequired, TypeAlias, TypedDict, TypeVar, cast

from mcp_dotnix.capture import Capture, os_error, run

SYSTEMCTL = "@systemctl@"
JOURNALCTL = "@journalctl@"
NIXOS_VERSION = "/run/current-system/sw/bin/nixos-version"
LSBLK = "@lsblk@"
IP = "@ip@"
ACTIVE_SYSTEM = Path("/run/current-system")
BOOTED_SYSTEM = Path("/run/booted-system")
SYSTEM_PROFILE = Path("/nix/var/nix/profiles/system")
PROC_MOUNTS = Path("/proc/mounts")

UNIT_RE = re.compile(
    r"[A-Za-z0-9@._][A-Za-z0-9@._-]{0,127}\."
    r"(?:service|socket|timer|target|mount|path|scope|slice|swap)"
)
GENERATION_RE = re.compile(r"system-([1-9][0-9]*)-link")
BOOT_ID_RE = re.compile(r"[0-9a-f]{32}")
BOOT_OFFSET_RE = re.compile(r"-\d{1,3}", re.ASCII)

JOURNAL_MAX_LINES = 200
JOURNAL_CAPTURE_MAX_BYTES = 256 * 1024
JOURNAL_MESSAGE_MAX_BYTES = 2 * 1024
JOURNAL_OUTPUT_MAX_BYTES = 32 * 1024
GENERATION_MAX_LIMIT = 50
BOOT_MAX_LIMIT = 50
MOUNTS_MAX_BYTES = 512 * 1024
PROFILE_SCAN_MAX_ENTRIES = 10_000
LSBLK_FIELDS = (
    "name", "path", "type", "size", "fstype", "fsavail", "fsused", "fsuse%",
    "mountpoints", "ro", "rota", "model", "serial", "tran", "state",
    "uuid", "partuuid", "label", "partlabel",
)

_SECRET_KEYS = r"password|passphrase|api[_-]?key|secret|token|authorization|cookie|credential"
_SECRET_KEY_RE = re.compile(
    rf"(?i)\b([\"']?(?:{_SECRET_KEYS})[\"']?\s*[:=]\s*)"
    r"(?:\"(?:\\.|[^\"\\])*(?:\"|$)|'(?:\\.|[^'\\])*(?:'|$)|[^\s,;]+)"
)
_HEADER_RE = re.compile(r"(?im)\b((?:authorization|(?:set-)?cookie)\s*:\s*)[^\r\n]+")
_BEARER_RE = re.compile(r"(?i)\bBearer\s+[A-Za-z0-9._~+/=-]+")
_URL_QUERY_RE = re.compile(rf"(?i)([?&](?:{_SECRET_KEYS})=)[^&\s]+")
_PRIVATE_KEY_RE = re.compile(
    r"-----BEGIN [A-Z ]*PRIVATE KEY-----.*?(?:-----END [A-Z ]*PRIVATE KEY-----|\Z)",
    re.DOTALL,
)

Scope: TypeAlias = Literal["system", "user"]
JsonObject: TypeAlias = dict[str, object]
UnitProperties: TypeAlias = dict[str, str | int | None]
T = TypeVar("T")


class InvalidInput(ValueError):
    """An input is outside the fixed diagnostic-tool schema."""


class Group(TypedDict, Generic[T]):
    status: Literal["ok", "partial", "unavailable"]
    source: str
    data: T | None
    reason: str | None
    truncated: bool


class Subject(TypedDict):
    kind: str
    scope: NotRequired[Scope]
    uid: NotRequired[int]
    requested_unit: NotRequired[str]
    canonical_id: NotRequired[str | None]
    boot_selector: NotRequired[str]


class Observer(TypedDict):
    hostname: str
    pid: int
    uid: int
    euid: int


class Observation(TypedDict):
    started_at: str
    finished_at: str
    duration_ms: int
    observer: Observer
    subject: Subject


class Result(TypedDict):
    observation: Observation


class FailedUnit(TypedDict):
    unit: str
    load: str
    active: str
    sub: str
    description: str


class SystemLink(TypedDict):
    link_target: str
    path: str | None


class ProfileSelection(SystemLink):
    generation: int | None


class SystemStatus(Result):
    kernel: Group[str]
    active_nixos_version: Group[str]
    systemd: Group[str]
    failed_units: Group[list[FailedUnit]]
    active: Group[SystemLink]
    booted: Group[SystemLink]
    system_profile_selection: Group[ProfileSelection]


class UnitStatus(Result):
    unit: Group[UnitProperties]


class JournalEntry(TypedDict):
    timestamp: str
    boot_id: str | None
    priority: int | None
    identifier: str | None
    pid: int | None
    unit: str | None
    message: str | None
    message_truncated: bool
    identifier_truncated: bool
    redactions: int


class JournalData(TypedDict):
    entries: list[JournalEntry]
    requested: int
    returned: int
    parsed: int
    omitted_by_output_limit: int
    parse_errors: int
    redactions: int
    truncated_messages: int
    unavailable_messages: int
    entries_total_byte_limit: int
    sensitive_hint: bool


class JournalResult(Result):
    journal: Group[JournalData]


class GenerationEntry(TypedDict):
    generation: int
    path: str
    modified_at: str
    system_profile_selected: bool | None


class GenerationResult(Result):
    system_profile_selection: Group[ProfileSelection]
    generations: Group[list[GenerationEntry]]


class BootEntry(TypedDict):
    index: int
    boot_id: str
    first_entry: str | None
    last_entry: str | None


class BootResult(Result):
    boots: Group[list[BootEntry]]


class DiskStatusResult(Result):
    devices: Group[list[JsonObject]]
    mounts: Group[list[JsonObject]]


class NetworkStatusResult(Result):
    interfaces: Group[list[JsonObject]]
    ipv4_main_routes: Group[list[JsonObject]]


class Sampling:
    def __init__(self, subject: Subject):
        self.subject = subject
        self.started_at = dt.datetime.now(dt.UTC).isoformat(timespec="milliseconds")
        self.start = time.monotonic()

    def finish(self) -> Observation:
        return {
            "started_at": self.started_at,
            "finished_at": dt.datetime.now(dt.UTC).isoformat(timespec="milliseconds"),
            "duration_ms": round((time.monotonic() - self.start) * 1000),
            "observer": {
                "hostname": socket.gethostname(),
                "pid": os.getpid(),
                "uid": os.getuid(),
                "euid": os.geteuid(),
            },
            "subject": self.subject,
        }


def _group(
    source: str, data: T | None = None, reason: str | None = None, *, truncated: bool = False
) -> Group[T]:
    return {
        "status": "unavailable" if data is None else "partial" if reason else "ok",
        "source": source,
        "data": data,
        "reason": reason,
        "truncated": truncated,
    }


def _capture_failure(source: str, result: Capture) -> Group[T]:
    return _group(source, reason=result.failure(), truncated=result.truncated)


def validate_unit(unit: object) -> str:
    if unit == "-.mount":
        return "-.mount"
    if not isinstance(unit, str) or not UNIT_RE.fullmatch(unit) or ".." in unit:
        raise InvalidInput("unit must be an exact systemd unit name with an allowed suffix")
    return unit


def validate_scope(scope: object) -> Scope:
    if scope != "system" and scope != "user":
        raise InvalidInput("scope must be system or user")
    return cast(Scope, scope)


def validate_limit(limit: object, maximum: int, default: int) -> int:
    if limit is None:
        return default
    if isinstance(limit, bool) or not isinstance(limit, int) or not 1 <= limit <= maximum:
        raise InvalidInput(f"limit must be an integer between 1 and {maximum}")
    return limit


def validate_priority(priority: object) -> int:
    if isinstance(priority, bool) or not isinstance(priority, int) or not 0 <= priority <= 7:
        raise InvalidInput("priority must be an integer between 0 and 7")
    return priority


def validate_boot(boot: object) -> str:
    if boot is None or boot == "current":
        return "current"
    if isinstance(boot, str) and (BOOT_ID_RE.fullmatch(boot) or BOOT_OFFSET_RE.fullmatch(boot)):
        return boot
    raise InvalidInput("boot must be 'current', a negative offset like '-1', or a 32-character boot ID")


def redact_text(text: str) -> tuple[str, int]:
    count = 0
    for pattern, replacement in (
        (_PRIVATE_KEY_RE, "[REDACTED]"),
        (_HEADER_RE, r"\1[REDACTED]"),
        (_BEARER_RE, "[REDACTED]"),
        (_URL_QUERY_RE, r"\1[REDACTED]"),
        (_SECRET_KEY_RE, r"\1[REDACTED]"),
    ):
        text, matched = pattern.subn(replacement, text)
        count += matched
    return text, count


def _truncate_bytes(text: str, limit: int) -> tuple[str, bool]:
    encoded = text.encode("utf-8", errors="replace")
    if len(encoded) <= limit:
        return encoded.decode("utf-8"), False
    marker = "[truncated]"
    return encoded[: limit - len(marker)].decode("utf-8", errors="ignore") + marker, True


def _optional_integer(value: object) -> int | None:
    if isinstance(value, bool) or not isinstance(value, (str, int)):
        return None
    try:
        return int(value)
    except ValueError:
        return None


def _optional_text(value: object) -> str | None:
    return value if isinstance(value, str) else None


def _micros_to_iso(value: object) -> str | None:
    micros = _optional_integer(value)
    if micros is None:
        return None
    try:
        timestamp = dt.datetime.fromtimestamp(micros / 1_000_000, tz=dt.UTC)
        return timestamp.isoformat(timespec="milliseconds")
    except (ValueError, OverflowError, OSError):
        return None


def _parse_json(raw: bytes) -> object:
    try:
        return json.loads(raw)
    except (ValueError, RecursionError):
        return None


def _command_json(source: str, command: list[str], kind: type[T]) -> Group[T]:
    result = run(command)
    if result.reason or result.returncode != 0:
        return _capture_failure(source, result)
    decoded = _parse_json(result.stdout)
    if not isinstance(decoded, kind):
        return _group(source, reason="invalid-output")
    return _group(source, decoded, result.diagnostic)


def _command_text(source: str, command: list[str], *, timeout: float = 10.0) -> Group[str]:
    result = run(command, timeout=timeout)
    if result.reason or result.returncode != 0:
        return _capture_failure(source, result)
    value = result.stdout.decode("utf-8", errors="replace").strip()
    return _group(source, value, result.diagnostic) if value else _group(source, reason="invalid-output")


def _read_system_link(link: Path) -> Group[SystemLink]:
    source = str(link)
    try:
        target = os.readlink(link)
    except OSError as error:
        return _group(source, reason=os_error(error))
    try:
        resolved = os.path.realpath(link.parent / target, strict=True)
    except OSError as error:
        reason = "target-not-found" if isinstance(error, FileNotFoundError) else os_error(error)
        return _group(source, {"link_target": target, "path": None}, reason)
    return _group(source, {"link_target": target, "path": resolved})


def _profile_selection() -> Group[ProfileSelection]:
    link = _read_system_link(SYSTEM_PROFILE)
    value = link["data"]
    if value is None:
        return _group(link["source"], reason=link["reason"])
    target = SYSTEM_PROFILE.parent / value["link_target"]
    match = GENERATION_RE.fullmatch(target.name) if target.parent == SYSTEM_PROFILE.parent else None
    selection: ProfileSelection = {**value, "generation": int(match[1]) if match else None}
    reason = link["reason"] or (None if match else "unrecognized-generation-link")
    return _group(link["source"], selection, reason)


def _manager_state() -> Group[str]:
    source = f"{SYSTEMCTL} --system is-system-running"
    result = run([SYSTEMCTL, "--system", "is-system-running"])
    if result.reason or result.diagnostic or result.returncode not in (0, 1):
        return _capture_failure(source, result)
    state = result.stdout.decode("utf-8", errors="replace").strip()
    if state not in {
        "initializing", "starting", "running", "degraded", "maintenance", "stopping", "offline",
    }:
        return _group(source, reason="unknown-manager-state")
    return _group(source, state)


def _failed_units() -> Group[list[FailedUnit]]:
    source = f"{SYSTEMCTL} --system list-units --failed"
    result = run([
        SYSTEMCTL, "--system", "list-units", "--failed", "--full", "--no-legend", "--plain", "--no-pager",
    ])
    if result.reason or result.returncode != 0:
        return _capture_failure(source, result)
    units: list[FailedUnit] = []
    for line in result.stdout.decode("utf-8", errors="replace").splitlines():
        if not line.strip():
            continue
        fields = line.split(None, 4)
        if len(fields) < 4:
            return _group(source, reason="invalid-output")
        units.append({
            "unit": fields[0], "load": fields[1], "active": fields[2], "sub": fields[3],
            "description": fields[4] if len(fields) == 5 else "",
        })
    if not units and result.diagnostic:
        return _capture_failure(source, result)
    return _group(source, units, result.diagnostic)


def system_status() -> SystemStatus:
    sampling = Sampling({"kind": "local-nixos-system"})
    return {
        "kernel": _group("uname release", platform.release()),
        "active_nixos_version": _command_text(NIXOS_VERSION, [NIXOS_VERSION], timeout=5),
        "systemd": _manager_state(),
        "failed_units": _failed_units(),
        "active": _read_system_link(ACTIVE_SYSTEM),
        "booted": _read_system_link(BOOTED_SYSTEM),
        "system_profile_selection": _profile_selection(),
        "observation": sampling.finish(),
    }


PROPERTY_NAMES = {
    "Id": "id",
    "Description": "description",
    "LoadState": "load_state",
    "ActiveState": "active_state",
    "SubState": "sub_state",
    "UnitFileState": "unit_file_state",
    "Result": "result",
    "ExecMainCode": "exec_main_code",
    "ExecMainStatus": "exec_main_status",
    "ExecMainPID": "exec_main_pid",
    "ExecMainStartTimestamp": "exec_main_start_timestamp",
    "ExecMainExitTimestamp": "exec_main_exit_timestamp",
    "ActiveEnterTimestamp": "active_enter_timestamp",
    "InactiveEnterTimestamp": "inactive_enter_timestamp",
    "NRestarts": "n_restarts",
    "InvocationID": "invocation_id",
}

NUMERIC_PROPERTIES = {"ExecMainCode", "ExecMainStatus", "ExecMainPID", "NRestarts"}
IDENTITY_PROPERTIES = ("Id", "LoadState", "ActiveState")


def _unit_subject(unit: str, scope: Scope) -> Subject:
    subject: Subject = {
        "kind": "systemd-unit", "scope": scope, "requested_unit": unit, "canonical_id": None,
    }
    if scope == "user":
        subject["uid"] = os.getuid()
    return subject


def _query_unit(subject: Subject, properties: tuple[str, ...]) -> Group[UnitProperties]:
    scope = subject["scope"]
    unit = subject["requested_unit"]
    source = f"{SYSTEMCTL} --{scope} show"
    if scope == "user" and os.getuid() != os.geteuid():
        return _group(source, reason="uid-mismatch")
    result = run(
        [
            SYSTEMCTL, f"--{scope}", "show", "--no-pager",
            "--property=" + ",".join(properties), "--", unit,
        ],
        user_manager=scope == "user",
    )
    if (
        result.reason or result.returncode != 0
        or result.diagnostic in ("permission-denied", "bus-unavailable")
    ):
        return _capture_failure(source, result)
    values: dict[str, str] = {}
    for line in result.stdout.decode("utf-8", errors="replace").split("\n"):
        key, sep, value = line.partition("=")
        if sep and key in properties:
            values[key] = value
    canonical_id = values.get("Id")
    load_state = values.get("LoadState")
    if not canonical_id or not load_state:
        return _group(source, reason="invalid-output")
    if load_state == "not-found" and values.get("ActiveState") == "inactive":
        return _group(source, reason="unit-not-found")
    subject["canonical_id"] = canonical_id
    if canonical_id != unit:
        return _group(source, reason="alias-not-allowed")
    output: UnitProperties = {}
    for prop in properties:
        value = values.get(prop) or None
        output[PROPERTY_NAMES[prop]] = _optional_integer(value) if prop in NUMERIC_PROPERTIES else value
    reason = result.diagnostic
    if "ActiveState" in properties and not values.get("ActiveState"):
        reason = reason or "missing-unit-state"
    return _group(source, output, reason)


def unit_status(unit: str, scope: Scope) -> UnitStatus:
    subject = _unit_subject(validate_unit(unit), validate_scope(scope))
    sampling = Sampling(subject)
    group = _query_unit(subject, tuple(PROPERTY_NAMES))
    return {"observation": sampling.finish(), "unit": group}


def _journal_entry(raw: bytes, filters: dict[str, str], unit_field: str | None) -> JournalEntry | None:
    decoded = _parse_json(raw)
    if not isinstance(decoded, dict) or any(decoded.get(k) != v for k, v in filters.items()):
        return None
    timestamp = _micros_to_iso(decoded.get("__REALTIME_TIMESTAMP"))
    if timestamp is None:
        return None

    message, identifier = None, None
    truncated_message = truncated_identifier = False
    redactions = 0
    if isinstance(text := decoded.get("MESSAGE"), str):
        redacted, count = redact_text(text)
        message, truncated_message = _truncate_bytes(redacted, JOURNAL_MESSAGE_MAX_BYTES)
        redactions += count
    for key in ("SYSLOG_IDENTIFIER", "_COMM"):
        if isinstance(text := decoded.get(key), str):
            redacted, count = redact_text(text)
            identifier, truncated_identifier = _truncate_bytes(redacted, 256)
            redactions += count
            break

    boot_id = _optional_text(decoded.get("_BOOT_ID"))
    return {
        "timestamp": timestamp,
        "boot_id": boot_id if boot_id and BOOT_ID_RE.fullmatch(boot_id) else None,
        "priority": _optional_integer(decoded.get("PRIORITY")),
        "identifier": identifier,
        "pid": _optional_integer(decoded.get("_PID")),
        "unit": filters.get(unit_field) if unit_field else None,
        "message": message,
        "message_truncated": truncated_message,
        "identifier_truncated": truncated_identifier,
        "redactions": redactions,
    }


def _complete_lines(raw: bytes, interrupted: bool) -> list[bytes]:
    lines = raw.split(b"\n")
    if interrupted or not lines[-1]:
        lines.pop()
    return lines


def _journal_result(
    source: str, result: Capture, lines: int, filters: dict[str, str], unit_field: str | None,
) -> Group[JournalData]:
    selected: list[JournalEntry] = []
    used = 2
    omitted = parse_errors = 0
    for raw in _complete_lines(result.stdout, result.truncated or result.returncode != 0):
        entry = _journal_entry(raw, filters, unit_field)
        if entry is None:
            parse_errors += 1
            continue
        size = len(json.dumps(entry, ensure_ascii=True)) + bool(selected) * 2
        if used + size > JOURNAL_OUTPUT_MAX_BYTES:
            omitted += 1
            continue
        selected.append(entry)
        used += size
    selected.reverse()
    truncated_messages = sum(e["message_truncated"] for e in selected)
    truncated = (
        result.truncated or bool(omitted or truncated_messages)
        or any(e["identifier_truncated"] for e in selected)
    )
    unavailable = sum(e["message"] is None for e in selected)
    reason = result.reason or result.diagnostic
    if result.returncode != 0:
        reason = reason or "command-failed"
    if reason is None:
        if parse_errors:
            reason = "invalid-records"
        elif truncated:
            reason = "output-limit"
        elif unavailable:
            reason = "message-unavailable"
    if reason and not selected:
        return _group(source, reason=reason, truncated=truncated)
    data: JournalData = {
        "entries": selected,
        "requested": lines,
        "returned": len(selected),
        "parsed": len(selected) + omitted,
        "omitted_by_output_limit": omitted,
        "parse_errors": parse_errors,
        "redactions": sum(e["redactions"] for e in selected),
        "truncated_messages": truncated_messages,
        "unavailable_messages": unavailable,
        "entries_total_byte_limit": JOURNAL_OUTPUT_MAX_BYTES,
        "sensitive_hint": True,
    }
    return _group(source, data, reason, truncated=truncated)


def _journal(
    source: str, scope: Scope, lines: int, priority: int, boot: str,
    filters: dict[str, str], *, unit_field: str | None = None, kernel: bool = False,
) -> Group[JournalData]:
    fields = ("MESSAGE", "PRIORITY", "SYSLOG_IDENTIFIER", "_COMM", "_PID", "_BOOT_ID", *filters)
    result = run(
        [
            JOURNALCTL, f"--{scope}", "--boot" if boot == "current" else f"--boot={boot}",
            *(["--dmesg"] if kernel else []), f"--lines={lines}", f"--priority={priority}",
            "--no-pager", "--output=json", "--all", "--reverse", "--output-fields=" + ",".join(fields),
            "--", *(f"{key}={value}" for key, value in filters.items()),
        ],
        stdout_limit=JOURNAL_CAPTURE_MAX_BYTES,
    )
    return _journal_result(source, result, lines, filters, unit_field)


def unit_journal(
    unit: str, scope: Scope, lines: int = 80, priority: int = 7, boot: str = "current",
) -> JournalResult:
    subject = _unit_subject(validate_unit(unit), validate_scope(scope))
    lines = validate_limit(lines, JOURNAL_MAX_LINES, 80)
    priority = validate_priority(priority)
    boot = validate_boot(boot)
    subject["boot_selector"] = boot
    sampling = Sampling(subject)
    identity = _query_unit(subject, IDENTITY_PROPERTIES)
    unit_field = "_SYSTEMD_USER_UNIT" if scope == "user" else "_SYSTEMD_UNIT"
    filters = {unit_field: unit}
    if scope == "user":
        filters["_UID"] = str(subject["uid"])
    if identity["status"] != "ok":
        journal = _group(identity["source"], reason=identity["reason"], truncated=identity["truncated"])
    else:
        matches = " ".join(f"{key}={value}" for key, value in filters.items())
        source = f"{identity['source']}; {JOURNALCTL} --{scope} {matches}"
        journal = _journal(source, scope, lines, priority, boot, filters, unit_field=unit_field)
    return {"observation": sampling.finish(), "journal": journal}


def kernel_log(lines: int = 80, priority: int = 7, boot: str = "current") -> JournalResult:
    lines = validate_limit(lines, JOURNAL_MAX_LINES, 80)
    priority = validate_priority(priority)
    boot = validate_boot(boot)
    sampling = Sampling({"kind": "kernel-journal", "scope": "system", "boot_selector": boot})
    source = f"{JOURNALCTL} --system --dmesg"
    journal = _journal(source, "system", lines, priority, boot, {}, kernel=True)
    return {"observation": sampling.finish(), "journal": journal}


def _boots(limit: int) -> Group[list[BootEntry]]:
    source = f"{JOURNALCTL} --system --list-boots"
    group = _command_json(
        source, [JOURNALCTL, "--system", "--list-boots", "--output=json", "--no-pager"], list,
    )
    if (records := group["data"]) is None:
        return _group(source, reason=group["reason"], truncated=group["truncated"])
    boots: list[BootEntry] = []
    for item in records:
        if not isinstance(item, dict):
            continue
        index = _optional_integer(item.get("index"))
        boot_id = _optional_text(item.get("boot_id"))
        if index is None or boot_id is None or not BOOT_ID_RE.fullmatch(boot_id):
            continue
        boots.append({
            "index": index, "boot_id": boot_id,
            "first_entry": _micros_to_iso(item.get("first_entry")),
            "last_entry": _micros_to_iso(item.get("last_entry")),
        })
    boots.sort(key=lambda item: item["index"], reverse=True)
    reason = group["reason"] or ("invalid-records" if len(boots) != len(records) else None)
    return _group(source, boots[:limit] if boots or not reason else None, reason)


def boot_list(limit: int = 20) -> BootResult:
    limit = validate_limit(limit, BOOT_MAX_LIMIT, 20)
    sampling = Sampling({"kind": "boot-history", "scope": "system"})
    boots = _boots(limit)
    return {"observation": sampling.finish(), "boots": boots}


def _devices() -> Group[list[JsonObject]]:
    source = f"{LSBLK} --json"
    group = _command_json(source, [LSBLK, "--json", "-o", ",".join(LSBLK_FIELDS)], dict)
    if (root := group["data"]) is None:
        return _group(source, reason=group["reason"], truncated=group["truncated"])
    pending = root.get("blockdevices")
    if not isinstance(pending, list):
        return _group(source, reason="invalid-output")
    devices: list[JsonObject] = []
    queue = list(reversed(pending))
    reason = group["reason"]
    while queue:
        item = queue.pop()
        if not isinstance(item, dict):
            reason = reason or "invalid-records"
            continue
        devices.append({key: item[key] for key in LSBLK_FIELDS if key in item})
        children = item.get("children", [])
        if isinstance(children, list):
            queue.extend(reversed(children))
        else:
            reason = reason or "invalid-records"
    return _group(source, devices if devices or not reason else None, reason)


def _mounts() -> Group[list[JsonObject]]:
    source = str(PROC_MOUNTS)
    try:
        with PROC_MOUNTS.open("rb") as stream:
            raw = stream.read(MOUNTS_MAX_BYTES + 1)
    except OSError as error:
        return _group(source, reason=os_error(error))
    truncated = len(raw) > MOUNTS_MAX_BYTES
    reason = "file-limit" if truncated else None
    mounts: list[JsonObject] = []
    for line in _complete_lines(raw[:MOUNTS_MAX_BYTES], truncated):
        fields = line.decode("utf-8", errors="replace").split()
        if len(fields) != 6:
            reason = reason or "invalid-records"
            continue
        options, _ = redact_text(fields[3])
        mounts.append({
            "device": fields[0], "mountpoint": fields[1], "fstype": fields[2], "options": options,
        })
    return _group(source, mounts if mounts or not reason else None, reason, truncated=truncated)


def disk_status() -> DiskStatusResult:
    sampling = Sampling({"kind": "observer-visible-block-devices-and-mounts"})
    devices = _devices()
    mounts = _mounts()
    return {"observation": sampling.finish(), "devices": devices, "mounts": mounts}


def _network_records(
    args: list[str], keys: tuple[str, ...], *, with_addresses: bool = False,
) -> Group[list[JsonObject]]:
    source = " ".join([IP, *args])
    group = _command_json(source, [IP, *args], list)
    if (records := group["data"]) is None:
        return _group(source, reason=group["reason"], truncated=group["truncated"])
    output: list[JsonObject] = []
    reason = group["reason"]
    for item in records:
        if not isinstance(item, dict):
            reason = reason or "invalid-records"
            continue
        entry: JsonObject = {key: item[key] for key in keys if key in item}
        if with_addresses:
            addresses: list[JsonObject] = []
            raw = item.get("addr_info")
            if not isinstance(raw, list):
                reason = reason or "invalid-records"
                entry["addresses"] = None
            else:
                for addr in raw:
                    if not isinstance(addr, dict):
                        reason = reason or "invalid-records"
                        continue
                    address_fields = ("family", "local", "prefixlen", "scope", "dynamic")
                    addresses.append({key: addr[key] for key in address_fields if key in addr})
                entry["addresses"] = addresses
        output.append(entry)
    return _group(source, output if output or not reason else None, reason)


def network_status() -> NetworkStatusResult:
    sampling = Sampling({"kind": "observer-network-namespace"})
    interfaces = _network_records(
        ["--json", "addr", "show"],
        ("ifindex", "ifname", "operstate", "flags", "mtu", "address", "master"),
        with_addresses=True,
    )
    routes = _network_records(
        ["--json", "-4", "route", "show", "table", "main"],
        ("dst", "gateway", "dev", "protocol", "metric", "scope"),
    )
    return {"observation": sampling.finish(), "interfaces": interfaces, "ipv4_main_routes": routes}


def _generations(limit: int, selected: int | None) -> Group[list[GenerationEntry]]:
    source = str(SYSTEM_PROFILE.parent / "system-<generation>-link")
    generations: list[GenerationEntry] = []
    links: list[tuple[int, Path]] = []
    reason = None
    truncated = False
    try:
        with os.scandir(SYSTEM_PROFILE.parent) as entries:
            for index, entry in enumerate(entries):
                if index >= PROFILE_SCAN_MAX_ENTRIES:
                    reason = "scan-limit"
                    truncated = True
                    break
                if match := GENERATION_RE.fullmatch(entry.name):
                    links.append((int(match[1]), Path(entry.path)))
    except OSError as error:
        reason = os_error(error)
    for generation, link in sorted(links, reverse=True)[:limit]:
        try:
            stamp = link.lstat().st_mtime
        except OSError as error:
            reason = reason or os_error(error)
            continue
        target = _read_system_link(link)
        if (data := target["data"]) is None or (resolved := data["path"]) is None:
            reason = reason or target["reason"]
            continue
        modified_at = dt.datetime.fromtimestamp(stamp, tz=dt.UTC).isoformat(timespec="milliseconds")
        generations.append({
            "generation": generation, "path": resolved, "modified_at": modified_at,
            "system_profile_selected": generation == selected if selected is not None else None,
        })
    return _group(source, generations if generations or not reason else None, reason, truncated=truncated)


def nixos_generations(limit: int = 20) -> GenerationResult:
    limit = validate_limit(limit, GENERATION_MAX_LIMIT, 20)
    sampling = Sampling({"kind": "nixos-system-profile"})
    selection = _profile_selection()
    selected = selection["data"]
    generations = _generations(limit, selected["generation"] if selected else None)
    return {"observation": sampling.finish(), "system_profile_selection": selection, "generations": generations}
