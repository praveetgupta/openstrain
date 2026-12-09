#!/usr/bin/env python3
"""Build the bundled OpenStrain exercise library from the vendored free-exercise-db snapshot.

    python3 Packages/ExerciseLibrary/Tools/convert_free_exercise_db.py           # regenerate
    python3 Packages/ExerciseLibrary/Tools/convert_free_exercise_db.py --check   # fail if stale
    python3 Packages/ExerciseLibrary/Tools/convert_free_exercise_db.py --fetch   # re-download the pin
    python3 Packages/ExerciseLibrary/Tools/convert_free_exercise_db.py --fetch --commit <sha>  # move the pin

Standard library only (Python 3.9+). Mapping rules live in conversion_rules.json and
short names for the quick-log parser in aliases.json, so both can be tuned without code.
"""
import argparse
import hashlib
import json
import re
import sys
import urllib.request
from collections import Counter
from pathlib import Path

TOOLS = Path(__file__).resolve().parent
PACKAGE = TOOLS.parent
VENDOR = PACKAGE / "Vendor" / "free-exercise-db"
OUTPUT = PACKAGE / "Sources" / "ExerciseLibrary" / "Resources" / "exercises.json"
MUSCLE_STRINGS_FIXTURE = PACKAGE / "Tests" / "ExerciseLibraryTests" / "Fixtures" / "dataset_muscle_strings.json"
SCHEMA_VERSION = 1


class ConversionError(Exception):
    pass


def load_json(path):
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


def matches(pattern, name):
    return re.search(pattern, name, re.IGNORECASE) is not None


def unique(items):
    return list(dict.fromkeys(items))


def normalise_alias(text):
    return re.sub(r"\s+", " ", re.sub(r"[^a-z0-9&/+ ]+", " ", text.lower().replace("-", " "))).strip()


def map_muscles(source, rules):
    name, force = source["name"], source.get("force")
    primary, secondary, origins = [], [], set()
    for target, strings in ((primary, source["primaryMuscles"]), (secondary, source["secondaryMuscles"])):
        for string in strings:
            if string == "shoulders":
                continue
            if string not in rules["muscle_map"]:
                raise ConversionError(f"{source['id']}: unmapped muscle string {string!r}")
            target.append(rules["muscle_map"][string])
            origins.add((string, rules["muscle_map"][string]))

    shoulders = rules["shoulders"]
    if "shoulders" in source["primaryMuscles"]:
        rules_for_name = (r for r in shoulders["primary_rules"] if matches(r["pattern"], name))
        rule = next(rules_for_name, shoulders["primary_default"])
        primary += rule["primary"]
        secondary += rule["secondary"]
        origins |= {("shoulders", m) for m in rule["primary"] + rule["secondary"]}
    if "shoulders" in source["secondaryMuscles"]:
        lead = source["primaryMuscles"][0]
        named = next((r for r in shoulders["secondary_rules"] if matches(r["pattern"], name)), None)
        if named:
            delt = named["muscle"]
        elif lead in shoulders["secondary_rear_when_primary_in"]:
            delt = "rear_delts"
        elif lead in shoulders["secondary_front_when_primary_in"]:
            delt = "front_delts"
        elif force == shoulders["secondary_rear_when_force"]:
            delt = "rear_delts"
        else:
            delt = shoulders["secondary_default"]
        secondary.append(delt)
        origins.add(("shoulders", delt))

    obliques = rules["obliques"]
    if "abs" in primary or "abs" in secondary:
        if matches(obliques["mixed_pattern"], name) or matches(obliques["dominant_pattern"], name):
            origins.add(("abdominals", "obliques"))
        if matches(obliques["mixed_pattern"], name):
            secondary.append("obliques")
        elif matches(obliques["dominant_pattern"], name):
            if "abs" in primary:
                primary[primary.index("abs")] = "obliques"
                secondary.append("abs")
            else:
                secondary[secondary.index("abs")] = "obliques"

    primary = unique(primary)
    secondary = [m for m in unique(secondary) if m not in primary]
    return primary, secondary, origins


