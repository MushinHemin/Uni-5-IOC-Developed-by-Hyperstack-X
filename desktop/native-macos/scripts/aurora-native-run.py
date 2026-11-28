#!/usr/bin/env python3
"""Launch the instrumented macOS app against an isolated Uni fixture and sample its process."""
import argparse
import csv
import os
import signal
from pathlib import Path
import subprocess
import time

parser = argparse.ArgumentParser()
parser.add_argument("app", type=Path)
parser.add_argument("endpoint")
parser.add_argument("output", type=Path)
parser.add_argument("--seconds", type=int, required=True)
args = parser.parse_args()
from urllib.parse import urlparse

endpoint = urlparse(args.endpoint)
if (endpoint.scheme != "http" or endpoint.hostname != "127.0.0.1" or not endpoint.port or
        endpoint.username or endpoint.password or endpoint.path not in ("", "/") or endpoint.query or endpoint.fragment or
        not 30 <= args.seconds <= 28800):
    parser.error("Use the numeric loopback fixture and an explicit duration of 30–28800 seconds")

def abort(signum, frame):
    raise SystemExit(128 + signum)

signal.signal(signal.SIGINT, abort)
signal.signal(signal.SIGTERM, abort)
args.output.mkdir(parents=True, exist_ok=False)
executable = args.app.resolve() / "Contents/MacOS/UniNative"
env = os.environ.copy()
env.update(UNI_BENCH_ORIGIN=args.endpoint, UNI_BENCH_SECONDS=str(args.seconds))
start = time.monotonic()

with (args.output / "events.jsonl").open("w") as events, (args.output / "stderr.log").open("w") as errors:
    process = subprocess.Popen([str(executable)], env=env, stdout=events, stderr=errors)
    awake = subprocess.Popen(["/usr/bin/caffeinate", "-di", "-w", str(process.pid)])
    try:
        with (args.output / "process.csv").open("w", newline="") as stream:
            writer = csv.writer(stream)
            writer.writerow(["elapsed_s", "pid", "rss_kib", "cpu_pct"])
            while process.poll() is None:
                if time.monotonic() - start > args.seconds + 50:
                    (args.output / "exit.txt").write_text("deadline\n")
                    raise SystemExit(124)
                stat = subprocess.run(["/bin/ps", "-p", str(process.pid), "-o", "rss=,%cpu="],
                                      capture_output=True, text=True, check=False).stdout.split()
                if len(stat) == 2:
                    writer.writerow([round(time.monotonic() - start, 3), process.pid, *stat])
                    stream.flush()
                time.sleep(2)
        code = process.wait()
        (args.output / "exit.txt").write_text(f"{code}\n")
        raise SystemExit(code)
    finally:
        for child in (process, awake):
            if child.poll() is None:
                child.terminate()
                try:
                    child.wait(timeout=4)
                except subprocess.TimeoutExpired:
                    child.kill()
                    child.wait()
