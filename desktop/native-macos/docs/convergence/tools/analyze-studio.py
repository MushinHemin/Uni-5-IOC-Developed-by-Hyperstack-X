"""Build input-relative motion evidence and screenshot comparisons from a Studio run."""
import argparse
import csv
import json
import re
from pathlib import Path
from statistics import median

from PIL import Image, ImageChops, ImageDraw, ImageOps

SCENES = {
    "auth": ["A070"], "register": ["A070"], "home": ["A019", "A072", "A073", "A074"],
    "menu": ["A061"], "reaction": ["A095"],
}
CASES = {
    "auth-normal": (["auth-form"], ["show-register", "show-login"], 240),
    "auth-repeat": (["auth-form"], ["repeat-register-1", "repeat-login", "repeat-register-2", "reset-login"], 240),
    "home-normal": (["home-card-0", "home-card-1", "home-card-2", "home-status"], ["login-submit"], 950),
    "home-return": (["home-card-0", "home-card-1", "home-card-2", "home-status"], ["return-home"], 700),
    "menu-normal": (["message-menu"], ["open-menu", "close-menu"], 200),
    "menu-repeat": (["message-menu"], ["repeat-menu-1", "interrupt-menu", "repeat-menu-2", "reset-menu"], 200),
    "reaction-normal": (["reaction"], ["open-reaction", "close-reaction"], 200),
    "reaction-repeat": (["reaction"], ["repeat-reaction-1", "interrupt-reaction", "repeat-reaction-2", "reset-reaction"], 200),
}
AUDIT = dict(zip(
    ["auth-form", "home-card-0", "home-card-1", "home-card-2", "home-status", "message-menu", "reaction"],
    ["A070", "A019", "A072", "A073", "A074", "A061", "A095"],
))


def write_csv(path, fields, rows):
    with path.open("w", encoding="utf-8", newline="") as stream:
        writer = csv.DictWriter(stream, fields)
        writer.writeheader()
        writer.writerows(rows)


def read_json(path):
    return json.loads(path.read_text())


def marker(frame, window, quantum):
    # Sample the center of each optical clock cell after any uniform video scaling.
    with Image.open(frame) as source:
        image = source.convert("RGB")
    x_scale = image.width / window["width"]
    y = round((window["height"] - 9) * image.height / window["height"])
    pixels = [image.getpixel((round((43 + 6 * i) * x_scale), y)) for i in range(19)]
    levels = [sum(pixel) / 3 for pixel in pixels]
    if any(55 < level < 200 for level in levels):
        return None
    bits = [int(level >= 200) for level in levels]
    if bits[:4] != [1, 0, 1, 0]:
        return None
    return int("".join(map(str, bits[4:])), 2) * quantum


def video_frames(folder, trace, engine):
    if engine == "native":
        capture = read_json(folder / "capture.json")
        nominal = capture["nominal_fps"]
        sequence = [
            (folder / f"frame-{int(frame['index']):06d}.png", frame["actual_s"])
            for frame in capture["frames"]
        ]
        sequence.sort(key=lambda frame: frame[1])
    else:
        log = (folder / "decode.log").read_text(errors="replace")
        rate = re.search(r", ([\d.]+) fps, ([\d.]+) tbn", log)
        if not rate:
            raise ValueError("Web decode log must record fps and output time base")
        nominal = float(rate[1])
        time_base = float(rate[2])
        sequence = [(file, int(file.stem.split("-")[-1]) / time_base) for file in sorted(folder.glob("frame-*.png"))]
    result = []
    last = -1
    for file, pts in sequence:
        stamp = marker(file, trace["window"], trace["markerQuantumMs"])
        if stamp is not None and stamp >= last:
            result.append((file, pts, stamp))
            last = stamp
    distinct = sorted({stamp for _, _, stamp in result})
    gaps = [b - a for a, b in zip(distinct, distinct[1:])]
    pts = [frame[1] for frame in sequence]
    pts_gaps = sorted(1000 * (b - a) for a, b in zip(pts, pts[1:]))
    return result, {
        "nominal_fps": nominal, "video_frames": len(sequence), "decodable_clock_frames": len(result),
        "distinct_clock_stamps": len(distinct), "median_clock_step_ms": median(gaps) if gaps else None,
        "largest_clock_gap_ms": max(gaps, default=None),
        "pts_gap_p50_ms": median(pts_gaps) if pts_gaps else None,
        "pts_gap_p95_ms": pts_gaps[int((len(pts_gaps) - 1) * .95)] if pts_gaps else None,
    }