def bodyweight_fields(source, primary, rules):
    cfg, name, equipment = rules["bodyweight"], source["name"], source.get("equipment")
    is_bodyweight = equipment in cfg["always_for_equipment"] or (
        equipment in cfg["name_pattern_only_for_equipment"] and matches(cfg["name_pattern"], name)
    )
    if not is_bodyweight or source["category"] in rules["load_coefficient"]["zero_for_categories"]:
        return is_bodyweight, 0.0
    for rule in cfg["factor_rules"]:
        if matches(rule["pattern"], name):
            return True, rule["factor"]
    return True, cfg["factor_when_primary_in"].get(primary[0], cfg["factor_default"])


def load_coefficient(source, is_unilateral, rules):
    cfg, name, equipment = rules["load_coefficient"], source["name"], source.get("equipment")
    if source["category"] in cfg["zero_for_categories"]:
        return 0.0
    value = cfg["mechanic_base"][source.get("mechanic") or "null"] * cfg["equipment_factor"][equipment or "null"]
    paired = (
        equipment == "dumbbell" and not is_unilateral and not matches(cfg["dumbbell_single_implement_pattern"], name)
    ) or (equipment == "kettlebells" and matches(cfg["kettlebell_paired_pattern"], name))
    if paired:
        value *= cfg["paired_implement_factor"]
    for rule in cfg["name_multipliers"]:
        if matches(rule["pattern"], name):
            value *= rule["factor"]
    return round(value, 2)


def convert_exercise(source, aliases, rules):
    primary, secondary, _ = map_muscles(source, rules)
    if not primary:
        raise ConversionError(f"{source['id']}: no primary muscle after mapping")
    is_unilateral = matches(rules["unilateral_pattern"], source["name"])
    is_bodyweight, bodyweight_factor = bodyweight_fields(source, primary, rules)
    equipment, category = source.get("equipment"), source["category"]
    return {
        "id": source["id"],
        "name": source["name"],
        "aliases": aliases,
        "equipment": rules["equipment_names"][equipment] if equipment else None,
        "category": rules["category_names"][category],
        "mechanic": source.get("mechanic"),
        "force": source.get("force"),
        "level": source["level"],
        "primary_muscles": primary,
        "secondary_muscles": secondary,
        "load_coefficient": load_coefficient(source, is_unilateral, rules),
        "is_unilateral": is_unilateral,
        "is_bodyweight": is_bodyweight,
        "bodyweight_factor": bodyweight_factor,
        "source_license": "Unlicense",
        "instructions": source["instructions"],
    }


def resolve_aliases(sources, alias_overlay):
    names = {normalise_alias(s["name"]): s["id"] for s in sources}
    ids = {s["id"] for s in sources}
    owner, resolved = {}, {}
    for exercise_id, raw_aliases in alias_overlay.items():
        if exercise_id not in ids:
            raise ConversionError(f"aliases.json: unknown exercise id {exercise_id!r}")
        cleaned = unique(normalise_alias(a) for a in raw_aliases)
        for alias in cleaned:
            if not alias:
                raise ConversionError(f"aliases.json: empty alias for {exercise_id}")
            if owner.setdefault(alias, exercise_id) != exercise_id:
                raise ConversionError(f"aliases.json: {alias!r} is claimed by {owner[alias]} and {exercise_id}")
            if names.get(alias, exercise_id) != exercise_id:
                raise ConversionError(f"aliases.json: {alias!r} is the name of {names[alias]}, not {exercise_id}")
        resolved[exercise_id] = [a for a in cleaned if names.get(a) != exercise_id]
    return resolved


def convert(sources, rules, alias_overlay, pin):
    duplicates = [k for k, n in Counter(s["id"] for s in sources).items() if n > 1]
    if duplicates:
        raise ConversionError(f"duplicate exercise ids: {duplicates}")
    aliases = resolve_aliases(sources, alias_overlay)
    exercises = sorted(
        (convert_exercise(s, aliases.get(s["id"], []), rules) for s in sources),
        key=lambda e: (e["name"].lower(), e["id"]),
    )
    taxonomy = rules["taxonomy"]
    used = {m for e in exercises for m in e["primary_muscles"] + e["secondary_muscles"]}
    if used - set(taxonomy):
        raise ConversionError(f"muscles outside the taxonomy: {sorted(used - set(taxonomy))}")
    never_primary = set(taxonomy) - {m for e in exercises for m in e["primary_muscles"]}
    if never_primary:
        raise ConversionError(f"taxonomy muscles with no primary exercise: {sorted(never_primary)}")
    return {
        "schema_version": SCHEMA_VERSION,
        "source": {k: pin[k] for k in ("repo", "commit", "path", "sha256", "license")},
        "muscles": taxonomy,
        "exercises": exercises,
    }


