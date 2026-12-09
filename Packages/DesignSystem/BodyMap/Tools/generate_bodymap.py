#!/usr/bin/env python3
"""Original OpenStrain body-map art: front and back figures, one path group per muscle.

    python3 Packages/DesignSystem/BodyMap/Tools/generate_bodymap.py           # regenerate
    python3 Packages/DesignSystem/BodyMap/Tools/generate_bodymap.py --check   # fail if stale
    python3 Packages/DesignSystem/BodyMap/Tools/generate_bodymap.py --preview out.svg  # heat-coloured proof sheet

The art is drawn here, by hand, as outline points on a 200 x 400 canvas (no third-party
artwork). Shapes are drawn for the viewer's left half and mirrored about x = 100; shapes in
CENTRAL lists are drawn whole. Every outline becomes a closed Catmull-Rom spline, emitted
with absolute M / C / Z commands only, so the SwiftUI renderer needs a three-command parser.

Outputs:
    Resources/BodyMap/bodymap.json   bundled path strings (what the app renders)
    BodyMap/Art/bodymap_{front,back}.svg   the same art as plain SVG, <g id="muscle"> per muscle
"""
import argparse
import json
import sys
from pathlib import Path

TOOLS = Path(__file__).resolve().parent
PACKAGE = TOOLS.parent.parent
JSON_OUT = PACKAGE / "Resources" / "BodyMap" / "bodymap.json"
ART = TOOLS.parent / "Art"
WIDTH, HEIGHT, CENTRE = 200, 400, 100
VERSION = 1

MUSCLES = [
    "chest", "front_delts", "side_delts", "rear_delts", "biceps", "triceps", "forearms",
    "upper_back", "lats", "lower_back", "abs", "obliques", "glutes", "quads", "hamstrings",
    "adductors", "abductors", "calves", "neck",
]

UPPER_ARM = [(55.5, 109.5), (62.5, 107.5), (66.5, 113), (66.5, 128), (63.5, 143), (57.5, 147), (53, 139),
             (52.3, 123)]
FOREARM = [(49, 152), (60, 151), (62, 160), (58, 180), (52, 206), (43, 205), (43, 185), (44.5, 165)]
DELT_OUTER = [(61, 75.5), (56, 78.5), (52.5, 85), (51.8, 93), (53.5, 101), (56.5, 103), (57.5, 96), (58, 88),
              (60, 81)]
DELT_INNER = [(63.5, 75.5), (69, 75.8), (74.5, 77.5), (73.5, 84), (70.5, 92), (66, 99), (60, 104.5), (59.5, 97),
              (60.5, 89), (62, 81.5)]

SILHOUETTE_MIRRORED = [
    [(62, 73), (54, 78), (50.5, 90), (51, 110), (50, 130), (46.5, 150), (42, 166), (41.5, 190), (41, 207),
     (51.5, 209), (58, 185), (62, 162), (62, 152), (66, 135), (69.5, 115), (70, 100), (68, 84)],
    [(41, 206), (38, 216), (37.5, 228), (40, 240), (45, 243), (50, 236), (52, 222), (51.5, 208)],
    [(69, 186), (66.8, 198), (67, 215), (68.5, 245), (71, 275), (73, 292), (71, 310), (70, 326), (73, 348),
     (78, 368), (76.5, 380), (70.5, 388), (72.5, 392.5), (88.5, 392.5), (89.5, 384), (88, 370), (91, 345),
     (92.5, 322), (91, 300), (91.5, 285), (94, 255), (98, 222), (100.5, 206), (100, 186)],
]
SILHOUETTE_HALF_TORSO = [(91, 50), (90.5, 60), (83, 64.5), (74, 69.5), (62, 73.5), (56, 84), (66, 100), (71, 112), (73, 135),
                         (75, 158), (71, 176), (66.5, 196), (68, 215)]
HEAD = {"centre": (100, 31), "rx": 16.5, "ry": 22.5}

