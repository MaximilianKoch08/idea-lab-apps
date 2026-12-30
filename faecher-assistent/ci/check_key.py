#!/usr/bin/env python3
"""Says which part of the App Store Connect API key is wrong. Never prints a value, only yes/no and Apple's error code.
Reads ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8 from the environment (GitHub secrets)."""
import base64, json, os, re, subprocess, sys, tempfile, time, urllib.error, urllib.request

raw = {n: os.environ.get(n, "") for n in ("ASC_KEY_ID", "ASC_ISSUER_ID", "ASC_KEY_P8")}
key_id, issuer, p8 = (raw[n].strip() for n in raw)


def say(what, ok):
    print(("ok    " if ok else "WRONG ") + what)
    return ok


say("ASC_KEY_ID is 10 capital letters and digits", bool(re.fullmatch(r"[A-Z0-9]{10}", key_id)))
say("ASC_KEY_ID has no spaces or line breaks around it", raw["ASC_KEY_ID"] == key_id)
say("ASC_ISSUER_ID looks like an issuer ID", bool(re.fullmatch(r"[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}", issuer)))
say("ASC_ISSUER_ID has no spaces or line breaks around it", raw["ASC_ISSUER_ID"] == issuer)
say("ASC_KEY_P8 starts with the BEGIN line", p8.startswith("-----BEGIN PRIVATE KEY-----"))
say("ASC_KEY_P8 ends with the END line", p8.endswith("-----END PRIVATE KEY-----"))
say("ASC_KEY_P8 has several lines", p8.count("\n") >= 3)
lines = p8.split("\n")
say("ASC_KEY_P8 has plain line breaks", "\r" not in p8)
say("ASC_KEY_P8 is wrapped like Apple's file", len(lines) in (5, 6) and all(len(l) == 64 for l in lines[1:-2]))
say("ASC_KEY_P8 has only expected characters", all(re.fullmatch(r"[A-Za-z0-9+/=]+", l.strip("\r")) for l in lines[1:-1]))
say("nothing before or after the key", raw["ASC_KEY_P8"].strip("\n") == p8)

with tempfile.TemporaryDirectory() as d:
    path = os.path.join(d, "key.p8")
    with open(os.open(path, os.O_WRONLY | os.O_CREAT, 0o600), "w") as f:
        f.write(p8 + "\n")
    if not say("ASC_KEY_P8 is a readable key", subprocess.run(["openssl", "pkey", "-in", path, "-noout"], capture_output=True).returncode == 0):
        sys.exit(1)

    def b64(b):
        return base64.urlsafe_b64encode(b).rstrip(b"=")

    def token(**who):
        now = int(time.time())
        head = b64(json.dumps({"alg": "ES256", "kid": key_id, "typ": "JWT"}).encode())
        body = b64(json.dumps({**who, "iat": now - 30, "exp": now + 600, "aud": "appstoreconnect-v1"}).encode())
        der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", path], input=head + b"." + body, capture_output=True, check=True).stdout
        # DER signature (two numbers) to the 64 bytes a token needs.
        i, parts = 2, []
        for _ in range(2):
            n = der[i + 1]
            parts.append(int.from_bytes(der[i + 2:i + 2 + n], "big").to_bytes(32, "big"))
            i += 2 + n
        return (head + b"." + body + b"." + b64(b"".join(parts))).decode()

    def ask(url, t):
        try:
            with urllib.request.urlopen(urllib.request.Request("https://api.appstoreconnect.apple.com/v1/" + url, headers={"Authorization": "Bearer " + t}), timeout=30) as r:
                return r.status, json.load(r)
        except urllib.error.HTTPError as e:
            try:
                return e.code, (json.load(e).get("errors") or [{}])[0].get("code", "")
            except ValueError:
                return e.code, ""

    team = token(iss=issuer)
    status, answer = ask("apps?filter%5BbundleId%5D=de.maxkoch.faecher&limit=1", team)
    if not say(f"Apple accepts the key ({status})", status == 200):
        print("      Apple's code:", answer)
        alone, _ = ask("apps?limit=1", token(sub="user"))
        if alone in (200, 403):
            print("      It is an INDIVIDUAL key. A TEAM key is needed.")
        else:
            print("      Key ID, issuer ID and .p8 don't belong together, or the key was revoked.")
        sys.exit(1)
    say("the app record exists", bool(answer.get("data")))
    # Only Admins may list the team's users.
    status, _ = ask("users?limit=1", team)
    if not say(f"the key has the Admin role ({status})", status == 200):
        sys.exit(1)
    # What signing needs, read only. Counts, no names.
    for what in ("bundleIds", "certificates", "profiles", "devices"):
        status, answer = ask(what + "?limit=200", team)
        say(f"may read {what} ({status}" + (f", {len(answer['data'])} there)" if status == 200 else f", {answer})"), status == 200)
    status, answer = ask("bundleIds?limit=200", team)
    if status == 200:
        ids = [b["attributes"]["identifier"] for b in answer["data"]]
        say("app ID de.maxkoch.faecher is registered", "de.maxkoch.faecher" in ids)
        say("app ID de.maxkoch.faecher.widget is registered", "de.maxkoch.faecher.widget" in ids)
        # The team ID is the prefix of every app ID.
        say("APPLE_TEAM_ID is the team of this key", os.environ.get("APPLE_TEAM_ID", "").strip() in {b["attributes"].get("seedId") for b in answer["data"]})
        for b in answer["data"]:
            name = b["attributes"]["identifier"]
            if not name.startswith("de.maxkoch.faecher"):
                continue
            status, caps = ask(f"bundleIds/{b['id']}/bundleIdCapabilities", team)
            kinds = [c["attributes"]["capabilityType"] for c in caps["data"]] if status == 200 else []
            # An API key can neither make an App Group nor put one on an app ID: Xcode then says "Authentication failed".
            say(f"App Groups switched on for {name} (has: {', '.join(sorted(kinds)) or 'nothing'})", "APP_GROUPS" in kinds)

    # What is on TestFlight. Counts and states only, no names or addresses.
    status, apps = ask("apps?filter%5BbundleId%5D=de.maxkoch.faecher&limit=1", team)
    if status == 200 and apps["data"]:
        app = apps["data"][0]["id"]
        status, builds = ask(f"builds?filter%5Bapp%5D={app}&sort=-uploadedDate&limit=3", team)
        for b in builds["data"] if status == 200 else []:
            a = b["attributes"]
            print(f"      build {a['version']}: {a['processingState']}, encryption question answered: {a['usesNonExemptEncryption'] is not None}, expires {(a.get('expirationDate') or '')[:10]}")
            status, d = ask(f"builds/{b['id']}/buildBetaDetail", team)
            if status == 200:
                print("        for internal testers:", d["data"]["attributes"]["internalBuildState"])
        status, groups = ask(f"apps/{app}/betaGroups?limit=50", team)
        for g in groups["data"] if status == 200 else []:
            status, t = ask(f"betaGroups/{g['id']}/betaTesters?limit=200", team)
            print(f"      tester group, internal: {g['attributes']['isInternalGroup']}, gets every build: {g['attributes'].get('hasAccessToAllBuilds')}, testers: {len(t['data']) if status == 200 else '?'}")
        if status == 200 and not groups["data"]:
            print("      no tester group yet")
