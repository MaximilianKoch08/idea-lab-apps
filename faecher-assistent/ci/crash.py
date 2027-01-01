#!/usr/bin/env python3
"""Prints where the app crashed, from a macOS crash report (.ips)."""
import json, sys
r = json.loads(open(sys.argv[1]).read().split("\n", 1)[1])
print("== crash", r.get("captureTime"), r.get("exception"), r.get("asi"), r.get("termination"))
images = r["usedImages"]
for name, frames in [("last exception", r.get("lastExceptionBacktrace") or [])] + [("thread", t["frames"]) for t in r["threads"] if t.get("triggered")]:
    print("--", name)
    for fr in frames[:30]:
        print(images[fr["imageIndex"]].get("name"), fr.get("symbol", ""), fr.get("sourceFile", ""), fr.get("sourceLine", ""))