FRONT_MIRRORED = {
    "upper_back": [[(91, 63.5), (90.5, 69.5), (84, 72.5), (77, 74), (79.5, 71.2), (85.5, 68)]],
    "side_delts": [DELT_OUTER],
    "front_delts": [DELT_INNER],
    "chest": [[(77, 78), (97, 79), (98, 100), (97, 114), (88, 119), (78, 116), (71, 107), (70, 98), (74, 87)]],
    "biceps": [UPPER_ARM],
    "forearms": [FOREARM],
    "abs": [
        [(89.5, 122), (98, 122), (98, 131), (89.5, 131)],
        [(89.5, 134.5), (98, 134.5), (98, 143.5), (89.5, 143.5)],
        [(89.5, 147), (98, 147), (98, 155.5), (89.5, 155.5)],
        [(89.5, 161.5), (98, 161.5), (98, 175), (98, 189), (95, 185), (90.5, 172)],
    ],
    "obliques": [[(76, 120), (86, 124), (87, 150), (88, 170), (84, 178), (77.5, 170), (75.5, 155), (74.5, 138)]],
    "abductors": [[(71.5, 179), (76.5, 175.5), (79, 182), (75, 196), (70.8, 203.5), (69.3, 196), (70, 187)]],
    "quads": [[(80.5, 192), (84, 200), (87, 225), (88.5, 255), (88, 280), (81, 288), (75, 284), (71, 262),
               (69.3, 235), (71, 214), (76, 202)]],
    "adductors": [[(87.5, 197), (93, 201), (98, 209), (97.5, 226), (94.5, 246), (91.5, 260), (90.3, 246),
                   (89.3, 226), (88, 209)]],
    "calves": [[(75, 300), (86, 298), (90, 310), (90, 330), (87, 355), (83, 366), (79, 366), (75, 350),
                (72, 328), (72, 312)]],
}
FRONT_CENTRAL = {
    "neck": [[(94, 55), (106, 55), (107.5, 65.5), (100, 70), (92.5, 65.5)]],
}

BACK_MIRRORED = {
    "upper_back": [[(98.8, 68), (92, 67), (82, 68.8), (73, 72.2), (78.5, 80), (90, 92), (96, 112),
                    (98.8, 128), (99, 110), (99, 88)]],
    "side_delts": [DELT_OUTER],
    "rear_delts": [DELT_INNER],
    "lats": [[(71.5, 106), (77, 89), (88, 96), (93, 116), (93, 140), (92.5, 160), (87, 170), (79, 162),
              (76, 142), (73.5, 122)]],
    "lower_back": [[(99, 136), (95, 139.5), (94.5, 160), (90.5, 171), (90, 178), (99, 182.5)]],
    "obliques": [[(76.5, 164), (81, 166.5), (86.5, 172.5), (86, 177.5), (80, 177), (75.5, 176.5), (75, 170)]],
    "triceps": [UPPER_ARM],
    "forearms": [FOREARM],
    "abductors": [[(70, 186), (75, 180), (84, 180.5), (88, 183.5), (80, 186), (73.5, 190.5), (69.5, 196.5)]],
    "glutes": [[(98, 190.5), (88, 187.5), (77, 190), (70, 200), (69.5, 213), (76, 223), (88, 225), (97, 219),
                (98.5, 206)]],
    "hamstrings": [[(73, 229), (86, 230), (88.5, 250), (88, 275), (85, 288), (77, 288), (73, 276), (70.5, 250)]],
    "adductors": [[(89.5, 230), (95.5, 227), (95.5, 238), (93, 254), (91.3, 263), (90.8, 250), (90.2, 238)]],
    "calves": [[(74, 298), (87, 297), (91, 310), (91, 328), (87, 344), (84, 352), (79, 352), (74, 342),
                (71, 326), (71.5, 310)]],
}
BACK_CENTRAL = {
    "neck": [[(92.5, 50), (107.5, 50), (107.5, 61), (100, 63), (92.5, 61)]],
}


def mirror(points):
    return [(2 * CENTRE - x, y) for x, y in reversed(points)]


def spline(points, tension=1.0):
    """Closed Catmull-Rom spline through points as cubic Bezier segments [(c1, c2, end), ...]."""
    n = len(points)
    segments = []
    for i in range(n):
        p0, p1, p2, p3 = points[i - 1], points[i], points[(i + 1) % n], points[(i + 2) % n]
        c1 = (p1[0] + (p2[0] - p0[0]) * tension / 6, p1[1] + (p2[1] - p0[1]) * tension / 6)
        c2 = (p2[0] - (p3[0] - p1[0]) * tension / 6, p2[1] - (p3[1] - p1[1]) * tension / 6)
        segments.append((c1, c2, p2))
    return points[0], segments


def fmt(value):
    return f"{round(value, 2):g}"


def path_string(points, tension=1.0):
    start, segments = spline(points, tension)
    parts = [f"M {fmt(start[0])} {fmt(start[1])}"]
    for c1, c2, end in segments:
        parts.append("C " + " ".join(fmt(v) for v in (*c1, *c2, *end)))
    return " ".join(parts) + " Z"


