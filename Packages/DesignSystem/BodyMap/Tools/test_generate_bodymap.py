#!/usr/bin/env python3
"""python3 -m unittest discover -s Packages/DesignSystem/BodyMap/Tools -p 'test_*.py'"""
import re
import unittest

import generate_bodymap as bodymap

NUMBER = r"-?\d+(?:\.\d+)?"
PATH = re.compile(rf"^M {NUMBER} {NUMBER}(?: C(?: {NUMBER}){{6}})+ Z$")


def flatten(path, steps=8):
    values = [float(v) for v in re.findall(NUMBER, path)]
    points, current = [], (values[0], values[1])
    for i in range(2, len(values), 6):
        c1, c2, end = (values[i], values[i + 1]), (values[i + 2], values[i + 3]), (values[i + 4], values[i + 5])
        for step in range(1, steps + 1):
            t = step / steps
            points.append(tuple(
                (1 - t) ** 3 * a + 3 * (1 - t) ** 2 * t * b + 3 * (1 - t) * t ** 2 * c + t ** 3 * d
                for a, b, c, d in zip(current, c1, c2, end)
            ))
        current = end
    return points


def contains(polygon, point):
    x, y = point
    inside = False
    for (x1, y1), (x2, y2) in zip(polygon, polygon[1:] + polygon[:1]):
        if (y1 > y) != (y2 > y) and x < x1 + (y - y1) * (x2 - x1) / (y2 - y1):
            inside = not inside
    return inside


def shrink(polygon, amount):
    cx = sum(x for x, _ in polygon) / len(polygon)
    cy = sum(y for _, y in polygon) / len(polygon)
    result = []
    for x, y in polygon:
        distance = max(((x - cx) ** 2 + (y - cy) ** 2) ** 0.5, 1e-9)
        factor = max(0.0, 1 - amount / distance)
        result.append((cx + (x - cx) * factor, cy + (y - cy) * factor))
    return result


class BodyMapTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.document = bodymap.build()
        cls.silhouette = [flatten(p) for p in cls.document["silhouette"]]
        cls.shapes = {
            view: [(g["muscle"], flatten(p)) for g in cls.document[view] for p in g["paths"]]
            for view in bodymap.VIEWS
        }

    def test_every_muscle_is_drawn_and_only_taxonomy_muscles(self):
        drawn = {g["muscle"] for view in bodymap.VIEWS for g in self.document[view]}
        self.assertEqual(drawn, set(bodymap.MUSCLES))
        self.assertEqual(len(bodymap.MUSCLES), 19)
        for view in bodymap.VIEWS:
            muscles = [g["muscle"] for g in self.document[view]]
            self.assertEqual(len(muscles), len(set(muscles)))

    def test_paths_use_only_absolute_move_cubic_close(self):
        paths = self.document["silhouette"] + [p for v in bodymap.VIEWS for g in self.document[v] for p in g["paths"]]
        for path in paths:
            self.assertRegex(path, PATH)

    def test_everything_is_inside_the_view_box(self):
        polygons = self.silhouette + [polygon for view in self.shapes.values() for _, polygon in view]
        for polygon in polygons:
            for x, y in polygon:
                self.assertTrue(0 <= x <= bodymap.WIDTH and 0 <= y <= bodymap.HEIGHT, (x, y))

    def test_art_is_left_right_symmetric(self):
        for view, shapes in self.shapes.items():
            for muscle in {m for m, _ in shapes}:
                xs = [x for m, polygon in shapes if m == muscle for x, _ in polygon]
                self.assertAlmostEqual(min(xs) + max(xs), 2 * bodymap.CENTRE, delta=0.05, msg=f"{view} {muscle}")

    def test_muscles_do_not_overlap(self):
        for view, shapes in self.shapes.items():
            for i, (muscle_a, a) in enumerate(shapes):
                for j, (muscle_b, b) in enumerate(shapes):
                    if i != j:
                        hits = [p for p in a if contains(b, p)]
                        self.assertFalse(hits, f"{view}: {muscle_a} overlaps {muscle_b} at {hits[:2]}")

    def test_muscles_sit_on_the_silhouette(self):
        for view, shapes in self.shapes.items():
            for muscle, polygon in shapes:
                outside = [p for p in shrink(polygon, 1.5) if not any(contains(s, p) for s in self.silhouette)]
                self.assertFalse(outside, f"{view}: {muscle} leaves the silhouette at {outside[:2]}")

    def test_generated_files_are_current(self):
        for path, text in bodymap.outputs(self.document).items():
            self.assertEqual(path.read_text(encoding="utf-8"), text, path.name)


if __name__ == "__main__":
    unittest.main()
