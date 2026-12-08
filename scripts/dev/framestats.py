#!/usr/bin/env python3
"""Summarise `adb shell dumpsys gfxinfo <pkg> framestats` output (read from a file or stdin).

    python3 framestats.py dump.txt [label]

Prints the frame count, frames past their deadline, p50 / p95 / max of the frame time, and the
slowest frames split into stages (ms): input, animation (Compose recomposition runs here),
layout, draw (recording), sync, gpu (render thread: issue + swap).
Only standard library; used by the perf sessions of `scripts/dev/fp`.
"""
import sys


def frames(text):
    rows, header = [], None
    for line in text.splitlines():
        line = line.strip().rstrip(",")
        if line.startswith("Flags,"):
            header = line.split(",")
            continue
        if header and line and line[0].isdigit():
            parts = line.split(",")
            if len(parts) >= len(header):
                rows.append({h: int(parts[i]) for i, h in enumerate(header) if h})
    return rows


def pct(values, p):
    if not values:
        return 0.0
    v = sorted(values)
    return v[min(len(v) - 1, int(round(p / 100.0 * (len(v) - 1))))]


def main():
    path = sys.argv[1] if len(sys.argv) > 1 and sys.argv[1] != "-" else None
    label = sys.argv[2] if len(sys.argv) > 2 else (path or "stdin")
    text = open(path).read() if path else sys.stdin.read()
    ms = 1e-6
    rows = [r for r in frames(text) if r.get("IntendedVsync", 0) > 0 and r.get("FrameCompleted", 0) > 0]
    if not rows:
        print(f"{label}: no frames")
        return
    total = [(r["FrameCompleted"] - r["IntendedVsync"]) * ms for r in rows]
    late = [r for r in rows if r.get("FrameDeadline", 0) and r["FrameCompleted"] > r["FrameDeadline"]]
    ui = [(r["SyncQueued"] - r["IntendedVsync"]) * ms for r in rows]
    print(
        f"{label}: {len(rows)} frames, past deadline {len(late)} ({100.0 * len(late) / len(rows):.1f}%), "
        f"total p50 {pct(total, 50):.1f} p95 {pct(total, 95):.1f} max {max(total):.1f} ms, "
        f"ui p95 {pct(ui, 95):.1f} max {max(ui):.1f} ms"
    )
    worst = sorted(rows, key=lambda r: r["FrameCompleted"] - r["IntendedVsync"], reverse=True)[:5]
    t0 = rows[0]["IntendedVsync"]
    for r in worst:
        def d(a, b):
            return (r[b] - r[a]) * ms
        print(
            "  @%6.0f ms total %5.1f | input %4.1f anim %5.1f layout %5.1f draw %4.1f sync %4.1f gpu %5.1f%s"
            % (
                (r["IntendedVsync"] - t0) * ms,
                d("IntendedVsync", "FrameCompleted"),
                d("HandleInputStart", "AnimationStart"),
                d("AnimationStart", "PerformTraversalsStart"),
                d("PerformTraversalsStart", "DrawStart"),
                d("DrawStart", "SyncQueued"),
                d("SyncStart", "IssueDrawCommandsStart"),
                d("IssueDrawCommandsStart", "FrameCompleted"),
                "  flags=%d" % r["Flags"] if r.get("Flags") else "",
            )
        )


if __name__ == "__main__":
    main()