def ellipse_points(centre, rx, ry):
    k = 0.5522847498
    cx, cy = centre
    return (
        f"M {fmt(cx)} {fmt(cy - ry)} "
        f"C {fmt(cx + k * rx)} {fmt(cy - ry)} {fmt(cx + rx)} {fmt(cy - k * ry)} {fmt(cx + rx)} {fmt(cy)} "
        f"C {fmt(cx + rx)} {fmt(cy + k * ry)} {fmt(cx + k * rx)} {fmt(cy + ry)} {fmt(cx)} {fmt(cy + ry)} "
        f"C {fmt(cx - k * rx)} {fmt(cy + ry)} {fmt(cx - rx)} {fmt(cy + k * ry)} {fmt(cx - rx)} {fmt(cy)} "
        f"C {fmt(cx - rx)} {fmt(cy - k * ry)} {fmt(cx - k * rx)} {fmt(cy - ry)} {fmt(cx)} {fmt(cy - ry)} Z"
    )


def outlines(mirrored, central):
    """{muscle: [point lists]} in MUSCLES order, viewer's-left shape first, then its mirror image."""
    result = {}
    for muscle in MUSCLES:
        shapes = [s for shape in mirrored.get(muscle, []) for s in (shape, mirror(shape))]
        shapes += central.get(muscle, [])
        if shapes:
            result[muscle] = shapes
    return result


def silhouette_paths():
    paths = [ellipse_points(**HEAD), path_string(SILHOUETTE_HALF_TORSO + mirror(SILHOUETTE_HALF_TORSO), 0.8)]
    for shape in SILHOUETTE_MIRRORED:
        paths += [path_string(shape, 0.8), path_string(mirror(shape), 0.8)]
    return paths


VIEWS = {
    "front": outlines(FRONT_MIRRORED, FRONT_CENTRAL),
    "back": outlines(BACK_MIRRORED, BACK_CENTRAL),
}


def build():
    document = {
        "version": VERSION,
        "view_box": [0, 0, WIDTH, HEIGHT],
        "commands": "MCZ",
        "silhouette": silhouette_paths(),
    }
    for view, shapes in VIEWS.items():
        document[view] = [{"muscle": m, "paths": [path_string(p) for p in pts]} for m, pts in shapes.items()]
    return document


def render_json(document):
    return json.dumps(document, indent=1) + "\n"


def render_svg(document, view, fills=None, background=None):
    fills = fills or {}
    lines = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {WIDTH} {HEIGHT}" width="{WIDTH}" '
             f'height="{HEIGHT}">', f"  <title>OpenStrain body map ({view})</title>"]
    if background:
        lines.append(f'  <rect width="{WIDTH}" height="{HEIGHT}" fill="{background}"/>')
    lines.append('  <g id="silhouette" fill="#2B303B">')
    lines += [f'    <path d="{d}"/>' for d in document["silhouette"]]
    lines.append("  </g>")
    for group in document[view]:
        fill = fills.get(group["muscle"], "#596273")
        lines.append(f'  <g id="{group["muscle"]}" fill="{fill}" stroke="#171A21" stroke-width="0.6">')
        lines += [f'    <path d="{d}"/>' for d in group["paths"]]
        lines.append("  </g>")
    lines.append("</svg>")
    return "\n".join(lines) + "\n"


def render_preview(document):
    scale = ["#3B4252", "#2E7D5B", "#9BC53D", "#F2C14E", "#F08A4B", "#E4572E"]
    fills = {m: scale[1 + i % 5] for i, m in enumerate(MUSCLES)}
    lines = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {2 * WIDTH} {HEIGHT}" width="{4 * WIDTH}" '
             f'height="{2 * HEIGHT}">', f'<rect width="{2 * WIDTH}" height="{HEIGHT}" fill="#0F1115"/>']
    for index, view in enumerate(VIEWS):
        body = render_svg(document, view, fills).split("\n")[2:-2]
        lines.append(f'<g transform="translate({index * WIDTH} 0)">')
        lines += body
        lines.append("</g>")
    lines.append("</svg>")
    return "\n".join(lines) + "\n"


def outputs(document):
    return {
        JSON_OUT: render_json(document),
        ART / "bodymap_front.svg": render_svg(document, "front"),
        ART / "bodymap_back.svg": render_svg(document, "back"),
    }


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--check", action="store_true", help="exit 1 if any generated file is stale")
    parser.add_argument("--preview", metavar="SVG", help="also write a heat-coloured front+back proof sheet")
    args = parser.parse_args(argv)
    document = build()
    stale = []
    for path, text in outputs(document).items():
        if args.check:
            if not path.exists() or path.read_text(encoding="utf-8") != text:
                stale.append(path.name)
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text, encoding="utf-8")
    if args.preview:
        Path(args.preview).write_text(render_preview(document), encoding="utf-8")
    if stale:
        sys.stderr.write(f"error: stale: {', '.join(stale)}; rerun {Path(__file__).name}\n")
        return 1
    counts = {view: sum(len(g["paths"]) for g in document[view]) for view in VIEWS}
    sys.stdout.write(f"body map v{VERSION}: front {counts['front']} paths, back {counts['back']} paths\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
