import json, os, subprocess, sys
G = r"C:/Users/iib21/OneDrive - Imperial College London/Documents - RLAlab/Desktop/Godot_v4.7.2-stable_win64_console.exe"
P = r"C:/Users/iib21/AppData/Local/Temp/claude/s/213916441782/scratchpad/perf"
ROOT = r"C:/Users/iib21/Documents/GitRepo/SurviveTheSystem/survive-the-system-v-0.4"
engine, out = sys.argv[1], sys.argv[2]
runs = [tuple(map(int, a.split(":"))) for a in sys.argv[3:]]
def available_mb():
    r = subprocess.run(["powershell", "-NoProfile", "-Command", "(Get-Counter '\\Memory\\Available MBytes').CounterSamples.CookedValue"],
                       capture_output=True, text=True)
    return float(r.stdout.strip().split()[-1])
for S, N in runs:
    av = available_mb()
    if av < 2000:
        print("STOP: only %.0f MB available (2000 needed)" % av, flush=True)
        break
    env = dict(os.environ, ENGINE=engine, SIZE=str(S), N=str(N))
    try:
        r = subprocess.run([G, "--path", ROOT, "-s", P + "/perf.gd"], env=env, capture_output=True, text=True, timeout=300, errors="replace")
        line = [l for l in r.stdout.splitlines() if l.startswith("RESULT")]
        d = json.loads(line[0][7:]) if line else {"size": S, "n": N, "error": "no result, exit %s" % r.returncode}
    except subprocess.TimeoutExpired:
        d = {"size": S, "n": N, "error": "timeout"}
    open(P + "/" + out, "a").write(json.dumps(d) + "\n")
    print("S %4d N %7d  fps %5.1f  speed %4.2f  step %5.1f ms  frame med %5.1f p99 %6.1f max %6.1f  spikes %s  used %s MB, free %s  %s" % (
        S, N, d.get("fps", 0), d.get("speed", 0), d.get("step_ms", 0), d.get("frame_med_ms", 0), d.get("frame_p99_ms", 0),
        d.get("frame_max_ms", 0), d.get("spikes_3x", "-"), d.get("used_mb", "?"), d.get("free_mb_end", "?"), d.get("error", "")), flush=True)
    if "error" in d or (os.environ.get("STOP", "1") == "1" and d.get("speed", 0) < 2):
        break
