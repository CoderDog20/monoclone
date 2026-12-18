"""Pictures made on this PC: stable-diffusion.cpp + Z-Image-Turbo with an abliterated Qwen3 4B text encoder.
Everything it needs is in the imagegen folder next to this file. Standard library only.

    available() -> bool
    MODEL = {"id": ..., "name": ...}
    generate(prompt, stop_requested=lambda: False) -> PNG bytes; raises RuntimeError with a short message

Runs on GPU 0 only: GPU 1 drives the monitors and has frozen this PC before.
"""
import fcntl, glob, json, os, signal, subprocess, tempfile, time, urllib.request

ROOT = os.environ.get("MONOCLONE_IMAGEGEN", os.path.join(os.path.dirname(os.path.abspath(__file__)), "imagegen"))
OLLAMA = os.environ.get("OLLAMA_URL", "http://127.0.0.1:11434")
MODEL = {"id": "z-image-turbo", "name": "Z-Image Turbo (this PC)"}

CLI = os.path.join(ROOT, "bin", "sd-cli")
WEIGHTS = {"--diffusion-model": "z_image_turbo-Q4_K.gguf",
           "--llm": "Huihui-Qwen3-4B-abliterated-v2.Q4_K_M.gguf",
           "--vae": "ae.safetensors"}
GPU = "0"
SIZE = 768           # 1024 also works but takes about 80% longer
STEPS = 8
NEED_MIB = 5500      # free memory wanted on the GPU before starting
TIMEOUT = 600        # seconds for one picture
BUSY_WAIT = 180      # seconds to wait for a chat reply to finish before giving up
MAX_PROMPT = 4000
STOPPED = "Stopped."

def available():
    return os.access(CLI, os.X_OK) and all(os.path.isfile(os.path.join(ROOT, "models", f)) for f in WEIGHTS.values())

def _check(stop_requested):
    if stop_requested(): raise RuntimeError(STOPPED)

def _free_mib():
    """Free memory on our GPU, or None if it cannot be read."""
    try:
        out = subprocess.run(["nvidia-smi", "-i", GPU, "--query-gpu=memory.free", "--format=csv,noheader,nounits"],
                             capture_output=True, text=True, timeout=20)
        return int(out.stdout.strip())
    except Exception: return None

def _runner_ticks():
    """CPU time used so far by each Ollama model process."""
    ticks = {}
    for path in glob.glob("/proc/[0-9]*/cmdline"):
        try:
            with open(path, "rb") as f: args = f.read().split(b"\0")
            if not (os.path.basename(args[0]) == b"llama-server" and b"ollama" in args[0]
                    or os.path.basename(args[0]) == b"ollama" and args[1:2] == [b"runner"]): continue
            with open(path[:-7] + "stat") as f: fields = f.read().rsplit(")", 1)[1].split()
            ticks[path] = int(fields[11]) + int(fields[12])
        except (OSError, IndexError, ValueError): continue
    return ticks

def _ollama_busy():
    """True while a model process is working (loading or writing a reply). An idle one uses almost no CPU."""
    before = _runner_ticks()
    time.sleep(1.5)
    after = _runner_ticks()
    return any(after[p] - before.get(p, 0) > os.sysconf("SC_CLK_TCK") * 0.15 for p in after)

def _ollama(path, body=None):
    req = urllib.request.Request(OLLAMA + path, data=None if body is None else json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=30) as r: return json.load(r)

def _loaded():
    try: models = _ollama("/api/ps").get("models") or []
    except Exception: return []
    return [m["name"] for m in sorted(models, key=lambda m: -(m.get("size_vram") or 0)) if m.get("size_vram")]

def _unload(name):
    # Ollama finishes any request already running on a model before it unloads it.
    for path in ("/api/generate", "/api/embed"):  # embedding models only answer the second
        try:
            _ollama(path, {"model": name, "keep_alive": 0})
            return
        except Exception: pass

def _enough():
    free = _free_mib()
    return free is None or free >= NEED_MIB

def _make_room(stop_requested):
    """Unload idle Ollama models, biggest first, only until the picture fits."""
    if _enough(): return
    deadline = time.time() + BUSY_WAIT
    while _ollama_busy():
        _check(stop_requested)
        if _enough(): return
        if time.time() > deadline: raise RuntimeError("The GPU is busy with a chat reply. Try again when it finishes.")
        time.sleep(2)
    for name in _loaded():
        _check(stop_requested)
        _unload(name)
        for _ in range(16):  # memory is returned a moment after the call
            if _enough(): return
            if name not in _loaded(): break
            time.sleep(0.5)
        time.sleep(1)
        if _enough(): return
    raise RuntimeError("The GPU is full, so there is no room to make a picture. Close other GPU apps and try again.")

def _run(prompt, out, log, stop_requested):
    cmd = [CLI]
    for flag, name in WEIGHTS.items(): cmd += [flag, os.path.join(ROOT, "models", name)]
    cmd += ["-p", prompt, "--cfg-scale", "1.0", "--steps", str(STEPS), "-W", str(SIZE), "-H", str(SIZE),
            "-s", "-1", "--offload-to-cpu", "--vae-tiling", "-o", out]
    env = dict(os.environ, GGML_VK_VISIBLE_DEVICES=GPU, LD_LIBRARY_PATH=os.path.dirname(CLI))
    with open(log, "wb") as f:
        proc = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=f, stderr=subprocess.STDOUT,
                                env=env, cwd=os.path.dirname(out), start_new_session=True)
        try:
            deadline = time.time() + TIMEOUT
            while proc.poll() is None:
                _check(stop_requested)
                if time.time() > deadline: raise RuntimeError("Making the picture took too long and was stopped.")
                time.sleep(0.5)
        finally:
            if proc.poll() is None:
                try: os.killpg(proc.pid, signal.SIGKILL)
                except ProcessLookupError: pass
                proc.wait()
    return proc.returncode

def _read(path):
    try:
        with open(path, "rb") as f: return f.read()
    except OSError: return b""

def generate(prompt, stop_requested=lambda: False):
    prompt = (prompt or "").replace("\0", "").strip()
    if not prompt: raise RuntimeError("Write what the picture should show.")
    if len(prompt) > MAX_PROMPT: raise RuntimeError("That description is too long (limit %d characters)." % MAX_PROMPT)
    if not available(): raise RuntimeError("Local picture making is not installed on this computer.")
    tmp = os.path.join(ROOT, "tmp")
    os.makedirs(tmp, exist_ok=True)
    with open(os.path.join(tmp, "lock"), "w") as lock:  # one picture at a time, across threads and processes
        while True:
            _check(stop_requested)
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError: time.sleep(0.5)
        with tempfile.TemporaryDirectory(dir=tmp) as work:
            out, log = os.path.join(work, "out.png"), os.path.join(work, "sd.log")
            for attempt in (1, 2):
                _make_room(stop_requested)
                code = _run(prompt, out, log, stop_requested)
                png = _read(out)
                if code == 0 and png.startswith(b"\x89PNG"): return png
                text = _read(log).decode("utf-8", "replace")
                with open(os.path.join(tmp, "last-error.log"), "w") as f: f.write(text[-20000:])
                low = text.lower()
                full = any(s in low for s in ("out of memory", "outofdevicememory", "failed to allocate", "allocation failed", "devicelost"))
                if not full or attempt == 2: break
                time.sleep(5)  # a chat model may have loaded in between
            if full: raise RuntimeError("The GPU ran out of memory while making the picture. Try again.")
            raise RuntimeError("The picture program failed (code %s). Details: %s" % (code, os.path.join(tmp, "last-error.log")))
