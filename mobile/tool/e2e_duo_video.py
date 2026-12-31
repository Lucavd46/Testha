"""Vidéo des deux téléphones côte à côte à partir des captures horodatées (rôle-secondes-étape.png)."""
import pathlib, re, subprocess, sys, tempfile

frames, out = pathlib.Path(sys.argv[1]), sys.argv[2]
shots = {"alice": {}, "bruno": {}}
for f in frames.glob("*.png"):
    m = re.match(r"(alice|bruno)-(\d+)-", f.name)
    if m and f.stat().st_size > 1000:
        shots[m[1]][int(m[2])] = f
start = max(min(s) for s in shots.values())
end = max(max(s) for s in shots.values())
with tempfile.TemporaryDirectory() as tmp:
    for side, s in shots.items():
        times, lines = sorted(s), []
        for t in range(start, end + 1, 2):
            f = s[max([x for x in times if x <= t] or [times[0]])]
            lines += [f"file '{f.resolve()}'", "duration 0.2"]
        pathlib.Path(tmp, side).write_text("\n".join(lines) + "\n")
    scale = "scale=360:800:force_original_aspect_ratio=decrease,pad=372:812:(ow-iw)/2:(oh-ih)/2:color=white,setsar=1"
    subprocess.run(["ffmpeg", "-v", "error", "-y"]
                   + sum((["-f", "concat", "-safe", "0", "-i", f"{tmp}/{r}"] for r in shots), [])
                   + ["-filter_complex", f"[0]{scale}[a];[1]{scale}[b];[a][b]hstack=inputs=2,fps=10,format=yuv420p", "-crf", "30", "-movflags", "+faststart", out], check=True)
print("vidéo :", out)
