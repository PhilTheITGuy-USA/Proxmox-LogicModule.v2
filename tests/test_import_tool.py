"""
Tests tools/import-modules.sh against a stand-in for LogicMonitor's import API, which checks each
request's LMv1 signature itself. Runs in bash 3.2, the version macOS has:

    docker compose -f tests/docker-compose.yml run --rm mac-tool

A curl shim sends the script's https://<portal>.logicmonitor.com requests to the stand-in, so the
script needs no test-only setting.
"""
import base64, hashlib, hmac, json, os, pathlib, re, shutil, subprocess, tempfile, threading, time
import http.server, urllib.parse

ROOT = pathlib.Path(__file__).resolve().parent.parent
TOOL = ROOT / "tools" / "import-modules.sh"
DIST = ROOT / "dist"
KEY = "aB3%s\\x41{=+$'\"}-_[~^9)!`k"     # characters printf, bash or curl could mangle
BEARER = "lmb_" + "Qm9+/=_-." * 20
KEYS = {"value": KEY}
REPLY = {}
SEEN = []


class Portal(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args): pass

    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        boundary = re.search(r"boundary=(\S+)", self.headers["Content-Type"])[1].encode()
        part = body.split(b"--" + boundary)[1]
        head, data = part[2:-2].split(b"\r\n\r\n", 1)
        path, _, query = self.path.partition("?")
        path = path.removeprefix("/santaba/rest")
        kind, _, auth = self.headers["Authorization"].partition(" ")
        if kind == "Bearer":
            good = auth in (BEARER, BEARER[4:])
        else:
            ident, sig, epoch = auth.split(":")
            digest = hmac.new(KEYS["value"].encode(), b"POST" + epoch.encode() + data + path.encode(), hashlib.sha256)
            good = (sig == base64.b64encode(digest.hexdigest().encode()).decode() and ident == "id123"
                    and abs(time.time() * 1000 - int(epoch)) < 60000)
        good = good and self.headers["X-Version"] == "3"
        name = json.loads(data)["name"]
        SEEN.append((name, path, query, head.decode()))
        code, text = REPLY.get(name, (200, "{}")) if good else (401, '{"errorMessage":"Authentication failed"}')
        # The portal takes one field per parameter and refuses a comma-separated list (2026-12-23).
        for field in urllib.parse.parse_qs(query).get("fieldsToPreserve", []):
            if field not in ("APPLIES_TO_SCRIPT", "DATAPOINT_ALERT_THRESHOLDS", "TAGS"):
                code, text = 400, '{"errorMessage":"Invalid enum value"}'
        self.send_response(code); self.end_headers(); self.wfile.write(text.encode())


def run(*args, tool=TOOL, folder=DIST, key=KEY, replies=None, **env):
    SEEN.clear(); REPLY.clear(); REPLY.update(replies or {})
    env = {**os.environ, "PATH": f"{shim}:{os.environ['PATH']}", "LM_PORTAL": "acme",
           "LM_ACCESS_ID": "id123", "LM_ACCESS_KEY": key, **env}
    argv = ["bash", str(tool), *args] + ([str(folder)] if folder else [])
    done = subprocess.run(argv, env=env, capture_output=True, text=True, stdin=subprocess.DEVNULL)
    return done.returncode, done.stdout + done.stderr


failures = 0
def check(label, ok, detail=""):
    global failures
    failures += not ok
    print(("PASS  " if ok else "FAILED  ") + label + ("" if ok else f"\n{detail}"))


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Portal)
threading.Thread(target=server.serve_forever, daemon=True).start()
tmp = pathlib.Path(tempfile.mkdtemp())
shim = tmp / "bin"; shim.mkdir()
(shim / "curl").write_text(f'''#!/usr/bin/env bash
printf '%s\\n' "$*" >> "{tmp}/argv"
args=()
for a in "$@"; do args+=("${{a/#https:\\/\\/acme.logicmonitor.com/http://127.0.0.1:{server.server_port}}}"); done
exec {shutil.which("curl")} "${{args[@]}}"
''')
(shim / "sleep").write_text("#!/usr/bin/env bash\n")
for f in shim.iterdir(): f.chmod(0o755)

kinds = {json.loads(f.read_text(encoding="utf-8"))["name"]: json.loads(f.read_text(encoding="utf-8"))["type"]
         for f in DIST.glob("*.json")}
ENDPOINT = {5: "/setting/propertyrules/importjson", 0: "/setting/datasources/importjson", 9: "/setting/topologysources/importjson"}
want = {(n, ENDPOINT[t]) for n, t in kinds.items()}
one = next(n for n, t in sorted(kinds.items()) if t == 0)

code, out = run()
check("every module goes to the endpoint of its type, signed",
      code == 0 and {s[:2] for s in SEEN} == want and len(SEEN) == len(want), out)
check("overwrites by default", all(s[2] == "handleConflict=FORCE_OVERWRITE" for s in SEEN), SEEN[:1])
check("the upload keeps its .json file name", all('.json"' in s[3] for s in SEEN), SEEN[:1])
order = [list(ENDPOINT.values()).index(s[1]) for s in SEEN]
check("PropertySources first, the TopologySource last", order == sorted(order) and set(order) == {0, 1, 2}, order)
check("the count covers every module", f"{len(kinds)} imported, 0 failed" in out, out)
argv = (tmp / "argv").read_text()
check("key and signature stay off the command line", KEY not in argv and "LMv1" not in argv)

