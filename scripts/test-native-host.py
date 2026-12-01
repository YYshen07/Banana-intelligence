#!/usr/bin/env python3
"""Speaks Chrome's Native Messaging protocol to the Banana binary, exactly as Chrome would.

Usage: scripts/test-native-host.py /path/to/Banana.app [text ...]
"""
import json
import struct
import subprocess
import sys
import time

EXTENSION_ORIGIN = "chrome-extension://ijojfbniaiefimkfjpfhboindkangfck/"


def send(proc, message):
    payload = json.dumps(message, ensure_ascii=False).encode()
    proc.stdin.write(struct.pack("=I", len(payload)) + payload)
    proc.stdin.flush()


def receive(proc):
    header = proc.stdout.read(4)
    if len(header) < 4:
        raise RuntimeError("native host closed the pipe")
    (length,) = struct.unpack("=I", header)
    return json.loads(proc.stdout.read(length))


def main():
    app = sys.argv[1].rstrip("/")
    texts = sys.argv[2:] or [
        "Joint genotyping improves the sensitivity of variant calling.",
        "The translation appears below each paragraph.",
    ]
    proc = subprocess.Popen(
        [f"{app}/Contents/MacOS/Banana", EXTENSION_ORIGIN], stdin=subprocess.PIPE, stdout=subprocess.PIPE
    )
    try:
        send(proc, {"id": 1, "type": "config"})
        config = receive(proc)
        print("config:", json.dumps(config, ensure_ascii=False))
        assert config["ok"] and config["id"] == 1, config

        started = time.time()
        send(proc, {"id": 2, "type": "translateBatch", "texts": texts, "target": "zh-Hans"})
        send(proc, {"id": 3, "type": "translateBatch", "texts": ["今天天气真好。"], "target": "en"})
        replies = {reply["id"]: reply for reply in (receive(proc), receive(proc))}
        print(f"translateBatch x2 in {time.time() - started:.2f}s")
        for key in (2, 3):
            print(f"  [{key}]", json.dumps(replies[key], ensure_ascii=False))
        assert replies[2]["ok"] and len(replies[2]["translations"]) == len(texts), replies[2]
        assert all(any("\u4e00" <= ch <= "\u9fff" for ch in t) for t in replies[2]["translations"]), replies[2]
        assert replies[3]["ok"] and "weather" in replies[3]["translations"][0].lower(), replies[3]

        send(proc, {"id": 4, "type": "bogus"})
        bogus = receive(proc)
        assert not bogus["ok"] and bogus["error"]["code"] == "unknown_type", bogus

        proc.stdin.close()
        assert proc.wait(timeout=10) == 0, "host should exit cleanly when Chrome closes the pipe"
        print("native host OK")
    finally:
        if proc.poll() is None:
            proc.kill()


if __name__ == "__main__":
    main()
