import contextlib
import fcntl
import hashlib
import json
import os
import re
import stat
import tempfile
from dataclasses import dataclass
from pathlib import Path, PurePosixPath


class Refusal(Exception):
    pass


@dataclass(frozen=True)
class File:
    data: bytes
    mode: int
    uid: int
    gid: int

    def with_data(self, data):
        return File(data, self.mode, self.uid, self.gid)

    def digest(self):
        return hashlib.sha256(self.data).hexdigest()


class Files:
    def __init__(self, root=Path("/"), owner=0):
        self.root = root
        self.owner = owner

    def directory(self, name, private=False):
        path = self.root
        for part in PurePosixPath(name).parts[1:]:
            path = path / part
            meta = path.lstat()
            if not stat.S_ISDIR(meta.st_mode) or meta.st_uid != self.owner or meta.st_mode & 0o022:
                raise Refusal(f"untrusted directory: {name}")
        if private and path.lstat().st_mode & 0o077:
            raise Refusal(f"not a private directory: {name}")
        return path

    def path(self, name):
        path = PurePosixPath(name)
        if not name.startswith("/") or ".." in path.parts or not path.name:
            raise Refusal("invalid managed path")
        return self.directory(str(path.parent)) / path.name

    def read(self, name):
        path = self.path(name)
        with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as source:
            meta = os.fstat(source.fileno())
            mode = stat.S_IMODE(meta.st_mode)
            if (
                not stat.S_ISREG(meta.st_mode)
                or meta.st_nlink != 1
                or meta.st_uid != self.owner
                or mode & 0o7022
                or os.listxattr(source.fileno())
            ):
                raise Refusal(f"unsupported file or metadata: {name}")
            data = source.read(2 * 1024 * 1024 + 1)
            if len(data) > 2 * 1024 * 1024:
                raise Refusal(f"managed file too large: {name}")
            return File(data, mode, meta.st_uid, meta.st_gid)

    def replace(self, name, before, after):
        path = self.path(name)
        fd, temp = tempfile.mkstemp(dir=path.parent, prefix=".dotnix-dmit-")
        try:
            with os.fdopen(fd, "wb") as output:
                output.write(after.data)
                os.fchown(output.fileno(), after.uid, after.gid)
                os.fchmod(output.fileno(), after.mode)
                output.flush()
                os.fsync(output.fileno())
            if self.read(name) != before:
                raise Refusal(f"concurrent edit: {name}")
            os.replace(temp, path)
            sync_dir(path.parent)
        finally:
            Path(temp).unlink(missing_ok=True)


def sync_dir(path):
    fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def write_private(path, data):
    with os.fdopen(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600), "wb") as output:
        output.write(data)
        output.flush()
        os.fsync(output.fileno())


class Journal:
    state = "/var/lib/dotnix-dmit"
    lock = "/run/dotnix-dmit.lock"
    backup_pattern = r"before-[a-zA-Z0-9_]{8}"

    def __init__(self, files, targets):
        self.files = files
        self.targets = set(targets)

    @contextlib.contextmanager
    def locked(self, write=False):
        lock = self.files.path(self.lock)
        try:
            fd = os.open(lock, os.O_NOFOLLOW | os.O_NONBLOCK | (os.O_RDWR | os.O_CREAT if write else os.O_RDONLY), 0o600)
        except FileNotFoundError:
            if write:
                raise
            yield
            return
        try:
            meta = os.fstat(fd)
            if not stat.S_ISREG(meta.st_mode) or meta.st_uid != self.files.owner or meta.st_mode & 0o077 or meta.st_nlink != 1:
                raise Refusal("invalid lock file")
            fcntl.flock(fd, (fcntl.LOCK_EX if write else fcntl.LOCK_SH) | fcntl.LOCK_NB)
            yield
        finally:
            os.close(fd)

    def current(self):
        try:
            name = self.files.read(self.state + "/pending").data.decode("ascii")
        except FileNotFoundError:
            return None
        if not re.fullmatch(self.backup_pattern, name):
            raise Refusal("invalid pending transaction")
        return name

    def create_marker(self, filename, contents):
        marker = self.files.directory(self.state, private=True) / filename
        if marker.exists():
            raise Refusal(f"state marker already exists: {filename}")
        fd, temp = tempfile.mkstemp(dir=marker.parent, prefix=".marker-")
        try:
            with os.fdopen(fd, "wb") as output:
                output.write(contents.encode("ascii"))
                output.flush()
                os.fsync(output.fileno())
            os.replace(temp, marker)
            sync_dir(marker.parent)
        finally:
            Path(temp).unlink(missing_ok=True)

    def set_pending(self, name):
        self.create_marker("pending", name)

    def adopted(self):
        try:
            self.files.directory(self.state, private=True)
            marker = self.files.read(self.state + "/initial-release")
        except FileNotFoundError:
            return False
        if marker.mode != 0o600 or not re.fullmatch(rb"[0-9a-f]{64}\n", marker.data):
            raise Refusal("invalid initial adoption record")
        return True

    def clear_pending(self):
        marker = self.files.directory(self.state, private=True) / "pending"
        marker.unlink()
        sync_dir(marker.parent)

    def private_state(self):
        state = self.files.path(self.state)
        state.mkdir(mode=0o700, exist_ok=True)
        sync_dir(state.parent)
        return self.files.directory(self.state, private=True)

    def begin(self, changes):
        state = self.private_state()
        backup = Path(tempfile.mkdtemp(dir=state, prefix="before-"))
        manifest = {}
        for index, (name, (old, new)) in enumerate(sorted(changes.items())):
            blob = str(index)
            write_private(backup / blob, old.data)
            manifest[name] = [blob, old.mode, old.uid, old.gid, old.digest(), new.digest()]
        write_private(backup / "manifest.json", json.dumps(manifest).encode("ascii"))
        sync_dir(backup)
        sync_dir(state)
        self.set_pending(backup.name)
        return backup.name

    def restore(self, name, quiescent, finalized):
        if not re.fullmatch(self.backup_pattern, name):
            raise Refusal("invalid backup name")
        pending = self.current()
        if pending and pending != name:
            raise Refusal("another transaction is pending")
        base = self.state + "/" + name
        self.files.directory(self.state, private=True)
        self.files.directory(base, private=True)
        manifest = json.loads(self.files.read(base + "/manifest.json").data)
        if not manifest or not self.targets.issuperset(manifest):
            raise Refusal("backup contains unknown paths")
        changes = {}
        for path, (blob, mode, uid, gid, old_sum, new_sum) in manifest.items():
            if not re.fullmatch(r"\d+", blob):
                raise Refusal("invalid backup blob name")
            old = File(self.files.read(base + "/" + blob).data, mode, uid, gid)
            current = self.files.read(path)
            if old.digest() != old_sum or current.digest() not in {old_sum, new_sum} or current != old.with_data(current.data):
                raise Refusal(f"backup or current file changed unexpectedly: {path}")
            changes[path] = (current, old)
        quiescent()
        if not pending:
            self.set_pending(name)
        for path, (current, old) in changes.items():
            if current != old:
                self.files.replace(path, current, old)
        finalized(changes)
        self.clear_pending()

    def apply(self, changes, quiescent, finalized):
        quiescent()
        backup = self.begin(changes)
        try:
            for path, (old, new) in changes.items():
                self.files.replace(path, old, new)
            finalized(changes)
        except (Exception, KeyboardInterrupt):
            self.restore(backup, quiescent, finalized)
            raise
        self.clear_pending()
        return backup