code, out = run(folder=None)
check("dist/ is the default folder", code == 0 and len(SEEN) == len(want), out)
unzipped = tmp / "Proxmox-VE-v0"; (unzipped / "tools").mkdir(parents=True); (unzipped / "modules").mkdir()
shutil.copy(TOOL, unzipped / "tools"); [shutil.copy(f, unzipped / "modules") for f in DIST.glob("*.json")]
code, out = run(tool=unzipped / "tools" / TOOL.name, folder=None)
check("modules/ is the default folder in the release zip", code == 0 and len(SEEN) == len(want), out)
code, out = run("--preserve", "DATAPOINT_ALERT_THRESHOLDS,APPLIES_TO_SCRIPT")
check("--preserve sends each field on its own", code == 0 and
      SEEN[0][2] == "handleConflict=FORCE_OVERWRITE&fieldsToPreserve=DATAPOINT_ALERT_THRESHOLDS&fieldsToPreserve=APPLIES_TO_SCRIPT", out)
code, out = run("--preserve", "TAGS")
check("--preserve with one field", code == 0 and SEEN[0][2].endswith("&fieldsToPreserve=TAGS"), out)
code, out = run("--preserve", "TAGS,THRESHOLDS")
check("an unknown --preserve field stops before any request", code == 1 and not SEEN and "does not know THRESHOLDS" in out, out)
code, out = run(LM_PORTAL="https://acme.logicmonitor.com/santaba/")
check("a pasted portal address works", code == 0, out)
code, out = run(LM_PORTAL="evil.example.com")
check("another site is refused", code == 1 and not SEEN, out)

single = tmp / "single"; single.mkdir(); shutil.copy(DIST / f"{one}.json", single)
for length in (1, 48, 63, 64, 65, 100, 300):
    KEYS["value"] = (KEY * 20)[:length]
    code, out = run(folder=single, key=KEYS["value"])
    check(f"an LMv1 key of {length} characters", code == 0 and len(SEEN) == 1, out)
KEYS["value"] = KEY
code, out = run(folder=single, key=BEARER, LM_ACCESS_ID="")
check("a Bearer token with no Access ID", code == 0 and "a Bearer token" in out, out)
code, out = run(folder=single, key=BEARER)
check("a Bearer token is recognised although an Access ID was given", code == 0, out)
code, out = run(folder=single, key="Bearer " + BEARER[4:], LM_ACCESS_ID="")
check("a Bearer token without the lmb_ start, pasted with the word Bearer", code == 0, out)
code, out = run(folder=single, key='x"y', LM_ACCESS_ID="")
check("a Bearer token that would break curl's settings is refused", code == 1 and not SEEN, out)
argv = (tmp / "argv").read_text()
check("a Bearer token stays off the command line", BEARER[4:] not in argv)
typed = subprocess.run(["bash", str(TOOL), str(single)], input=f"acme\n\n{BEARER}\n", capture_output=True, text=True,
                       env={**{k: v for k, v in os.environ.items() if not k.startswith("LM_")}, "PATH": f"{shim}:{os.environ['PATH']}"})
check("the questions, answered with a Bearer token", typed.returncode == 0, typed.stdout + typed.stderr)
typed = subprocess.run(["bash", str(TOOL), str(single)], input=f"acme\nid123\n{KEY}\n", capture_output=True, text=True,
                       env={**{k: v for k, v in os.environ.items() if not k.startswith("LM_")}, "PATH": f"{shim}:{os.environ['PATH']}"})
check("the questions, answered with an LMv1 token", typed.returncode == 0, typed.stdout + typed.stderr)
code, out = run(key="wrong")
check("a refused token stops at the first module", code == 1 and len(SEEN) == 1 and "HTTP 401 Authentication failed" in out, out)
code, out = run(replies={one: (400, '{"errorMessage":"bad module"}')})
check("one failure is reported and the rest go on", code == 1 and len(SEEN) == len(want) and f"{one}: HTTP 400 bad module" in out and "by hand" in out, out)
code, out = run(replies={one: (200, '{"errorMessage":"no","errorCode":1}')})
check("an error inside HTTP 200 is a failure", code == 1 and f"FAILED    {one}" in out, out)
code, out = run(replies={one: (429, "{}")})
check("429 is tried three times", sum(s[0] == one for s in SEEN) == 3 and code == 1, out)

code, out = run(folder=ROOT / "modules")
check("the source modules/ folder is refused", code == 1 and not SEEN and "not a built module" in out, out)
spaced = tmp / "my modules; v2, new"; spaced.mkdir(); shutil.copy(DIST / f"{one}.json", spaced)
code, out = run(folder=spaced)
check("a folder name with spaces and punctuation", code == 0 and len(SEEN) == 1, out)
crlf = tmp / "crlf"; crlf.mkdir()
(crlf / f"{one}.json").write_bytes((DIST / f"{one}.json").read_bytes().replace(b"\r\n", b"\n").replace(b"\n", b"\r\n"))
code, out = run(folder=crlf)
check("Windows line endings", code == 0 and len(SEEN) == 1, out)
check("no temporary files left", not list(pathlib.Path(tempfile.gettempdir()).glob("lm-import.*")))

print("ALL PASSED" if not failures else f"{failures} FAILED")
raise SystemExit(bool(failures))
