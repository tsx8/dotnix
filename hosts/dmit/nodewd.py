#!/usr/bin/env python3
"""Node watchdog for this VPS. Observes only what the machine can see itself.

Subcommands:
  health       run every check, heal what is safe to heal, alert on the rest
  boot-audit   compare boot id with the last run and classify the previous boot
  alert TEXT   used by node-alert@.service when a unit enters failed state
  status       print the state file
Fault injection for verification uses --simulate key=value on health.
"""

import json
import os
import subprocess
import sys
import time

CONF = "/etc/nodewd/nodewd.conf"
STATE = "/var/lib/nodewd/state.json"
PORT = 8443
ALERT_WINDOW = 3600
HEAL_WINDOW = 3600

DEFAULTS = {
    "disk_warn": 85,
    "disk_crit": 92,
    "inode_warn": 85,
    "mem_avail_min": 200,
    "swap_free_min": 100,
    "psi_full": 10,
    "conntrack_pct": 80,
    "strikes": 3,
    "restart_burst": 6,
    "service": "xray.service",
    "port": 8443,
    "ntfy_topic": "",
    "healthcheck_url": "",
}
NUMERIC = ("disk_warn", "disk_crit", "inode_warn", "mem_avail_min", "swap_free_min",
           "psi_full", "conntrack_pct", "strikes", "restart_burst", "port")


def load_conf():
    conf = dict(DEFAULTS)
    try:
        with open(CONF) as fh:
            for line in fh:
                line = line.strip()
                if not line or line.startswith("#") or "=" not in line:
                    continue
                key, val = line.split("=", 1)
                key = key.strip().lower()
                if key in conf:
                    conf[key] = val.strip().strip('"')
    except FileNotFoundError:
        pass
    for key in NUMERIC:
        conf[key] = int(conf[key])
    return conf


def load_state():
    try:
        with open(STATE) as fh:
            return json.load(fh)
    except (FileNotFoundError, ValueError):
        return {}


def save_state(state):
    os.makedirs(os.path.dirname(STATE), exist_ok=True)
    tmp = STATE + ".tmp"
    with open(tmp, "w") as fh:
        json.dump(state, fh)
    os.replace(tmp, STATE)
    os.chmod(STATE, 0o600)


def run(*args):
    try:
        return subprocess.run(args, capture_output=True, text=True, timeout=25).stdout.strip()
    except Exception:
        return ""


def meminfo():
    vals = {}
    with open("/proc/meminfo") as fh:
        for line in fh:
            name, rest = line.split(":", 1)
            vals[name] = int(rest.split()[0]) // 1024
    return vals


def psi_full():
    try:
        with open("/proc/pressure/memory") as fh:
            for line in fh:
                if line.startswith("full"):
                    for field in line.split():
                        if field.startswith("avg10="):
                            return float(field[6:])
    except FileNotFoundError:
        return None
    return None


def push(conf, text, failed):
    subprocess.run(["logger", "-t", "nodewd", "-p", "user.err" if failed else "user.notice", text],
                   check=False)
    topic = conf.get("ntfy_topic")
    if topic:
        done = subprocess.run(["curl", "-fsS", "-m", "8", "-d", text, "https://ntfy.sh/" + topic],
                              capture_output=True, text=True)
        if done.returncode != 0:
            subprocess.run(["logger", "-t", "nodewd", "-p", "user.warning",
                            "ntfy push failed: " + done.stderr.strip()[:120]], check=False)
    url = conf.get("healthcheck_url")
    if url:
        target = url + "/fail" if failed else url
        subprocess.run(["curl", "-fsS", "-m", "8", "-o", "/dev/null", "--data-raw", text[:200], target],
                       check=False)


def alert_once(conf, state, key, text):
    now = int(time.time())
    seen = state.setdefault("alerts", {})
    if now - seen.get(key, 0) < ALERT_WINDOW:
        return False
    seen[key] = now
    push(conf, text, True)
    return True


def heal(conf, state, reason):
    now = int(time.time())
    book = state.setdefault("heal", {})
    if now - book.get(conf["service"], 0) < HEAL_WINDOW:
        return False
    book[conf["service"]] = now
    run("systemctl", "reset-failed", conf["service"])
    run("systemctl", "start", conf["service"])
    return True


def overrides(argv):
    sim = {}
    for arg in argv:
        if arg.startswith("--simulate="):
            for item in arg[len("--simulate="):].split(","):
                if "=" in item:
                    key, val = item.split("=", 1)
                    sim[key.strip()] = val.strip()
    return sim