def thumbnail(file, window, remove_clock=False):
    with Image.open(file) as source:
        image = source.convert("RGB")
    if remove_clock:
        sx, sy = image.width / window["width"], image.height / window["height"]
        box = tuple(round(value) for value in (40 * sx, (window["height"] - 14) * sy,
                                                154 * sx, (window["height"] - 4) * sy))
        ImageDraw.Draw(image).rectangle(box, fill="black")
    image.thumbnail((590, 370), Image.Resampling.LANCZOS)
    return image


def comparison(web, native, window, title, destination):
    left = thumbnail(web, window, remove_clock=True)
    right = thumbnail(native, window, remove_clock=True)
    if left.size != right.size:
        raise ValueError("Web and Native screenshots must have matching dimensions")
    w, h = left.size
    difference = ImageChops.difference(left, right).convert("L")
    heatmap = ImageOps.colorize(difference.point(lambda p: min(p * 3, 255)),
                                "#101527", "#fff175", mid="#db440e")
    sheet = Image.new("RGB", (w * 3, h + 42), "#101527")
    draw = ImageDraw.Draw(sheet)
    draw.text((8, 6), title, fill="white")
    for index, (name, image) in enumerate(zip(("Web", "Native", "RGB difference x3"), (left, right, heatmap))):
        draw.text((8 + index * w, 24), name, fill="#bfdcff")
        sheet.paste(image, (index * w, 42))
    sheet.save(destination)


def trigger(trace, case, label):
    return next((r for r in trace["records"] if r["case"] == case and r["id"] == label
                 and r.get("type") == "input" and r.get("trigger")), None)