def muscle_strings(sources, rules):
    """Every muscle string in the dataset with its use count and the taxonomy muscles it turns into."""
    counts = Counter(m for s in sources for m in s["primaryMuscles"] + s["secondaryMuscles"])
    produced = {}
    for source in sources:
        for string, muscle in map_muscles(source, rules)[2]:
            produced.setdefault(string, set()).add(muscle)
    return {
        string: {"count": counts[string], "muscles": [m for m in rules["taxonomy"] if m in produced[string]]}
        for string in sorted(counts)
    }


def render(library):
    header = {k: v for k, v in library.items() if k != "exercises"}
    lines = json.dumps(header, ensure_ascii=False, indent=1)[:-2] + ',\n "exercises": [\n'
    rows = [json.dumps(e, ensure_ascii=False, separators=(",", ":")) for e in library["exercises"]]
    return lines + ",\n".join(rows) + "\n ]\n}\n"


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def fetch(pin, commit):
    moving = commit is not None and commit != pin["commit"]
    if moving:
        pin = {**pin, "commit": commit}
    base = f"https://raw.githubusercontent.com/{pin['repo']}/{pin['commit']}"
    for remote, local in ((pin["path"], "exercises.json"), (pin["license_file"], pin["license_file"])):
        with urllib.request.urlopen(f"{base}/{remote}", timeout=60) as response:
            (VENDOR / local).write_bytes(response.read())
    digest = sha256(VENDOR / "exercises.json")
    if moving:
        pin["sha256"] = digest
        (VENDOR / "PIN.json").write_text(json.dumps(pin, indent=2) + "\n", encoding="utf-8")
        sys.stderr.write(f"pin moved to {commit}; set 'retrieved' in PIN.json and review the diff\n")
    elif digest != pin["sha256"]:
        raise ConversionError(f"downloaded exercises.json sha256 {digest} does not match the pin")
    return pin


def summary(library):
    exercises = library["exercises"]
    primary = Counter(m for e in exercises for m in e["primary_muscles"])
    lines = [f"{len(exercises)} exercises from {library['source']['repo']}@{library['source']['commit'][:7]}"]
    lines += [f"  {m:<12} primary {primary[m]:>3}" for m in library["muscles"]]
    lines.append(f"  bodyweight {sum(e['is_bodyweight'] for e in exercises)}, "
                 f"unilateral {sum(e['is_unilateral'] for e in exercises)}, "
                 f"with aliases {sum(bool(e['aliases']) for e in exercises)}")
    return "\n".join(lines)


def load_sources():
    pin = load_json(VENDOR / "PIN.json")
    digest = sha256(VENDOR / "exercises.json")
    if digest != pin["sha256"]:
        raise ConversionError(f"vendored exercises.json sha256 {digest} does not match PIN.json")
    return load_json(VENDOR / "exercises.json"), load_json(TOOLS / "conversion_rules.json"), pin


def build():
    sources, rules, pin = load_sources()
    return convert(sources, rules, load_json(TOOLS / "aliases.json"), pin)


def outputs():
    sources, rules, _ = load_sources()
    library = build()
    fixture = json.dumps(muscle_strings(sources, rules), indent=1) + "\n"
    return library, {OUTPUT: render(library), MUSCLE_STRINGS_FIXTURE: fixture}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--check", action="store_true", help="exit 1 if the bundled exercises.json is stale")
    parser.add_argument("--fetch", action="store_true", help="download the pinned upstream snapshot first")
    parser.add_argument("--commit", help="with --fetch: move the pin to this upstream commit")
    args = parser.parse_args(argv)
    try:
        if args.commit and not args.fetch:
            parser.error("--commit needs --fetch")
        if args.fetch:
            fetch(load_json(VENDOR / "PIN.json"), args.commit)
        library, files = outputs()
        for path, text in files.items():
            if args.check:
                if not path.exists() or path.read_text(encoding="utf-8") != text:
                    raise ConversionError(f"{path.relative_to(PACKAGE)} is stale; rerun {Path(__file__).name}")
            else:
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(text, encoding="utf-8")
        sys.stdout.write(summary(library) + "\n")
    except ConversionError as error:
        sys.stderr.write(f"error: {error}\n")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
