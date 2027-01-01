#!/usr/bin/env python3
"""A tiny stand-in for Moodle 4.5 with invented courses, for the touch tests. Answers like a real one (compared with a local
Moodle 4.5), and sends students to a second server for the login, like universities do. Usage: ci/moodle.py [port]"""
import json, re, secrets, subprocess, sys, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, quote, unquote, urlsplit

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8099
ROOT, IDP = f"http://localhost:{PORT}", f"http://127.0.0.1:{PORT}"


def pdf(*pages):
    """A small real PDF with text on each page."""
    objects, kids = [], []
    for lines in pages:
        y, text = 780, "BT /F1 14 Tf "
        for l in lines.split("\n"):
            l = l.replace("\\", "").replace("(", "\\(").replace(")", "\\)")
            text += f"1 0 0 1 60 {y} Tm ({l}) Tj "
            y -= 24
        body = (text + "ET").encode("latin-1", "replace")
        n = 4 + len(objects)
        objects.append(b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 3 0 R >> >> /Contents %d 0 R >>" % (n + 1))
        objects.append(b"<< /Length %d >>\nstream\n%s\nendstream" % (len(body), body))
        kids.append(f"{n} 0 R")
    head = [b"<< /Type /Catalog /Pages 2 0 R >>", f"<< /Type /Pages /Kids [{' '.join(kids)}] /Count {len(kids)} >>".encode(),
            b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>"]
    out, places = b"%PDF-1.4\n", []
    for i, o in enumerate(head + objects, 1):
        places.append(len(out))
        out += b"%d 0 obj\n%s\nendobj\n" % (i, o)
    start = len(out)
    out += b"xref\n0 %d\n0000000000 65535 f \n" % (len(places) + 1) + b"".join(b"%010d 00000 n \n" % p for p in places)
    return out + b"trailer << /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF" % (len(places) + 1, start)


COURSES = [(2, "Mathematik 1 (MSE) [MA9411] (WiSe 2026/27)", "MA9411 W26", True), (3, "Computer Aided Design and Production", "CAD W26", True),
           (4, "Grundlagen der Elektrotechnik & Elektronik", "EI-GET", True), (6, "Fachschaft MSE: Infos für Erstis", "FS-MSE", True), (8, "Vorkurs Mathematik (SoSe 2026)", "VK S26", False)]
# id: (course, kind, title, [paths])
MODULES = {2: (2, "resource", "Vorlesung 1", ["13/mod_resource/content/1/Vorlesung 01 Mengen.pdf"]), 4: (2, "folder", "Übungsblätter", ["15/mod_folder/content/0/Blatt01.pdf", "15/mod_folder/content/0/Blatt02.pdf"]),
           5: (2, "assign", "Hausaufgabe 3", ["16/mod_assign/introattachment/0/Hinweise zur Abgabe.pdf"]), 6: (2, "resource", "Aufzeichnung", ["18/mod_resource/content/1/Aufzeichnung.mp4"]),
           9: (3, "resource", "CAD Einführung", ["20/mod_resource/content/1/cad_ws26_v3_final.pdf"]), 10: (4, "resource", "Formelsammlung", ["21/mod_resource/content/1/Formeln.pdf"])}
FILES = {"13/mod_resource/content/1/Vorlesung 01 Mengen.pdf": ("v1", pdf("Mathematik 1\nVorlesung 1: Mengen und Zahlen", "Eine Menge ist eine Zusammenfassung von Objekten.")),
         "15/mod_folder/content/0/Blatt01.pdf": ("b1", pdf("Mathematik 1, Blatt 1\nAufgabe 1: Zeigen Sie die Aussage.")), "15/mod_folder/content/0/Blatt02.pdf": ("b2", pdf("Mathematik 1, Blatt 2")),
         "16/mod_assign/introattachment/0/Hinweise zur Abgabe.pdf": ("h1", pdf("Abgabe als PDF bis Mittwoch.")), "18/mod_resource/content/1/Aufzeichnung.mp4": ("f1", b"\0" * 3_000_000),
         "20/mod_resource/content/1/cad_ws26_v3_final.pdf": ("c1", pdf("CAx: Einführung in CAD")), "21/mod_resource/content/1/Formeln.pdf": ("e1", pdf("U = R * I"))}
sessions, tickets, log = set(), set(), []
# The login server's memory: cookie -> [number of the login, its lock, is it still open]
logins = {}


def module(i):
    return f"{ROOT}/mod/{MODULES[i][1]}/view.php?id={i}"


class Moodle(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a): pass

    def send(self, body=b"", status=200, kind="text/html; charset=utf-8", **headers):
        if isinstance(body, str): body = body.encode()
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        for k, v in headers.items(): self.send_header(k.replace("_", "-"), v)
        self.end_headers()
        if self.command != "HEAD": self.wfile.write(body)

    def go(self, where, **headers): self.send(status=303, Location=where, **headers)

    def page(self, inside, user=3):
        state = "path-my" if user else "notloggedin"
        self.send(f'<html><head><meta name="viewport" content="width=device-width"><script>var M = {{}}; M.cfg = {{"wwwroot":"{ROOT}","sesskey":"k3y","userId":{user}}};</script></head>'
                  f'<body class="format-site {state}" style="font-family:sans-serif;font-size:20px;padding:20px">{inside}</body></html>')

    @property
    def is_in(self): return any(c.strip().removeprefix("MoodleSession=") in sessions for c in (self.headers.get("Cookie") or "").split(";"))

    def do_HEAD(self): self.answer()
    def do_GET(self): self.answer()
    def do_POST(self): self.answer()

    def answer(self):
        u = urlsplit(self.path)
        q, path = {k: v[0] for k, v in parse_qs(u.query).items()}, unquote(u.path)
        raw = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        if not path.startswith("/test/"): log.append(f"{self.command} {path}" + (f"?id={q['id']}" if "id" in q else ""))
        # For the tests.
        if path == "/test/log": return self.send("\n".join(log))
        # What iOS may do while the app is in the background: WebKit's network process is gone, and with it every session cookie.
        if path == "/test/kill": return self.send(str(subprocess.run(["pkill", "-9", "-f", "com.apple.WebKit.Networking"]).returncode))
        if path == "/test/forget": logins.clear(); return self.send("ok")
        if path == "/test/end": sessions.clear(); return self.send("ok")
        if path == "/test/news":
            FILES["15/mod_folder/content/1/Blatt03.pdf"] = ("b3", pdf("Mathematik 1, Blatt 3"))
            for n in ("Blatt01", "Blatt02"): FILES[f"15/mod_folder/content/1/{n}.pdf"] = (n + "neu", pdf(f"Mathematik 1, {n}, korrigiert"))
            MODULES[4] = (2, "folder", "Übungsblätter", [f"15/mod_folder/content/1/Blatt0{i}.pdf" for i in (1, 2, 3)])
            return self.send("ok")
        # The university's login, on another server.
        if path == "/idp": return self.idp(q, {k: v[0] for k, v in parse_qs(raw.decode()).items()})
        q |= {k: v[0] for k, v in parse_qs(raw.decode()).items()} if path.startswith("/auth/") else {}
        if path == "/auth/shibboleth/index.php" and q.get("ticket") in tickets:
            tickets.discard(q["ticket"]); s = secrets.token_hex(8); sessions.add(s)
            return self.go(f"{ROOT}/my/", Set_Cookie=f"MoodleSession={s}; path=/; HttpOnly")
        if path == "/login/index.php": return self.page(f'<h2>Anmeldeseite</h2><p><a href="{IDP}/idp">TUM LOGIN</a></p><p><a href="{ROOT}/">Als Gast anmelden</a></p>', user=0)
        if path == "/lib/ajax/service.php": return self.ajax(json.loads(raw)[0], q)
        soon = time.strftime("%Y%m%dT120000Z", time.gmtime(time.time() + 6 * 86400))
        if path.startswith("/calendar/export_execute.php"): return self.send("BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nUID:1@localhost\r\nSUMMARY:Hausaufgabe 3 ist fällig\r\nDTSTART:" + soon + "\r\nDTEND:" + soon + "\r\nCATEGORIES:MA9411 W26\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n", kind="text/calendar; charset=utf-8")
        if not self.is_in: return self.go(f"{ROOT}/login/index.php")
        if path == "/my/": return self.page("<h2>Dashboard</h2>")
        if path == "/calendar/export.php": return self.page(f'<input type="text" id="calendarexporturl" value="{ROOT}/calendar/export_execute.php?userid=3&amp;authtoken=abc&amp;preset_what=courses&amp;preset_time=recentupcoming" readonly />')
        if path == "/course/view.php": return self.page("<p>Willkommen im Kurs</p>")
        if m := re.fullmatch(r"/mod/(\w+)/view\.php", path):
            i = int(q["id"]); files = MODULES[i][3]
            if m[1] == "resource": return self.go(f"{ROOT}/pluginfile.php/{quote(files[0])}")
            return self.page("".join(f'<a href="{ROOT}/pluginfile.php/{quote(f)}?forcedownload=1">x</a>' for f in files))
        if path.startswith("/pluginfile.php/") and (found := FILES.get(path.removeprefix("/pluginfile.php/"))):
            return self.send(found[1], kind="video/mp4" if path.endswith("mp4") else "application/pdf", ETag=f'"{found[0]}"')
        self.send("nicht gefunden", status=404)

    def idp(self, q, form):
        """Like Shibboleth at TUM: a page that sends itself on, the password, the code of the second factor (slow), and a page that sends itself
        to Moodle. Who comes without the cookie, or with a step of a login that is over, only gets "Ungültige Anfrage"."""
        def show(title, inside, status=200): self.send(f'<html><head><title>{title}</title><meta name="viewport" content="width=device-width"></head><body style="font-family:sans-serif;font-size:20px;padding:20px">{inside}</body></html>', status)
        def send_itself(where, field="", value=""): return f'<form method="post" action="{where}"><input type="hidden" name="{field}" value="{value}"></form><script>document.forms[0].submit()</script>'
        def field(name, label, kind="text"): return f'<p><label>{label} <input type="{kind}" name="{name}" aria-label="{label}" style="font-size:20px"></label></p>'
        cookie = next((c.strip().removeprefix("IDPSESSION=") for c in (self.headers.get("Cookie") or "").split(";") if c.strip().startswith("IDPSESSION=")), None)
        if "execution" not in q:
            cookie = secrets.token_hex(8); logins[cookie] = [1, threading.Lock(), True]
            return self.go("/idp?execution=e1s1", Set_Cookie=f"IDPSESSION={cookie}; path=/; HttpOnly")
        step = int(q["execution"].split("s")[1]); log.append(f"{self.command} step {step}")
        login = logins.get(cookie)
        if login:
            with login[1]:
                if login[2]:
                    if self.command == "GET":
                        if step == 1: return show("Uni-Anmeldung - Loading Session Information", send_itself("/idp?execution=e1s1"))
                        if step == 2: return show("Uni-Anmeldung", '<h2>Uni-Anmeldung</h2><form method="post" action="/idp?execution=e1s2">' + field("j_username", "Kennung") + field("j_password", "Passwort", "password") + '<button style="font-size:20px">Login</button></form>')
                        if step == 3: return show("Uni-Anmeldung", '<h2>Zweiter Faktor</h2><form method="post" action="/idp?execution=e1s3">' + field("code", "Code") + '<button style="font-size:20px">Weiter</button></form>')
                    if step == 1: return self.go("/idp?execution=e1s2")
                    if step == 2: return self.go("/idp?execution=e1s3" if form.get("j_username") == "ge12abc" and form.get("j_password") else "/idp?execution=e1s2")
                    if step == 3 and form.get("code"):
                        time.sleep(3)
                        login[2] = False
                        t = secrets.token_hex(8); tickets.add(t)
                        return show("Uni-Anmeldung - Saving Session Information", send_itself(f"{ROOT}/auth/shibboleth/index.php", "ticket", t))
        show("Uni-Anmeldung - Ungültige Anfrage", "<h4>Ungültige Anfrage</h4><p>Cookies sind deaktiviert, oder Sie waren zu lange inaktiv.</p>")

    def ajax(self, call, q):
        def fail(code): self.send(json.dumps([{"error": True, "exception": {"message": "…", "errorcode": code}}]), kind="application/json")
        if not self.is_in: return fail("servicerequireslogin")
        if q.get("sesskey") != "k3y": return fail("invalidsesskey")
        if call["methodname"] == "core_course_get_enrolled_courses_by_timeline_classification":
            data = {"courses": [{"id": i, "fullname": n.replace("&", "&amp;"), "shortname": s} for i, n, s, now in COURSES if now or call["args"]["classification"] == "all"], "nextoffset": 0}
        elif call["methodname"] == "core_courseformat_get_state":
            mine = [i for i, m in MODULES.items() if m[0] == int(call["args"]["courseid"])]
            data = json.dumps({"section": [{"id": "1", "title": "Allgemeines", "cmlist": [str(i) for i in mine]}],
                               "cm": [{"id": str(i), "name": MODULES[i][2], "module": MODULES[i][1], "uservisible": True, "url": module(i)} for i in mine]})
        else: return fail("servicenotavailable")
        self.send(json.dumps([{"error": False, "data": data}]), kind="application/json")


ThreadingHTTPServer(("", PORT), Moodle).serve_forever()