def health(conf, state, sim):
    problems = []
    now = int(time.time())

    active = sim.get("service_active") or run("systemctl", "is-active", conf["service"])
    listening = (sim.get("listener") == "up") if "listener" in sim else bool(
        run("ss", "-H", "-ltn", "sport = :{}".format(conf["port"])))
    if active != "active":
        healed = heal(conf, state, "inactive")
        problems.append(("service_down", "{} is {} (restart {})".format(
            conf["service"], active, "attempted" if healed else "suppressed, budget spent")))
    elif not listening:
        healed = heal(conf, state, "no_listener")
        problems.append(("listener", "port {} not listening (restart {})".format(
            conf["port"], "attempted" if healed else "suppressed, budget spent")))

    usage = os.statvfs("/")
    disk = int(sim.get("disk_pct") or round(100 * (1 - usage.f_bfree / usage.f_blocks)))
    inodes = int(sim.get("inode_pct") or round(100 * (1 - usage.f_favail / usage.f_files)))
    if disk >= conf["disk_warn"]:
        freed = ""
        if disk >= conf["disk_crit"]:
            out = run("journalctl", "--vacuum-size=100M")
            freed = ", vacuumed journal"
        problems.append(("disk", "disk {}% used{}".format(disk, freed)))
    if inodes >= conf["inode_warn"]:
        problems.append(("inode", "inodes {}% used".format(inodes)))

    mem = meminfo()
    avail = int(sim.get("mem_avail") or mem["MemAvailable"])
    swap_free = int(sim.get("swap_free") or mem["SwapFree"])
    if avail < conf["mem_avail_min"] and swap_free < conf["swap_free_min"]:
        problems.append(("mem", "MemAvailable {}M, SwapFree {}M".format(avail, swap_free)))

    pressure = float(sim["psi"]) if "psi" in sim else psi_full()
    strikes = state.setdefault("strikes", {})
    if pressure is not None:
        if pressure >= conf["psi_full"]:
            strikes["psi"] = strikes.get("psi", 0) + 1
            if strikes["psi"] >= conf["strikes"]:
                problems.append(("psi", "memory pressure full avg10={}".format(pressure)))
        else:
            strikes["psi"] = 0

    count = int(sim.get("conntrack") or run("cat", "/proc/sys/net/netfilter/nf_conntrack_count") or 0)
    limit = int(run("cat", "/proc/sys/net/netfilter/nf_conntrack_max") or 65536)
    if limit and count * 100 >= limit * conf["conntrack_pct"]:
        problems.append(("conntrack", "conntrack {}/{}".format(count, limit)))

    ntp = sim.get("ntp") or run("timedatectl", "show", "-p", "NTPSynchronized", "--value")
    if ntp != "yes":
        strikes["ntp"] = strikes.get("ntp", 0) + 1
        if strikes["ntp"] >= conf["strikes"]:
            problems.append(("ntp", "clock unsynchronized on {} consecutive checks".format(strikes["ntp"])))
    else:
        strikes["ntp"] = 0

    boot_id = sim.get("boot_id") or run("cat", "/proc/sys/kernel/random/boot_id")
    if state.get("boot_id") and state["boot_id"] != boot_id:
        problems.append(("boot", "boot id changed from {}".format(state["boot_id"][:8])))
    state["boot_id"] = boot_id

    restarts = int(run("systemctl", "show", conf["service"], "-p", "NRestarts", "--value") or 0)
    history = [row for row in state.get("restarts", []) if row[0] > now - 3600]
    history.append([now, restarts])
    delta = history[-1][1] - history[0][1]
    state["restarts"] = history
    if delta >= conf["restart_burst"]:
        problems.append(("restart_loop", "{} restarted {} times in an hour".format(conf["service"], delta)))

    if problems:
        text = "; ".join(message for _, message in problems)
        flagged = [alert_once(conf, state, key, message) for key, message in problems]
        state["last_result"] = "fault"
        state["last_problem"] = text
        save_state(state)
        for (key, message), did in zip(problems, flagged):
            print("{}: {} (alerted={})".format(key, message, did))
        return 0

    if state.get("last_result") == "fault":
        push(conf, "recovered: " + state.get("last_problem", ""), False)
    state["last_result"] = "ok"
    state.pop("last_problem", None)
    save_state(state)
    push(conf, "healthy", False)
    print("ok")
    return 0


def boot_audit(conf, state):
    boot_id = run("cat", "/proc/sys/kernel/random/boot_id")
    previous = state.get("boot_id")
    clean = None
    if run("journalctl", "-b", "-1", "-n", "1", "--no-pager"):
        tail = run("journalctl", "-b", "-1", "-n", "120", "--no-pager")
        clean = any(marker in tail for marker in
                    ("Reached target Power-Off", "Reached target Reboot",
                     "Reached target Shutdown", "systemd-shutdown["))
    if previous and previous != boot_id:
        if clean is False:
            text = "abrupt reset: boot {} with no shutdown trace in the previous boot".format(boot_id[:8])
        elif clean:
            text = "clean reboot: boot {}".format(boot_id[:8])
        else:
            text = "boot {} changed; previous boot journal unavailable".format(boot_id[:8])
        push(conf, text, clean is False)
    state["boot_id"] = boot_id
    state["last_boot_clean"] = clean
    save_state(state)
    print("boot id={} previous={} previous_clean={}".format(boot_id[:8], (previous or "none")[:8], clean))
    return 0


def main():
    conf = load_conf()
    state = load_state()
    command = sys.argv[1] if len(sys.argv) > 1 else "health"
    if command == "health":
        return health(conf, state, overrides(sys.argv))
    if command == "boot-audit":
        return boot_audit(conf, state)
    if command == "alert":
        text = " ".join(sys.argv[2:]) or "unit failed"
        alert_once(conf, state, "unit_failure", text)
        save_state(state)
        print(text)
        return 0
    if command == "status":
        print(json.dumps(state, indent=2))
        return 0
    print("usage: nodewd.py [health|boot-audit|alert TEXT|status] [--simulate k=v,...]", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
