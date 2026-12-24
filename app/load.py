"""Steady traffic that counts failures the way a client sees them.

Server metrics cannot see a request that a hung pod never answered, so the
chaos script measures impact from these counters instead.
"""

import json
import os
import time
import urllib.error
import urllib.request


def main() -> None:
    url = os.environ["TARGET_URL"]
    interval = 1 / float(os.getenv("RPS", "10"))
    ok = failed = 0
    last_log = time.monotonic()
    while True:
        try:
            with urllib.request.urlopen(url, timeout=2) as response:
                response.read()
            ok += 1
        except (urllib.error.URLError, OSError):
            failed += 1
        if time.monotonic() - last_log >= 1:
            print(json.dumps({"ok": ok, "failed": failed}), flush=True)
            last_log = time.monotonic()
        time.sleep(interval)


if __name__ == "__main__":
    main()
