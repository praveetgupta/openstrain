#!/usr/bin/env python3
"""python3 -m unittest discover -s Packages/ExerciseLibrary/Tools -p 'test_*.py'"""
import copy
import json
import unittest

import convert_free_exercise_db as conv


class ConversionTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.sources = conv.load_json(conv.VENDOR / "exercises.json")
        cls.rules = conv.load_json(conv.TOOLS / "conversion_rules.json")
        cls.library = conv.build()
        cls.by_id = {e["id"]: e for e in cls.library["exercises"]}

    def muscles(self, exercise_id):
        exercise = self.by_id[exercise_id]
        return exercise["primary_muscles"], exercise["secondary_muscles"]

    def test_every_dataset_muscle_string_is_mapped(self):
        strings = {m for s in self.sources for m in s["primaryMuscles"] + s["secondaryMuscles"]}
        self.assertEqual(strings - set(self.rules["muscle_map"]), {"shoulders"})
        self.assertEqual(len(strings), 17)

    def test_taxonomy_is_the_19_spec_muscles_and_each_has_primary_exercises(self):
        self.assertEqual(len(self.library["muscles"]), 19)
        self.assertEqual(len(set(self.library["muscles"])), 19)
        primary = {m for e in self.library["exercises"] for m in e["primary_muscles"]}
        self.assertEqual(primary, set(self.library["muscles"]))

    def test_no_exercise_is_lost_and_ids_are_stable(self):
        self.assertEqual({s["id"] for s in self.sources}, set(self.by_id))

    def test_muscles_are_disjoint_and_unique(self):
        for exercise in self.library["exercises"]:
            primary, secondary = exercise["primary_muscles"], exercise["secondary_muscles"]
            self.assertTrue(primary, exercise["id"])
            self.assertEqual(len(set(primary + secondary)), len(primary + secondary), exercise["id"])

    def test_known_lifts_map_to_expected_muscles(self):
        self.assertEqual(self.muscles("Barbell_Bench_Press_-_Medium_Grip"), (["chest"], ["triceps", "front_delts"]))
        self.assertEqual(self.muscles("Side_Lateral_Raise")[0], ["side_delts"])
        self.assertEqual(self.muscles("Face_Pull")[0], ["rear_delts"])
        self.assertEqual(self.muscles("Front_Dumbbell_Raise"), (["front_delts"], []))
        self.assertEqual(self.muscles("Standing_Military_Press")[0], ["front_delts"])
        self.assertIn("side_delts", self.muscles("Standing_Military_Press")[1])
        self.assertIn("rear_delts", self.muscles("Bent_Over_Barbell_Row")[1])
        self.assertIn("side_delts", self.muscles("Upright_Cable_Row")[1])
        self.assertEqual(self.muscles("Russian_Twist")[0], ["obliques"])
        self.assertIn("abs", self.muscles("Russian_Twist")[1])
        self.assertEqual(self.muscles("Cross-Body_Crunch"), (["abs"], ["obliques"]))
        self.assertEqual(self.muscles("Crunches"), (["abs"], []))
        self.assertEqual(self.muscles("Barbell_Shrug")[0], ["upper_back"])
        self.assertEqual(self.muscles("Seated_Cable_Rows")[0], ["upper_back"])
        self.assertEqual(self.muscles("Barbell_Squat")[0], ["quads"])

    def test_bodyweight_fields(self):
        for exercise_id, factor in (("Pullups", 0.95), ("Weighted_Pull_Ups", 0.95), ("Pushups", 0.64),
                                    ("Dips_-_Chest_Version", 0.95), ("Bodyweight_Squat", 0.85),
                                    ("Crunches", 0.3), ("Wind_Sprints", 0.3)):
            self.assertTrue(self.by_id[exercise_id]["is_bodyweight"], exercise_id)
            self.assertEqual(self.by_id[exercise_id]["bodyweight_factor"], factor, exercise_id)
        for exercise_id in ("Barbell_Squat", "Dip_Machine", "Wide-Grip_Lat_Pulldown", "Dumbbell_Bench_Press"):
            self.assertFalse(self.by_id[exercise_id]["is_bodyweight"], exercise_id)
            self.assertEqual(self.by_id[exercise_id]["bodyweight_factor"], 0.0, exercise_id)

    def test_load_coefficients(self):
        expected = {
            "Barbell_Squat": 1.0, "Barbell_Curl": 0.6, "Dumbbell_Bench_Press": 2.0, "One-Arm_Dumbbell_Row": 1.0,
            "Dumbbell_Bicep_Curl": 1.2, "Leg_Press": 0.4, "Leg_Extensions": 0.48, "Smith_Machine_Squat": 0.72,
            "Goblet_Squat": 1.0, "Double_Kettlebell_Jerk": 2.0, "Hamstring_Stretch": 0.0, "Running_Treadmill": 0.0,
        }
        for exercise_id, value in expected.items():
            self.assertEqual(self.by_id[exercise_id]["load_coefficient"], value, exercise_id)
        for exercise in self.library["exercises"]:
            self.assertTrue(0.0 <= exercise["load_coefficient"] <= 2.0, exercise["id"])
            if exercise["category"] not in ("stretching", "cardio") and exercise["equipment"] != "foam_roller":
                self.assertGreater(exercise["load_coefficient"], 0.0, exercise["id"])

    def test_unilateral(self):
        for exercise_id in ("One-Arm_Dumbbell_Row", "Single_Leg_Glute_Bridge", "Kettlebell_Pistol_Squat"):
            self.assertTrue(self.by_id[exercise_id]["is_unilateral"], exercise_id)
        for exercise_id in ("Barbell_Squat", "Single_Dumbbell_Raise", "Double_Kettlebell_Windmill", "Dumbbell_Lunges"):
            self.assertFalse(self.by_id[exercise_id]["is_unilateral"], exercise_id)

    def test_aliases_resolve_to_one_exercise(self):
        owners = {}
        for exercise in self.library["exercises"]:
            for alias in exercise["aliases"]:
                self.assertEqual(alias, conv.normalise_alias(alias))
                self.assertNotIn(alias, owners, alias)
                owners[alias] = exercise["id"]
        names = {conv.normalise_alias(e["name"]): e["id"] for e in self.library["exercises"]}
        self.assertFalse(set(owners) & set(names))
        for alias, exercise_id in (("bench", "Barbell_Bench_Press_-_Medium_Grip"), ("rdl", "Romanian_Deadlift"),
                                   ("ohp", "Standing_Military_Press"), ("squat", "Barbell_Squat"),
                                   ("deadlift", "Barbell_Deadlift"), ("pull ups", "Pullups"),
                                   ("lat pulldown", "Wide-Grip_Lat_Pulldown"), ("c&j", "Clean_and_Jerk")):
            self.assertEqual(owners[alias], exercise_id)

    def test_alias_validation_rejects_bad_overlays(self):
        for overlay in ({"No_Such_Exercise": ["x"]},
                        {"Barbell_Squat": ["squat"], "Front_Barbell_Squat": ["Squat"]},
                        {"Barbell_Squat": ["leg press"]}):
            with self.assertRaises(conv.ConversionError):
                conv.resolve_aliases(self.sources, overlay)

    def test_unmapped_muscle_string_fails(self):
        source = copy.deepcopy(self.sources[0])
        source["primaryMuscles"] = ["serratus"]
        with self.assertRaises(conv.ConversionError):
            conv.map_muscles(source, self.rules)

    def test_no_images_and_schema_fields(self):
        keys = {"id", "name", "aliases", "equipment", "category", "mechanic", "force", "level", "primary_muscles",
                "secondary_muscles", "load_coefficient", "is_unilateral", "is_bodyweight", "bodyweight_factor",
                "source_license", "instructions"}
        for exercise in self.library["exercises"]:
            self.assertEqual(set(exercise), keys)
        self.assertNotIn(".jpg", conv.render(self.library))

    def test_bundled_output_is_current_and_deterministic(self):
        rendered = conv.render(self.library)
        self.assertEqual(rendered, conv.render(conv.build()))
        self.assertEqual(json.loads(rendered), self.library)
        for path, text in conv.outputs()[1].items():
            self.assertEqual(path.read_text(encoding="utf-8"), text, path.name)

    def test_muscle_string_fixture_covers_the_dataset(self):
        fixture = conv.muscle_strings(self.sources, self.rules)
        self.assertEqual(len(fixture), 17)
        self.assertEqual(fixture["shoulders"]["muscles"], ["front_delts", "side_delts", "rear_delts"])
        self.assertEqual(fixture["abdominals"]["muscles"], ["abs", "obliques"])
        self.assertEqual(fixture["middle back"]["muscles"], ["upper_back"])
        self.assertEqual({m for entry in fixture.values() for m in entry["muscles"]}, set(self.rules["taxonomy"]))


if __name__ == "__main__":
    unittest.main()
