"""`xcrun simctl list devices available -j` の出力から、最新 iOS の iPad シミュレーターの UDID を選ぶ。"""

import json
import re
import sys


def runtime_version(key: str) -> tuple[int, ...]:
    match = re.search(r"iOS-(\d+)-(\d+)", key)
    return tuple(int(x) for x in match.groups()) if match else (0, 0)


devices = json.load(sys.stdin)["devices"]
candidates = [
    (runtime_version(runtime), device)
    for runtime, entries in devices.items()
    if "iOS" in runtime
    for device in entries
    if device.get("isAvailable", True)
]
if not candidates:
    sys.exit("iOS シミュレーターが見つかりません")
ipads = [c for c in candidates if "iPad" in c[1]["name"]]
version, device = max(ipads or candidates, key=lambda c: c[0])
print(f"{device['name']} (iOS {'.'.join(map(str, version))})", file=sys.stderr)
print(device["udid"])
