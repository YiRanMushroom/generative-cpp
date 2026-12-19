"""Minimal clangd session on the gcpp example: open main.cpp, check diagnostics,
rebuild after touching geo.cppm, edit main.cpp, check diagnostics again, then close and
reopen main.cpp (it runs native code: closing it once asserted in clangd's native watcher, t237).
usage: clangd_check.py <clangd.exe> <example src dir> <build dir>"""
import json, os, pathlib, subprocess, sys, threading, time, queue

clangd, src, build = sys.argv[1:4]
main = pathlib.Path(src, "main.cpp").resolve()
uri = main.as_uri()
p = subprocess.Popen([clangd, "--experimental-modules-support", f"--compile-commands-dir={build}",
                      "--log=error", "--pretty"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                     stderr=open(os.path.join(build, "clangd-stderr.log"), "wb"))
q = queue.Queue()

def reader():
    f = p.stdout
    while True:
        hdr = {}
        while True:
            line = f.readline()
            if not line:
                return
            line = line.decode().strip()
            if not line:
                break
            k, v = line.split(":", 1)
            hdr[k.lower()] = v.strip()
        q.put(json.loads(f.read(int(hdr["content-length"]))))

threading.Thread(target=reader, daemon=True).start()
nid = 0

def send(method, params, req=False):
    global nid
    msg = {"jsonrpc": "2.0", "method": method, "params": params}
    if req:
        nid += 1
        msg["id"] = nid
    b = json.dumps(msg).encode()
    p.stdin.write(b"Content-Length: %d\r\n\r\n" % len(b) + b)
    p.stdin.flush()

def diags(version, timeout=300):
    end = time.time() + timeout
    while time.time() < end:
        if p.poll() is not None and q.empty():   # clangd died: no diagnostics will come
            return None
        try:
            m = q.get(timeout=5)
        except queue.Empty:
            continue
        if m.get("method") == "textDocument/publishDiagnostics" and m["params"]["uri"].lower() == uri.lower():
            v = m["params"].get("version")
            if v is None or v >= version:
                return m["params"]["diagnostics"]
    return None

def show(label, d):
    if d is None:
        print(f"{label}: TIMEOUT"); return False
    errs = [x for x in d if x.get("severity", 1) == 1]
    print(f"{label}: {len(d)} diagnostics, {len(errs)} errors")
    for x in d[:10]:
        print(f"   L{x['range']['start']['line']+1}: [{x.get('severity')}] {x['message'][:200]}")
    return not errs

send("initialize", {"processId": os.getpid(), "rootUri": pathlib.Path(src).resolve().as_uri(),
                    "capabilities": {"textDocument": {"publishDiagnostics": {"versionSupport": True}}}}, True)
send("initialized", {})
text = main.read_text()
send("textDocument/didOpen", {"textDocument": {"uri": uri, "languageId": "cpp", "version": 1, "text": text}})
ok = show("open", diags(1))

# Rebuild after a change to the module interface's timestamp.
geo = pathlib.Path(src, "geo.cppm")
os.utime(geo, None)
r = subprocess.run(["cmake", "--build", build], capture_output=True, text=True)
print(f"rebuild rc={r.returncode}")
if r.returncode:   # say why, so a failure is diagnosed from the log (main 2026-12-14)
    print("rebuild output (last 40 lines):\n" + "\n".join((r.stdout + r.stderr).splitlines()[-40:]))
ok &= r.returncode == 0

text2 = text + "\n// edited\nstatic int clangd_check_edit = 1;\n"
send("textDocument/didChange", {"textDocument": {"uri": uri, "version": 2}, "contentChanges": [{"text": text2}]})
ok &= show("after rebuild + edit", diags(2))

# Close and reopen: closing a file that ran native code drops its native dependencies.
try:
    send("textDocument/didClose", {"textDocument": {"uri": uri}})
    send("textDocument/didOpen", {"textDocument": {"uri": uri, "languageId": "cpp", "version": 3, "text": text}})
    ok &= show("close + reopen", diags(3))
except OSError as e:
    print(f"close + reopen: clangd gone ({e})"); ok = False
if p.poll() is not None:
    print(f"clangd exited with {p.returncode} after close; clangd-stderr.log:")
    print(pathlib.Path(build, "clangd-stderr.log").read_text(errors="replace")[-2000:])
    ok = False

try:
    send("shutdown", None, True)
    send("exit", None)
except OSError:
    pass
try:
    p.wait(timeout=20)
except subprocess.TimeoutExpired:
    p.kill()
try:
    p.stdin.close()
except OSError:
    pass
print("clangd-check=" + ("ok" if ok else "FAIL"))
