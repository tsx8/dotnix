import argparse
import hashlib
import json
import os
import platform
import re
import signal
import subprocess
import sys
from pathlib import Path

from render import json_load, render_nodewd, render_wg, render_xray
from transaction import Files, Journal, Refusal


BUNDLE = Path(__file__).resolve().parent
ENV = {"PATH": "/usr/sbin:/usr/bin:/sbin:/bin", "LC_ALL": "C", "SYSTEMD_COLORS": "0"}
UNIT_FIELDS = (
    "LoadState", "ActiveState", "UnitFileState", "FragmentPath", "DropInPaths", "NeedDaemonReload", "Job",
)


def command(argv, label, *, extra_env=None, input_data=None):
    try:
        stdin = {"stdin": subprocess.DEVNULL} if input_data is None else {"input": input_data}
        result = subprocess.run(
            argv, **stdin, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            env={**ENV, **(extra_env or {})}, cwd="/", timeout=30, check=False,
        )
        if result.returncode:
            raise Refusal(f"{label} failed (exit {result.returncode}); output withheld")
        return result.stdout.decode("utf-8")
    except (OSError, subprocess.SubprocessError, UnicodeDecodeError) as error:
        raise Refusal(f"{label} could not complete; output withheld") from error


def require_console():
    if not sys.stdin.isatty() or not re.fullmatch(r"/dev/(?:console|tty[0-9]+|ttyS[0-9]+|ttyAMA[0-9]+|hvc[0-9]+)", os.ttyname(0)):
        raise Refusal("effective changes and recovery require a provider/local console, not SSH or a pseudo-terminal")


