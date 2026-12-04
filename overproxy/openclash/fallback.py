#!/usr/bin/env python3
"""OpenClash LinkCube regional health checks and selector failover."""
import concurrent.futures
import fcntl
import json
import os
from pathlib import Path
import subprocess
import sys
import time

import yaml

CUSTOM = Path(__file__).resolve().parent
STATE = CUSTOM / ".linkcube-fallback-state.json"
TARGET = "/etc/openclash/config/LinkCube.yaml"


def uci(key):
    return subprocess.check_output(["uci", "-q", "get", "openclash.config." + key],
                                   text=True).strip()


def quote(text):
    return "".join(chr(b) if b in b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
                   else "%{:02X}".format(b) for b in text.encode())


class Controller:
    def __init__(self, port, secret):
        self.url = "http://127.0.0.1:" + port
        self.header = "Authorization: Bearer " + secret

    def request(self, path, payload=None, timeout=8):
        args = ["curl", "-q", "--noproxy", "*", "-sS", "--max-time", str(timeout),
                "-H", "@-", "-w", "\\n%{http_code}"]
        if payload is not None:
            args += ["-X", "PUT", "-H", "Content-Type: application/json",
                     "--data", json.dumps(payload)]
        output = subprocess.check_output(args + [self.url + path], text=True,
                                         input=self.header + "\n")
        body, status = output.rsplit("\n", 1)
        return int(status), json.loads(body) if body.strip() else {}

    def get(self, path):
        status, body = self.request(path)
        if status != 200:
            raise RuntimeError(f"controller GET {path}: HTTP {status}")
        return body

    def select(self, group, node):
        status, _ = self.request("/proxies/" + quote(group), {"name": node})
        if status != 204:
            raise RuntimeError(f"select {group}: HTTP {status}")

    def available(self, name, settings):
        ms = settings["timeout_ms"]
        for url in settings["probe_urls"]:
            path = f"/proxies/{quote(name)}/delay?timeout={ms}&url={quote(url)}"
            status, result = self.request(path, timeout=ms / 1000 + 4)
            if status == 200 and isinstance(result.get("delay"), int):
                return True
            if status not in (503, 504):
                raise RuntimeError(f"probe {name}: HTTP {status}")
        return False


def sample_nodes(proxies, settings, round_number):
    result = set()
    for region in settings["sample_groups"]:
        candidates = [n for n in proxies.get(region, {}).get("all", [])
                      if n in proxies and "all" not in proxies[n]
                      and n not in settings["fallback_nodes"]
                      and proxies[n]["type"].lower() not in ("direct", "reject", "dns", "pass")]
        if candidates:
            count = min(settings["samples_per_group"], len(candidates))
            start = round_number * settings["samples_per_group"]
            result.update(candidates[(start + i) % len(candidates)] for i in range(count))
    return sorted(result)


def initial_state():
    return {"active": False, "bad": 0, "good": 0, "groups": {}}


def save(state):
    temporary = STATE.with_suffix(".tmp")
    with temporary.open("w", encoding="utf-8") as stream:
        json.dump(state, stream, ensure_ascii=False)
        stream.flush()
        os.fsync(stream.fileno())
    os.replace(temporary, STATE)


def reconcile(api, names, state, target, restoring):
    records = state["groups"]
    for name in names:
        group = api.get("/proxies/" + quote(name))
        now = group["now"]
        record = records.get(name)
        if record is None:
            if restoring or target not in group["all"]:
                continue
            record = records[name] = {"before": now, "applied": now}
            save(state)
        if record.get("manual"):
            continue
        # Recover an interrupted PUT before deciding if the user changed the group.
        pending = record.pop("pending", None)
        if pending == now:
            record["applied"] = now
        if now != record["applied"]:
            record["manual"] = True
            save(state)
            continue
        desired = record["before"] if restoring else target
        if desired == now or desired not in group["all"]:
            continue
        record["pending"] = desired
        save(state)
        api.select(name, desired)
        record["applied"] = desired
        del record["pending"]
        save(state)


def tick(api, settings, state, check_only=False):
    proxies = api.get("/proxies")["proxies"]
    sample = sample_nodes(proxies, settings, int(time.time() // 120))
    if len(sample) < settings["minimum_samples"]:
        raise RuntimeError(f"only {len(sample)} eligible sample nodes")
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        good = sum(pool.map(lambda n: api.available(n, settings), sample))
    size = len(sample)
    bad_round = 100 * (size - good) >= settings["failure_percent"] * size
    good_round = 100 * good >= settings["recovery_percent"] * size
    print(f"sample={size} reachable={good} failed={size-good} active={state['active']}")
    if check_only:
        for name in settings["fallback_nodes"]:
            print(f"{name} reachable={api.available(name, settings)}")
        return
    old_state = json.dumps(state)
    was_active = state["active"]
    rounds = settings["consecutive_rounds"]
    state["bad"] = min(rounds, state["bad"] + 1) if bad_round else 0
    state["good"] = min(rounds, state["good"] + 1) if good_round and state["active"] else 0
    excluded = {n.casefold() for n in settings["exclude_groups"]}
    names = sorted(n for n, p in proxies.items()
                   if p["type"] == "Selector" and n.casefold() not in excluded)
    if state["active"] and state["good"] >= rounds:
        reconcile(api, names, state, None, restoring=True)
        state.clear()
        state.update(initial_state())
        print("ordinary nodes recovered; restored managed selectors")
    elif state["active"] or state["bad"] >= rounds:
        target = next((n for n in settings["fallback_nodes"] if api.available(n, settings)), None)
        if target:
            state["active"] = True
            if not was_active:
                save(state)
            reconcile(api, names, state, target, restoring=False)
            print("fallback=" + target)
        else:
            print("both fallback nodes unreachable; keeping selections")
    if json.dumps(state) != old_state:
        save(state)


def main():
    os.umask(0o077)
    if sys.argv[1:] not in ([], ["--check"]):
        raise SystemExit("Usage: fallback.py [--check]")
    with open("/tmp/linkcube-fallback.lock", "a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return
        if uci("enable") != "1" or uci("config_path") != TARGET:
            return
        settings = yaml.safe_load((CUSTOM / "fallback.yaml").read_text())
        state = json.loads(STATE.read_text()) if STATE.exists() else initial_state()
        tick(Controller(uci("cn_port"), uci("dashboard_password")), settings,
             state, check_only="--check" in sys.argv)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"LinkCube fallback: {error}", file=sys.stderr)
        sys.exit(1)
