import base64
import binascii
import json
import re
import uuid

from transaction import Refusal


def unique(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise Refusal("duplicate JSON key")
        result[key] = value
    return result


def invalid_constant(_):
    raise Refusal("nonstandard JSON value")


def json_load(data):
    return json.loads(data.decode("utf-8"), object_pairs_hook=unique, parse_constant=invalid_constant)


def valid_key(value, *, url=False):
    if not isinstance(value, str):
        return False
    try:
        if url:
            return bool(re.fullmatch(r"[a-zA-Z0-9_-]{43}", value)) and len(base64.urlsafe_b64decode(value + "=")) == 32
        return bool(re.fullmatch(r"[a-zA-Z0-9+/]{43}=", value)) and len(base64.b64decode(value, validate=True)) == 32
    except (ValueError, binascii.Error):
        return False


def uuid_value(value):
    try:
        return isinstance(value, str) and str(uuid.UUID(value)) == value.lower()
    except ValueError:
        return False


def local_value(kind, value):
    checks = {
        "wg-key": valid_key,
        "reality-key": lambda key: valid_key(key, url=True),
        "uuid": uuid_value,
        "short-id": lambda s: isinstance(s, str) and re.fullmatch(r"[0-9a-fA-F]{16}", s),
        "string": lambda s: isinstance(s, str) and 0 < len(s) <= 1024 and s.isprintable(),
        "optional-string": lambda s: isinstance(s, str) and (s == "" or (len(s) <= 1024 and s.isprintable())),
    }
    if kind not in checks or not checks[kind](value):
        raise Refusal("invalid value in a target-local slot")
    return value


def json_merge(shape, current):
    if isinstance(shape, dict) and set(shape) == {"$local"}:
        return local_value(shape["$local"], current)
    if type(shape) is not type(current):
        raise Refusal("unexpected Xray JSON type")
    if isinstance(shape, dict):
        if set(shape) != set(current):
            raise Refusal("unexpected Xray JSON keys")
        return {key: json_merge(value, current[key]) for key, value in shape.items()}
    if isinstance(shape, list):
        if len(shape) != len(current):
            raise Refusal("unexpected Xray JSON list length")
        return [json_merge(wanted, found) for wanted, found in zip(shape, current)]
    return shape


def render_xray(template, data):
    current = json_load(data)
    desired = json_merge(template, current)
    return data if current == desired else (json.dumps(desired, indent=2) + "\n").encode()


def render_wg(template, data):
    recognized = set()
    sections = set()
    section = None
    output = []
    for line in data.decode("ascii").splitlines(keepends=True):
        stripped = line.partition("#")[0].strip()
        if not stripped:
            output.append(line)
            continue
        if match := re.fullmatch(r"\[([a-zA-Z]+)\]", stripped):
            section = match[1]
            if section not in template or section in sections:
                raise Refusal("unexpected WireGuard section")
            sections.add(section)
            output.append(line)
            continue
        match = re.fullmatch(r"([ \t]*)([A-Za-z]+)([ \t]*=[ \t]*)([^#\r\n]*?)([ \t]*(?:#[^\r\n]*)?)(\r?\n)?", line)
        if not match:
            raise Refusal("unsupported WireGuard directive")
        leading, field, equals, value, suffix, ending = match.groups()
        identifier = (section, field)
        if section not in template or field not in template[section] or identifier in recognized or not value.strip():
            raise Refusal("unexpected WireGuard field")
        recognized.add(identifier)
        desired = template[section][field]
        if isinstance(desired, dict):
            desired = local_value(desired["$local"], value)
        output.append(leading + field + equals + str(desired) + suffix + (ending or ""))
    if recognized != {(section, field) for section, fields in template.items() for field in fields}:
        raise Refusal("incomplete WireGuard config")
    return "".join(output).encode("ascii")


def render_nodewd(template, data):
    seen = set()
    output = []
    for line in data.decode("utf-8").splitlines(keepends=True):
        if not line.strip() or line.lstrip().startswith("#"):
            output.append(line)
            continue
        match = re.fullmatch(r"([ \t]*([a-z_]+)[ \t]*=[ \t]*)([^\r\n]*?)([ \t]*)(\r?\n)?", line)
        if not match or match[2] not in template or match[2] in seen:
            raise Refusal("unexpected nodewd setting")
        leading, key, raw, trailing, ending = match.groups()
        seen.add(key)
        value = raw.strip('"')
        desired = template[key]
        if isinstance(desired, dict):
            local_value(desired["$local"], value)
            output.append(line)
        else:
            found = int(value) if isinstance(desired, int) else value
            output.append(line if found == desired else leading + str(desired) + trailing + (ending or ""))
    if seen != set(template):
        raise Refusal("incomplete nodewd config")
    return "".join(output).encode("utf-8")