class Deployment:
    def __init__(self, policy, files, run=command, bundle=BUNDLE):
        self.policy = policy
        self.files = files
        self.run = run
        self.bundle = bundle
        self.journal = Journal(files, policy["files"])

    def compose(self):
        candidates = {}
        for path, spec in self.policy["files"].items():
            original = self.files.read(path)
            kind = spec["kind"]
            if (kind == "wg" and original.mode & 0o077) or (kind in {"xray", "nodewd"} and original.mode & 0o007):
                raise Refusal(f"target-local values are not protected: {path}")
            try:
                if kind == "xray":
                    desired = render_xray(spec["template"], original.data)
                elif kind == "wg":
                    desired = render_wg(spec["template"], original.data)
                elif kind == "nodewd":
                    desired = render_nodewd(spec["template"], original.data)
                elif kind == "script":
                    desired = (self.bundle / "nodewd.py").read_bytes()
                    compile(desired, path, "exec")
                elif kind == "unit":
                    desired = spec["text"].encode()
                else:
                    raise Refusal("unknown renderer")
            except (Refusal, ValueError, SyntaxError) as error:
                raise Refusal(f"invalid or unknown layout: {path}") from error
            candidates[path] = (original, original.with_data(desired))
        return candidates

    def unit_state(self, unit):
        fields = [f"--property={name}" for name in UNIT_FIELDS]
        raw = self.run(["/usr/bin/systemctl", "--no-pager", "show", *fields, "--", unit], f"systemd metadata for {unit}")
        return dict(line.split("=", 1) for line in raw.splitlines() if "=" in line)

    def check_units(self, *, offline, restoring=False):
        for unit, expected in self.policy["units"].items():
            state = self.unit_state(unit)
            if not restoring and (
                state.get("LoadState") != "loaded"
                or state.get("UnitFileState") != expected["unitFileState"]
                or state.get("FragmentPath") != expected["fragment"]
                or state.get("DropInPaths", "").split() != expected.get("dropIns", [])
                or state.get("NeedDaemonReload") != "no"
            ):
                raise Refusal(f"unexpected systemd layout or pending reload: {unit}")
            if offline:
                if state.get("ActiveState") != "inactive" or state.get("Job") not in {None, "", "0"}:
                    raise Refusal(f"unit or scheduled job not quiescent: {unit}")
            elif state.get("ActiveState") not in expected["liveStates"]:
                raise Refusal(f"unexpected active state: {unit}")
        if offline:
            alerts = self.run([
                "/usr/bin/systemctl", "list-units", "--plain", "--no-legend",
                "--state=activating,active,deactivating,failed", "node-alert@*.service",
            ], "quiescence of alert instances")
            sockets = self.run(self.listener_args(), "Xray listener")
            devices = self.run(["/usr/bin/wg", "show", "interfaces"], "active WireGuard interfaces")
            if alerts.strip() or sockets.strip() or self.policy["wg"]["interface"] in devices.split():
                raise Refusal("an alert, Xray listener, or WireGuard interface is still active")

    def listener_args(self):
        return ["/usr/bin/ss", "-Hlnpt", "sport", "=", f":{self.policy['xray']['port']}"]

    def check_xray(self, data):
        xray = self.policy["xray"]
        with (self.files.root / xray["binary"].lstrip("/")).open("rb") as binary:
            if hashlib.file_digest(binary, "sha256").hexdigest() != xray["binarySha256"]:
                raise Refusal("unexpected Xray executable checksum; binary not run")
        output = self.run([xray["binary"], "version"], "Xray version")
        if not re.match(r"Xray " + re.escape(xray["version"]) + r"(?:\s|$)", output):
            raise Refusal("unexpected Xray binary version")
        validation = json_load(data)
        validation["log"] = {**validation.get("log", {}), "access": "none", "error": "none"}
        self.run(
            [xray["binary"], "run", "-test", "-format", "json", "-config", "stdin:"],
            "Xray config check", input_data=json.dumps(validation).encode(), extra_env={"XRAY_LOCATION_ASSET": "/proc"},
        )

    def addresses_v4(self, interface):
        raw = self.run(["/usr/sbin/ip", "-j", "address", "show", "dev", interface], f"IPv4 address on {interface}")
        return {
            (entry["local"], entry["prefixlen"])
            for link in json_load(raw.encode()) for entry in link["addr_info"] if entry["family"] == "inet"
        }

    def check_firewall(self):
        firewall = self.policy["firewall"]
        xray_port = self.policy["xray"]["port"]
        wg_port = self.policy["wg"]["port"]
        interface = firewall["interface"]
        local_addresses = self.addresses_v4(interface)
        output = self.run(["/usr/sbin/ufw", "status", "verbose"], "UFW status")
        lines = {" ".join(line.partition("#")[0].split()) for line in output.splitlines()}
        xray = {f"{address} {xray_port}/tcp on {interface} ALLOW IN Anywhere" for address, _ in local_addresses}
        wg = {f"{wg_port}/udp ALLOW IN Anywhere", f"{wg_port}/udp (v6) ALLOW IN Anywhere (v6)"}
        explicit = {line for line in lines if {f"{xray_port}/tcp", f"{wg_port}/udp"} & set(line.split())}
        matched_xray = lines & xray
        if not {"Status: active", firewall["defaults"], *wg} <= lines or len(matched_xray) != 1 or explicit != (matched_xray | wg):
            raise Refusal("unexpected UFW state or ingress rules; UFW was not modified")

    def check_live(self, candidates):
        xray = self.policy["xray"]
        unit = xray["unit"]
        pid = self.run(["/usr/bin/systemctl", "show", "--property=MainPID", "--value", "--", unit], "Xray main PID").strip()
        if not re.fullmatch(r"[1-9][0-9]*", pid):
            raise Refusal("Xray has no running main process")
        proc = self.files.root / "proc" / pid
        if (proc / "cmdline").read_bytes().split(b"\0")[:-1] != [item.encode() for item in xray["argv"]]:
            raise Refusal("unexpected running Xray command line")
        if not (proc / "exe").samefile(self.files.root / xray["binary"].lstrip("/")):
            raise Refusal("running Xray differs from the installed binary")
        sockets = self.run(self.listener_args(), "Xray listener")
        if not re.search(rf"\bpid={pid},", sockets):
            raise Refusal("Xray does not own the expected TCP listener")
        wg = self.policy["wg"]
        interface = wg["interface"]
        port = self.run(["/usr/bin/wg", "show", interface, "listen-port"], "WireGuard listener").strip()
        allowed = self.run(["/usr/bin/wg", "show", interface, "allowed-ips"], "WireGuard peer routes").splitlines()
        live_v4 = {f"{address}/{prefix}" for address, prefix in self.addresses_v4(interface)}
        config = candidates[f"/etc/wireguard/{interface}.conf"][0].data
        peer_key = re.search(rb"(?m)^\s*PublicKey[ \t]*=[ \t]*([^\s#]+)", config)[1].decode("ascii")
        private_key = re.search(rb"(?m)^\s*PrivateKey[ \t]*=[ \t]*([^\s#]+)", config)[1]
        local_key = self.run(["/usr/bin/wg", "pubkey"], "public key of the installed WireGuard config", input_data=private_key + b"\n").strip()
        live_key = self.run(["/usr/bin/wg", "show", interface, "public-key"], "live WireGuard public key").strip()
        if (
            port != str(wg["port"]) or len(allowed) != 1 or allowed[0].split() != [peer_key, wg["peer"]]
            or live_v4 != {wg["address"]} or local_key != live_key
        ):
            raise Refusal("unexpected live WireGuard port, keys, allowed IPs, or address")
        route_output = self.run(["/usr/sbin/ip", "-j", "route", "get", wg["peer"].split("/")[0]], "WireGuard route")
        routes = json_load(route_output.encode())
        if len(routes) != 1 or routes[0].get("dev") != interface or routes[0].get("prefsrc") != wg["address"].split("/")[0]:
            raise Refusal("unexpected kernel route to maco")

    def finalized(self, changes):
        units = [
            name for name, state in self.policy["units"].items()
            if state["fragment"] in changes or changes.keys() & set(state.get("dropIns", []))
        ]
        self.check_units(offline=True, restoring=True)
        if units:
            for unit in units:
                fragment = self.policy["units"][unit]["fragment"]
                instance = unit.split("@", 1)[1].removesuffix(".service") if "@" in unit else None
                options = [f"--instance={instance}"] if instance else []
                self.run(["/usr/bin/systemd-analyze", "verify", "--man=no", *options, fragment], "systemd unit verification")
            self.run(["/usr/bin/systemctl", "daemon-reload"], "systemd daemon-reload")
        self.check_units(offline=True)

    def quiescent(self):
        self.check_units(offline=True, restoring=True)

    def adopt(self, candidates):
        self.journal.private_state()
        for path, (original, desired) in candidates.items():
            if original != desired:
                raise Refusal("online adoption requires an equivalent configuration")
        for path, (original, desired) in candidates.items():
            if self.policy["files"][path]["kind"] in {"xray", "wg", "nodewd"}:
                self.files.replace(path, original, desired)
                print(f"installed {path} (unchanged contents and permissions)")
        if any(self.files.read(path) != desired for path, (_, desired) in candidates.items()):
            raise Refusal("files changed during initial adoption; no adoption record written")
        self.check_units(offline=False)
        self.check_live(candidates)
        names = ("deploy.py", "nodewd.py", "policy.json", "render.py", "transaction.py")
        release = hashlib.sha256(b"".join(hashlib.sha256((self.bundle / name).read_bytes()).digest() for name in names)).hexdigest()
        self.journal.create_marker("initial-release", release + "\n")
        print(f"adopted {release}; no units reloaded or restarted")

    def operate(self, action, *, offline, backup=None, previous=None):
        with self.journal.locked(write=action != "plan"):
            pending = self.journal.current()
            if action == "rollback":
                selected = backup or pending
                if not selected:
                    raise Refusal("no pending backup; specify a backup ID")
                self.journal.restore(selected, self.quiescent, self.finalized)
                print(f"restored {selected}; no services started")
                return
            if pending:
                raise Refusal("unfinished transaction; recover it from the console before proceeding")
            candidates = self.compose()
            for path, (_, desired) in candidates.items():
                if self.policy["files"][path]["kind"] == "xray":
                    self.check_xray(desired.data)
            self.check_units(offline=offline)
            legacy = self.unit_state("mihomo.service")
            if legacy.get("ActiveState") != "inactive" or legacy.get("UnitFileState") != "disabled":
                raise Refusal("legacy mihomo is not inactive and disabled; it was not modified")
            self.check_firewall()
            if not offline:
                self.check_live(candidates)
            changes = {path: (old, new) for path, (old, new) in candidates.items() if old != new}
            for path in candidates:
                print(f"{'change' if path in changes else 'match'} {path}")
            if changes and previous:
                prior = previous.compose()
                if prior.keys() != candidates.keys() or any(
                    old != prior[path][0] or prior[path][0] != prior[path][1]
                    for path, (old, _) in candidates.items()
                ):
                    raise Refusal("installed files differ from the previous bundle; nothing replaced")
            if action == "plan":
                print("read-only plan; no effective changes" if not changes else "read-only plan; changes require console maintenance")
                return
            if not changes:
                if not offline and not self.journal.adopted():
                    self.adopt(candidates)
                else:
                    print("already converged; no files replaced, no units reloaded or restarted")
                return
            if not offline or previous is None:
                raise Refusal("effective changes require --offline and --from-bundle at the console; nothing replaced")
            print("backup " + self.journal.apply(changes, self.quiescent, self.finalized))
            print("files installed; no services started")


