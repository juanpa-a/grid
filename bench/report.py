#!/usr/bin/env python3
"""Turns the logs of one or more runs into numbers. usage: report.py <folder>..."""
import statistics
import sys
from collections import defaultdict


def lines(path):
    with open(path) as file:
        return [line.split() for line in file if line.strip()]


def read(folder, out):
    events = [(int(t), *what) for t, *what in lines(f"{folder}/events.txt")]
    cost = [tuple(map(int, row)) for row in lines(f"{folder}/cost.txt")]
    apps = {int(row[0]): row[1] if len(row) > 1 else "" for row in lines(f"{folder}/apps.txt")}
    rows = lines(f"{folder}/screen.txt")
    launch = int(rows[0][0])
    screen = []
    for time, front, *windows in rows[1:]:
        windows = [tuple(map(int, window.split(":"))) for window in windows]
        screen.append((int(time), int(front[6:]), windows))
    grid = {pid for _, _, windows in screen for pid, layer, _ in windows if layer != 0 and pid not in apps}
    normal = lambda windows: [w for w in windows if w[1] == 0 and w[0] in apps]
    slides = lambda windows: any(w[0] in grid and w[1] == 19 for w in windows)
    panels = lambda windows: any(w[0] in grid and w[1] == 101 for w in windows)

    def spent(start, end, column=1):
        inside = [row for row in cost if start <= row[0] <= end]
        return inside[-1][column] - inside[0][column] if len(inside) > 1 else 0

    def until(start, end, test):
        for time, front, windows in screen:
            if start <= time < end and test(front, windows):
                return (time - start) / 1e6
        return None

    def at(time):
        return next((s for s in reversed(screen) if s[0] <= time), None)

    ready = next(e[0] for e in events if e[1] == "ready")
    out["launch (ms)"].append((ready - launch) / 1e6)
    times = {name: next(e[0] for e in events if e[1] == name) for name in ("idle-begin", "idle-end")}
    span = times["idle-end"] - times["idle-begin"]
    out["idle CPU (% of a core)"].append(spent(times["idle-begin"], times["idle-end"]) / span * 100)
    footprint = [row[3] for row in cost if times["idle-begin"] <= row[0] <= times["idle-end"]]
    out["memory idle (MB)"].append(statistics.median(footprint) / 1e6)
    out["memory peak (MB)"].append(cost[-1][4] / 1e6)

    for event in events:
        time, name = event[0], event[1]
        if name == "key":
            end = time + 1_200_000_000
            final = at(end)
            wanted = {w[2] for w in normal(final[2])}
            before = {w[2] for w in normal(at(time)[2])}
            if wanted == before:
                out["switches that did nothing"].append(1)
                continue
            first = normal(final[2])[0][0] if normal(final[2]) else None
            out["switch: first change on screen (ms)"].append(until(
                time, end, lambda f, w: slides(w) or {x[2] for x in normal(w)} != before))
            out["switch: windows and focus in place (ms)"].append(until(
                time, end, lambda f, w: {x[2] for x in normal(w)} == wanted and f == final[1]
                and normal(w) and normal(w)[0][0] == first))
            slid = until(time, end, lambda f, w: slides(w))
            out["switch: slides (%)"].append(100 if slid is not None else 0)
            if slid is not None:
                shown = time + int(slid * 1e6)
                gone = until(shown, end, lambda f, w: not slides(w))
                if gone is not None:
                    out["switch: all done (ms)"].append(slid + gone)
            old, new = at(time)[1], final[1]
            strays = {f for t, f, _ in screen if time <= t < end} - {old, new}
            out["switch: focus went through another app (%)"].append(100 if strays else 0)
            out["switch: CPU of Grid (ms)"].append(spent(time - 80_000_000, end) / 1e6)
            out["switch: energy of Grid (mJ)"].append(spent(time - 80_000_000, end, 2) / 1e6)
        elif name == "tab":
            before = at(time - 100_000_000)
            old = normal(before[2])[0][2] if normal(before[2]) else None
            out["cmd tab: other window in front (ms)"].append(until(
                time - 60_000_000, time + 600_000_000, lambda f, w: normal(w) and normal(w)[0][2] != old))
        elif name == "panel-open":
            out["panel: on screen (ms)"].append(until(time, time + 500_000_000, lambda f, w: panels(w)))


def main():
    out = defaultdict(list)
    for folder in sys.argv[1:]:
        read(folder, out)
    print(f"{'':46}{'median':>9}{'p90':>9}{'n':>5}{'missed':>8}")
    for name, values in out.items():
        good = sorted(v for v in values if v is not None)
        if not good:
            print(f"{name:46}{'-':>9}{'-':>9}{0:5}{len(values):8}")
            continue
        mean = "(%)" in name
        middle = statistics.mean(good) if mean else statistics.median(good)
        p90 = good[min(len(good) - 1, int(len(good) * 0.9))]
        print(f"{name:46}{middle:9.2f}{p90:9.2f}{len(good):5}{len(values) - len(good):8}")


main()