def plot(rows, limit, file, label):
    image = Image.new("RGB", (800, 370), "#101527")
    draw = ImageDraw.Draw(image)
    draw.text((12, 8), f"{label}   Web cyan   Native amber   0 ms = delivered input", fill="white")
    for index, (metric, low, high) in enumerate((("opacity", 0, 1.05), ("y", -3, 20), ("scale", .93, 1.04))):
        y = 30 + index * 110
        draw.text((12, y + 5), metric, fill="white")
        draw.rectangle((78, y, 778, y + 95), outline="#58617a")
        for engine, color in (("web", "#68ddff"), ("native", "#ffbd64")):
            points = [(78 + row["relative_ms"] * 700 / limit,
                       y + 95 - (row[metric] - low) * 95 / (high - low))
                      for row in rows if row["engine"] == engine and 0 <= row["relative_ms"] <= limit
                      and low <= row[metric] <= high]
            if len(points) > 1:
                draw.line(points, fill=color, width=2)
            for x_pos, y_pos in points:
                draw.ellipse((x_pos - 2, y_pos - 2, x_pos + 2, y_pos + 2), fill=color)
    draw.text((78, 352), "0 ms", fill="white")
    draw.text((728, 352), f"{limit} ms", fill="white")
    image.save(file)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("capture", type=Path, help="Studio run folder containing web/ and native/")
    parser.add_argument("frames", type=Path, help="Decoded frames in web/ and native/")
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    traces = {engine: read_json(args.capture / engine / f"{engine}-trace.json") for engine in ("web", "native")}
    web, native = traces["web"], traces["native"]
    if native.get("error") or native["window"] != web["window"] or native["theme"] != web["theme"]:
        raise ValueError("Completed captures need identical logical viewport and theme")
    args.output.mkdir(parents=True, exist_ok=True)
    frames, timing = {}, {}
    for engine, trace in traces.items():
        frames[engine], timing[engine] = video_frames(args.frames / engine, trace, engine)
    for scene, ids in SCENES.items():
        comparison(args.capture / "web" / f"{scene}.png", args.capture / "native" / f"{scene}.png",
                   web["window"], "/".join(ids) + "  " + scene, args.output / f"{scene}-comparison.png")
    index = []
    for case, (components, labels, duration) in CASES.items():
        for step, label in enumerate(labels):
            events = {engine: trigger(trace, case, label) for engine, trace in traces.items()}
            next_label = labels[step + 1] if step + 1 < len(labels) else None
            for target in components:
                rows, video_rows, keyframes = [], [], []
                for engine, trace in traces.items():
                    event = events[engine]
                    if event is None:
                        continue
                    zero = event["ms"]
                    following = trigger(trace, case, next_label) if next_label else None
                    end = min(zero + duration, following["ms"]) if following else zero + duration
                    for sample in trace["samples"]:
                        if sample["case"] == case and sample["id"] == target and zero - 40 <= sample["ms"] < end:
                            rows.append(dict(engine=engine, relative_ms=sample["ms"] - zero,
                                             **{name: sample[name] for name in ("opacity", "y", "scale", "active", "animationMs")}))
                    candidates = [(file, pts, stamp - zero) for file, pts, stamp in frames[engine] if zero - 75 <= stamp < end + 4]
                    video_rows.extend(dict(engine=engine, relative_ms=delta, video_pts_s=pts, frame=file.name)
                                      for file, pts, delta in candidates)
                prefix = f"{AUDIT[target]}-{case}-{label}"
                for relative in (0, duration // 3, duration - 16):
                    closest = {}
                    for engine in traces:
                        origin = events[engine]
                        if not origin:
                            continue
                        valid = [row for row in video_rows if row["engine"] == engine]
                        if valid:
                            item = min(valid, key=lambda row: abs(row["relative_ms"] - relative))
                            if abs(item["relative_ms"] - relative) <= 45:
                                closest[engine] = item
                    if closest.keys() == traces.keys():
                        file = f"{prefix}-at-{relative:03}.png"
                        source = {engine: args.frames / engine / closest[engine]["frame"] for engine in traces}
                        label_text = " / ".join(f"{engine} {closest[engine]['relative_ms']:.1f} ms" for engine in traces)
                        comparison(source["web"], source["native"], web["window"], label_text, args.output / file)
                        keyframes.append(file)
                write_csv(args.output / f"{prefix}-motion.csv", ["engine", "relative_ms", "opacity", "y", "scale", "active", "animationMs"], rows)
                write_csv(args.output / f"{prefix}-frames.csv", ["engine", "relative_ms", "video_pts_s", "frame"], video_rows)
                plot(rows, duration, args.output / f"{prefix}-trajectory.png", prefix)
                index.append({"id": AUDIT[target], "case": case, "input": label, "triggers": events,
                              "artifact_prefix": prefix, "selected_frames": keyframes,
                              "status": "evidence-only", "missing_trigger": [e for e in events if events[e] is None]})
    (args.output / "studio-evidence.json").write_text(json.dumps({
        "viewport": web["window"], "theme": web["theme"], "recording": timing, "marker_quantum_ms": web["markerQuantumMs"],
        "limitations": ["Recording cadence and clock updates limit temporal resolution.",
                        "A clock or video gap alone does not establish a compositor dropped frame.",
                        "Native trajectory measures view modifier values, Web trajectory measures computed CSS.",
                        "No image metric sets an acceptance status."],
        "cases": index,
    }, indent=2) + "\n")


if __name__ == "__main__":
    main()