def main():
    parser = argparse.ArgumentParser(description="Reconcile the existing Debian DMIT host without emitting any private values.")
    parser.add_argument("action", choices=("plan", "apply", "rollback"))
    parser.add_argument("--offline", action="store_true", help="require all managed services and timers to be stopped")
    parser.add_argument("--backup", help="rollback a named backup instead of an interrupted transaction")
    parser.add_argument("--from-bundle", help="private staging directory of the previously adopted bundle")
    args = parser.parse_args()
    if (args.action != "rollback" and args.backup) or (args.action == "rollback" and not args.offline):
        parser.error("--backup is for rollback; rollback requires --offline")
    if args.from_bundle and (not args.offline or args.action == "rollback"):
        parser.error("--from-bundle is for offline plan or apply")
    os.umask(0o077)
    if os.geteuid() != 0:
        raise Refusal("run as root on the target")
    distro = platform.freedesktop_os_release()
    if distro.get("ID") != "debian" or distro.get("VERSION_ID") != "13":
        raise Refusal("target must be Debian 13")
    if args.offline and args.action != "plan":
        require_console()
    signal.signal(signal.SIGTERM, lambda *_: signal.raise_signal(signal.SIGINT))
    files = Files()
    previous = None
    if args.from_bundle:
        if not re.fullmatch(r"/root/dotnix-dmit\.[0-9A-Za-z]{8}", args.from_bundle):
            raise Refusal("previous bundle must be in the documented root staging directory")
        stage = files.directory(args.from_bundle, private=True)
        previous = Deployment(json_load(files.read(str(stage / "policy.json")).data), files, bundle=stage)
    files.directory(str(BUNDLE), private=True)
    Deployment(json_load(files.read(str(BUNDLE / "policy.json")).data), files).operate(
        args.action, offline=args.offline, backup=args.backup, previous=previous,
    )


if __name__ == "__main__":
    try:
        main()
    except Refusal as error:
        sys.exit(f"dmit: {error}")
    except (OSError, ValueError, KeyError, subprocess.SubprocessError, KeyboardInterrupt) as error:
        sys.exit(f"dmit: {type(error).__name__}; details withheld, check pending state from the console")
