#!/usr/bin/env python3
"""Reference implementation of the core scoring formulas (spec 7.1-7.3, 7.6) and generator of
Tests/Fixtures/core/*.json.

The Swift code in Sources/ is written separately from this file. The fixtures hold the inputs
and the values this script computes, so the Swift tests fail when the two disagree.

    python3 Tools/generate_core_fixtures.py           rewrite the fixtures
    python3 Tools/generate_core_fixtures.py --check   fail if the committed fixtures are stale

After changing a constant in Resources/ScoringConfig.json, run it without --check and commit
the updated fixtures together with the config. Standard library only.
"""
import datetime
import json
import math
import pathlib
import random
import statistics
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CONFIG = json.loads((ROOT / "Resources" / "ScoringConfig.json").read_text())
OUT = ROOT / "Tests" / "Fixtures" / "core"
T0 = 1796601600  # 2026-12-07 00:00:00 UTC


def day(offset):
    return (datetime.date(2026, 12, 7) + datetime.timedelta(days=offset)).isoformat()


# ---- 7.1 baselines -------------------------------------------------------------------------
def baseline(values, metric, as_of):
    c = CONFIG["baseline"]
    as_of_date = datetime.date.fromisoformat(as_of)
    earliest = as_of_date - datetime.timedelta(days=c["maxLookbackDays"])
    window = sorted(
        (v for v in values if earliest <= datetime.date.fromisoformat(v["day"]) < as_of_date),
        key=lambda v: v["day"],
    )[-c["windowNights"]:]
    xs = [v["value"] for v in window]
    if len(xs) < c["minNights"]:
        return None
    floor = c["sdFloor"][metric]

    def robust(sample):
        center = statistics.median(sample)
        mad = statistics.median([abs(x - center) for x in sample])
        return center, max(floor, mad * c["madToSD"])

    center, sd = robust(xs)
    limit = c["winsorSD"] * sd
    center, sd = robust([min(max(x, center - limit), center + limit) for x in xs])
    return {"center": center, "sd": sd, "nights": len(xs), "isCalibrating": len(xs) < c["calibrationNights"]}


def baseline_cases():
    rng = random.Random(71)
    cases = []

    def add(name, metric, as_of, values):
        cases.append({"name": name, "input": {"metric": metric, "asOf": as_of, "values": values},
                      "expected": {"baseline": baseline(values, metric, as_of), "tolerance": 1e-9}})

    def series(n, mean, sd, last_offset=-1):
        return [{"day": day(last_offset - i), "value": round(rng.gauss(mean, sd), 4)} for i in range(n)]

    add("three nights are not enough", "rhr", day(0), series(3, 54, 2))
    add("four nights give a calibrating baseline", "rhr", day(0), series(4, 54, 2))
    add("thirteen nights still calibrating", "ln_hrv", day(0), series(13, 4.0, 0.15))
    add("fourteen nights are calibrated", "ln_hrv", day(0), series(14, 4.0, 0.15))
    full = series(30, 4.0, 0.15)
    add("thirty nights", "ln_hrv", day(0), full)
    outlier = [dict(v) for v in full]
    outlier[5]["value"] = 9.0
    add("one wild night barely moves the baseline", "ln_hrv", day(0), outlier)
    add("identical values fall back to the floor", "rhr", day(0), [{"day": day(-i - 1), "value": 52.0} for i in range(10)])
    add("only the latest thirty of forty nights count", "resp_rate", day(0), series(40, 14.5, 0.4))
    add("the scored day and later days are excluded", "rhr", day(0),
        series(6, 54, 2) + [{"day": day(0), "value": 99.0}, {"day": day(1), "value": 99.0}])
    add("nights older than the lookback are ignored", "rhr", day(0), series(6, 54, 2, last_offset=-61) + series(3, 50, 1))
    add("gaps are fine: valid nights need not be consecutive", "wrist_temp", day(0),
        [{"day": day(-2 * i - 1), "value": round(35.8 + 0.05 * math.sin(i), 4)} for i in range(12)])
    return cases


# ---- 7.2 nightly HRV -----------------------------------------------------------------------
def rmssd_window(beats):
    """beats: [{"t", "ms"}] in time order. Neighbours must be contiguous: t_i - t_(i-1) = ms_i."""
    c = CONFIG["nightlyHRV"]
    intervals = [b["ms"] for b in beats]
    in_range = [c["minRRMs"] <= x <= c["maxRRMs"] for x in intervals]
    valid = [x for x, ok in zip(intervals, in_range) if ok]
    if not valid:
        return None
    med = statistics.median(valid)
    clean = [ok and abs(x - med) <= c["maxDeviationFromMedian"] * med for x, ok in zip(intervals, in_range)]
    n = sum(clean)
    if n < c["minBeatsPerWindow"] or n < c["minCleanFraction"] * len(intervals):
        return None
    diffs = [(intervals[i] - intervals[i - 1]) ** 2 for i in range(1, len(intervals))
             if clean[i] and clean[i - 1]
             and abs((beats[i]["t"] - beats[i - 1]["t"]) * 1000 - intervals[i]) <= c["beatContinuityToleranceMs"]]
    return math.sqrt(sum(diffs) / len(diffs)) if diffs and sum(diffs) > 0 else None


def expand_beats(beats):
    """Beat times follow from the intervals: t_i = firstBeatAt + (ms_0 + ... + ms_i) / 1000, plus
    the seconds of every recording pause before beat i."""
    pauses = {p["before"]: p["seconds"] for p in beats.get("pauses", [])}
    out, total = [], 0.0
    for i, ms in enumerate(beats["ms"]):
        total += ms + pauses.get(i, 0) * 1000
        out.append({"t": beats["firstBeatAt"] + total / 1000, "ms": ms})
    return out


def nightly_hrv(sleep, beats, samples):
    c = CONFIG["nightlyHRV"]
    beats = expand_beats(beats)
    start, end = sleep["start"], sleep["end"]
    length = end - start
    frm = end - length * c["useLastFractionOfSleep"]
    used = sorted((b for b in beats if frm <= b["t"] <= end), key=lambda b: b["t"])
    if used:
        total = weight_sum = 0.0
        windows = 0
        w_start = frm
        i = 0
        while w_start < end:
            w_end = w_start + c["windowSeconds"]
            chunk = []
            while i < len(used) and used[i]["t"] < w_end:
                chunk.append(used[i])
                i += 1
            value = rmssd_window(chunk) if chunk else None
            if value is not None:
                deep = sum(max(0, min(s["end"], w_end) - max(s["start"], w_start)) for s in sleep["stages"] if s["stage"] == "deep")
                weight = 1 + c["deepSleepExtraWeight"] * min(1, deep / (w_end - w_start))
                total += value * weight
                weight_sum += weight
                windows += 1
            w_start = w_end
        if weight_sum > 0:
            return {"valueMs": total / weight_sum, "metric": "rmssd", "method": "beatsDuringSleep", "count": windows, "isLowConfidence": False}
    during = [s for s in samples if start <= s["t"] <= end and s["valueMs"] > 0]
    if during:
        counts = {}
        for s in during:
            counts[s["metric"]] = counts.get(s["metric"], 0) + 1
        metric = max(counts, key=lambda m: (counts[m], m))
        xs = [s["valueMs"] for s in during if s["metric"] == metric]
        return {"valueMs": sum(xs) / len(xs), "metric": metric, "method": "samplesDuringSleep", "count": len(xs), "isLowConfidence": False}
    window = c["morningWindowHours"] * 3600
    near = [s for s in samples if abs(s["t"] - end) <= window and s["valueMs"] > 0]
    if near:
        s = min(near, key=lambda s: abs(s["t"] - end))
        return {"valueMs": s["valueMs"], "metric": s["metric"], "method": "morningSample", "count": 1, "isLowConfidence": True}
    return None


def hrv_cases():
    rng = random.Random(72)
    cases = []
    # A 20-minute sleep keeps the beat lists small: the used part is the last 800 s, three windows
    # (all deep, one third deep, no deep).
    sleep = {"start": T0, "end": T0 + 1200, "stages": [
        {"start": T0, "end": T0 + 400, "stage": "light"},
        {"start": T0 + 400, "end": T0 + 800, "stage": "deep"},
        {"start": T0 + 800, "end": T0 + 1200, "stage": "rem"},
    ]}
    none = {"firstBeatAt": T0, "ms": []}

    def beats(spread, artefact_every=0, seconds=1200):
        out, total, i = [], 0.0, 0
        while True:
            ms = round(1000 + rng.gauss(0, spread), 1)
            i += 1
            if artefact_every and i % artefact_every == 0:
                ms = rng.choice([250.0, 2400.0, 1400.0])
            total += ms
            if total / 1000 > seconds:
                return {"firstBeatAt": T0, "ms": out}
            out.append(ms)

    def add(name, sl, bs, ss):
        cases.append({"name": name, "input": {"sleep": sl, "beats": bs, "samples": ss},
                      "expected": {"hrv": nightly_hrv(sl, bs, ss), "tolerance": 1e-6}})

    sdnn = [{"t": T0 + 200, "valueMs": 48.0, "metric": "sdnn"}, {"t": T0 + 600, "valueMs": 55.0, "metric": "sdnn"},
            {"t": T0 + 1100, "valueMs": 51.5, "metric": "sdnn"}]
    add("clean beats: RMSSD over the last two thirds, deep sleep weighted", sleep, beats(30), sdnn)
    add("artefacts are rejected, neighbours of artefacts are not paired", sleep, beats(30, artefact_every=25), [])
    add("too many artefacts: beats unusable, device samples used", sleep, beats(30, artefact_every=3), sdnn)
    add("beats only before the used part of the night are ignored", sleep, beats(30, seconds=380), sdnn)
    # Two stretches of 20 ms alternation, 30 s apart and at different rates: no pair spans the pause.
    stretches = [1000 + (10 if i % 2 else -10) for i in range(110)] + [1200 + (10 if i % 2 else -10) for i in range(110)]
    add("a pause in the recording: beats either side are not paired", sleep,
        {"firstBeatAt": T0 + 700, "ms": stretches, "pauses": [{"before": 110, "seconds": 30}]}, [])
    add("a perfectly constant rhythm gives no RMSSD: device samples used", sleep,
        {"firstBeatAt": T0 + 410, "ms": [1000.0] * 280}, sdnn)
    add("device samples during sleep are averaged", sleep, none, sdnn + [{"t": T0 + 5000, "valueMs": 90.0, "metric": "sdnn"}])
    add("mixed metrics are never averaged together", sleep, none,
        sdnn + [{"t": T0 + 1000, "valueMs": 70.0, "metric": "rmssd"}])
    add("nothing overnight: nearest sample around waking, low confidence", sleep, none,
        [{"t": T0 + 1200 + 5400, "valueMs": 44.0, "metric": "sdnn"}, {"t": T0 + 1200 + 1800, "valueMs": 47.0, "metric": "sdnn"}])
    add("a sample four hours after waking is too late", sleep, none, [{"t": T0 + 1200 + 4 * 3600, "valueMs": 44.0, "metric": "sdnn"}])
    add("no data at all", sleep, none, [])
    return cases


# ---- 7.3 resting heart rate ----------------------------------------------------------------
def resting_hr(sleep, samples, device):
    c = CONFIG["restingHR"]
    night = sorted((s for s in samples if sleep["start"] <= s["t"] <= sleep["end"] and c["minBPM"] <= s["bpm"] <= c["maxBPM"]),
                   key=lambda s: s["t"])
    best = None
    for i, first in enumerate(night):
        w_end = first["t"] + c["windowSeconds"]
        if w_end > sleep["end"] + 1:
            break
        window = [s["bpm"] for s in night[i:] if s["t"] < w_end]
        if len(window) >= c["minSamplesPerWindow"]:
            mean = sum(window) / len(window)
            if best is None or mean < best["bpm"]:
                best = {"bpm": mean, "method": "overnightLowest", "at": first["t"]}
    # The window that ends at waking, (end - windowSeconds, end].
    last_start = sleep["end"] - c["windowSeconds"]
    if last_start >= sleep["start"]:
        window = [s["bpm"] for s in night if s["t"] > last_start]
        if len(window) >= c["minSamplesPerWindow"]:
            mean = sum(window) / len(window)
            if best is None or mean < best["bpm"]:
                best = {"bpm": mean, "method": "overnightLowest", "at": last_start}
    if best:
        return best
    if device is not None and c["minBPM"] <= device <= c["maxBPM"]:
        return {"bpm": device, "method": "device", "at": None}
    return None


def rhr_cases():
    rng = random.Random(73)
    sleep = {"start": T0, "end": T0 + 3600, "stages": []}
    cases = []

    def add(name, samples, device):
        cases.append({"name": name, "input": {"sleep": sleep, "heartRate": samples, "deviceValue": device},
                      "expected": {"restingHR": resting_hr(sleep, samples, device), "tolerance": 1e-9}})

    per_minute = [{"t": T0 + 60 * m, "bpm": float(round(58 - 6 * math.exp(-((m - 38) / 9) ** 2) + rng.gauss(0, 0.8)))} for m in range(61)]
    add("lowest five-minute mean of one sample per minute", per_minute, 55.0)
    add("samples before and after the sleep are ignored",
        per_minute + [{"t": T0 - 300 + 60 * m, "bpm": 40.0} for m in range(5)] + [{"t": T0 + 3660 + 60 * m, "bpm": 40.0} for m in range(5)], None)
    add("out-of-range samples are ignored", per_minute + [{"t": T0 + 1230, "bpm": 10.0}, {"t": T0 + 1290, "bpm": 250.0}], None)
    add("irregular spacing", [{"t": T0 + t, "bpm": b} for t, b in
                              [(0, 60), (40, 59), (130, 57), (135, 56), (200, 55), (410, 52), (480, 51), (520, 53), (700, 58), (3000, 61)]], None)
    add("the window ending at waking counts", [{"t": T0 + 3600 - 60 * m, "bpm": 50.0} for m in (3, 2, 1)], 60.0)
    add("too few samples per window: the device value is used", [{"t": T0 + 600 * m, "bpm": 50.0} for m in range(6)], 54.0)
    add("no samples and no device value", [], None)
    add("an implausible device value is not used", [], 180.0)
    return cases


# ---- 7.6 strain scale ----------------------------------------------------------------------
def strain(load):
    c = CONFIG["strain"]
    if load <= 0:
        return 0.0
    return min(c["scaleMax"], max(0.0, c["scaleMax"] * math.log(1 + load / c["k"]) / math.log(1 + c["maxLoad"] / c["k"])))


def strain_cases():
    names = {0: "no load", -5: "negative load counts as none", 700: "the reference maximum", 1400: "above the maximum is capped"}
    return [{"name": names.get(load, f"load {load}"), "input": {"load": load}, "expected": {"strain": strain(load), "tolerance": 1e-9}}
            for load in [-5, 0, 5, 15, 30, 60, 90, 120, 200, 350, 500, 700, 1400]]


# ---- 7.4 sleep -----------------------------------------------------------------------------
def sleep_debt(history):
    c = CONFIG["sleep"]
    return sum(max(0, n["needSeconds"] - n["asleepSeconds"]) for n in history[-c["debtNights"]:])


def sleep_baseline(history, override):
    c = CONFIG["sleep"]
    if override:
        return override
    qualifying = []
    for i, night in enumerate(history):
        strain = night["precedingDayStrain"] or 0
        if strain <= c["learnMaxStrain"] and sleep_debt(history[:i]) <= c["learnMaxDebtMinutes"] * 60:
            qualifying.append(night["asleepSeconds"])
    if len(qualifying) < c["learnAfterNights"]:
        return c["defaultNeedSeconds"]
    return min(max(statistics.median(qualifying), c["minNeedSeconds"]), c["maxNeedSeconds"])


def sleep_need(history, day_strain, nap, override):
    c = CONFIG["sleep"]
    base = sleep_baseline(history, override)
    strain_adj = min(c["strainCapMinutes"], max(0, (day_strain or 0) - c["strainThreshold"]) * c["strainMinutesPerPoint"]) * 60
    debt = sleep_debt(history)
    debt_adj = min(c["debtCapMinutes"] * 60, c["debtFraction"] * debt)
    nap_credit = min(max(0, nap), c["napCreditMaxFraction"] * (strain_adj + debt_adj))
    total = min(max(base + strain_adj + debt_adj - nap_credit, c["minNeedSeconds"]), c["maxNeedSeconds"])
    return {"baseline": base, "strainAdjustment": strain_adj, "debtAdjustment": debt_adj, "napCredit": nap_credit,
            "total": total, "debt": debt}


def sleep_need_cases():
    rng = random.Random(74)
    cases = []

    def night(hours, need=7.75, strain=8.0):
        return {"asleepSeconds": hours * 3600, "needSeconds": need * 3600, "precedingDayStrain": strain}

    def add(name, history, day_strain, nap=0, override=None):
        cases.append({"name": name, "input": {"history": history, "dayStrain": day_strain, "napSeconds": nap, "overrideSeconds": override},
                      "expected": dict(sleep_need(history, day_strain, nap, override), tolerance=1e-6)})

    add("no history, easy day: the default 7 h 45 min", [], 6.0)
    add("unknown strain adds nothing", [], None)
    add("strain 14 adds 16 minutes", [], 14.0)
    add("strain 21 adds 44 minutes", [], 21.0)
    add("the strain adjustment is capped at 45 minutes even beyond the scale", [], 30.0)
    add("three short nights add a third of the shortfall", [night(6.5), night(7.0), night(6.0)], 8.0)
    add("only the last three nights are debt", [night(4.0), night(7.75), night(7.75), night(7.75)], 8.0)
    add("a huge shortfall hits the 60 minute cap", [night(3.0), night(3.5), night(4.0)], 8.0)
    add("a nap cancels at most half of the adjustments", [night(6.0), night(6.0), night(6.0)], 16.0, nap=5400)
    add("a short nap is credited in full", [night(6.0), night(6.0), night(6.0)], 16.0, nap=600)
    add("a nap without adjustments earns no credit", [], 6.0, nap=1800)
    add("the user's own baseline wins", [night(8.5)] * 20, 6.0, override=8 * 3600)
    long_sleeper = [night(round(8.4 + rng.gauss(0, 0.25), 2), need=8.4, strain=7.0) for _ in range(20)]
    add("after 14 easy, rested nights the baseline is learned", long_sleeper, 6.0)
    add("thirteen qualifying nights are not enough", long_sleeper[:13], 6.0)
    hard_days = [night(8.4, need=8.4, strain=15.0) for _ in range(20)]
    add("nights after hard days do not teach the baseline", hard_days, 6.0)
    add("the total is capped at 10 hours", [night(3.0, need=9.9), night(3.0, need=9.9), night(3.0, need=9.9)], 21.0, override=9.9 * 3600)
    return cases


def sleep_consistency(tonight, previous):
    c = CONFIG["sleep"]
    nights = previous[-c["consistencyNights"]:]
    if not nights:
        return None

    def minutes(t):
        return {(t["startMinuteOfDay"] + i) % 1440 for i in range(min(max(t["lengthMinutes"], 0), 1440))}

    mine = minutes(tonight)
    overlaps = []
    for n in nights:
        theirs = minutes(n)
        union = mine | theirs
        overlaps.append(len(mine & theirs) / len(union) if union else 0)
    return sum(overlaps) / len(overlaps)


def consistency_cases():
    cases = []

    def t(start_h, length_h):
        return {"startMinuteOfDay": int(start_h * 60) % 1440, "lengthMinutes": int(length_h * 60)}

    def add(name, tonight, previous):
        cases.append({"name": name, "input": {"tonight": tonight, "previous": previous},
                      "expected": {"consistency": sleep_consistency(tonight, previous), "tolerance": 1e-9}})

    add("no previous nights", t(23, 8), [])
    add("identical nights", t(23, 8), [t(23, 8)] * 4)
    add("one hour later than every previous night", t(24, 8), [t(23, 8)] * 4)
    add("same bedtime, two hours shorter", t(23, 6), [t(23, 8)] * 4)
    add("periods across midnight compared on the clock", t(22.5, 7.5), [t(23.25, 7), t(0.5, 6.5), t(21.75, 8.5), t(23, 8)])
    add("opposite schedule: a night shift", t(9, 7), [t(23, 8)] * 4)
    add("only the last four nights count", t(23, 8), [t(9, 7)] * 3 + [t(23, 8)] * 4)
    add("one previous night is enough", t(23, 8), [t(23.5, 8)])
    add("a zero-length night overlaps nothing", t(23, 0), [t(23, 8)])
    return cases


# ---- 7.5 zones and 7.6 TRIMP ---------------------------------------------------------------
def zones(profile):
    c = CONFIG["zones"]
    tanaka = c["tanakaIntercept"] - c["tanakaSlope"] * profile["age"] if profile.get("age") is not None else None
    if profile.get("maxOverride"):
        max_hr, source = profile["maxOverride"], "userOverride"
    elif profile.get("observedMax") is not None and profile["observedMax"] >= c["observedMinFractionOfTanaka"] * (tanaka if tanaka is not None else c["defaultMaxHR"]):
        max_hr, source = profile["observedMax"], "observed"
    elif tanaka is not None:
        max_hr, source = tanaka, "ageFormula"
    else:
        max_hr, source = c["defaultMaxHR"], "fallback"
    rest = profile.get("restOverride") or profile.get("baselineRest") or c["defaultRestHR"]
    return {"maxHR": max_hr, "restHR": min(rest, max_hr - 1), "maxSource": source}


def reserve(z, bpm):
    return min(1, max(0, (bpm - z["restHR"]) / (z["maxHR"] - z["restHR"])))


def zone_of(z, bpm):
    r = reserve(z, bpm)
    return sum(1 for bound in CONFIG["zones"]["lowerBounds"] if r >= bound)


def zone_cases():
    cases = []

    def add(name, **profile):
        full = {"age": None, "maxOverride": None, "restOverride": None, "observedMax": None, "baselineRest": None}
        full.update(profile)
        z = zones(full)
        bpms = [40, z["restHR"], z["restHR"] + 0.49 * (z["maxHR"] - z["restHR"]), z["restHR"] + 0.5 * (z["maxHR"] - z["restHR"]),
                z["restHR"] + 0.65 * (z["maxHR"] - z["restHR"]), z["restHR"] + 0.75 * (z["maxHR"] - z["restHR"]),
                z["restHR"] + 0.85 * (z["maxHR"] - z["restHR"]), z["restHR"] + 0.95 * (z["maxHR"] - z["restHR"]), z["maxHR"], 230]
        bpms = [round(b, 3) for b in bpms]
        cases.append({"name": name, "input": dict(full, bpm=bpms),
                      "expected": dict(z, zones=[zone_of(z, b) for b in bpms], tolerance=1e-9)})

    add("age 32: Tanaka, default resting value")
    cases.pop()
    add("age 32: Tanaka 185.6", age=32, baselineRest=54)
    add("override wins over everything", age=32, maxOverride=192, observedMax=199, baselineRest=54)
    add("observed maximum above 90 percent of Tanaka is used", age=32, observedMax=181, baselineRest=54)
    add("observed maximum that is too low is ignored", age=32, observedMax=150, baselineRest=54)
    add("no age: observed maximum judged against the default", observedMax=178, baselineRest=54)
    add("no age, nothing observed: fallback values", )
    add("resting override wins over the baseline", age=40, restOverride=48, baselineRest=58)
    add("resting value at or above the maximum is pulled below it", maxOverride=100, restOverride=120)
    return cases


def cardio_load(z, sex, samples, start, end):
    c = CONFIG["cardio"]
    if sex == "unspecified":
        a, b = (c["male"]["a"] + c["female"]["a"]) / 2, (c["male"]["b"] + c["female"]["b"]) / 2
    else:
        a, b = c[sex]["a"], c[sex]["b"]
    period = sorted((s for s in samples if start <= s["t"] < end), key=lambda s: s["t"])
    trimp = counted = 0.0
    in_zone = [0.0] * 6
    for i, s in enumerate(period):
        until_next = period[i + 1]["t"] - s["t"] if i + 1 < len(period) else c["lastSampleSeconds"]
        seconds = min(until_next, c["maxSampleGapSeconds"], end - s["t"])
        if seconds <= 0:
            continue
        minutes = seconds / 60
        r = reserve(z, s["bpm"])
        in_zone[zone_of(z, s["bpm"])] += minutes
        if r > c["minReserve"]:
            trimp += minutes * r * a * math.exp(b * r)
            counted += minutes
    return {"trimp": trimp, "countedMinutes": counted, "minutesInZone": in_zone}


CALIBRATION = {}


def cardio_cases():
    cases = []
    profile = {"age": None, "maxOverride": 185, "restOverride": 55, "observedMax": None, "baselineRest": None}
    z = zones(profile)

    def bpm(r):
        return round(55 + r * 130, 2)

    def steady(r, minutes, start=T0, step=60):
        return [{"t": start + i * step, "bpm": bpm(r)} for i in range(int(minutes * 60 / step))]

    def add(name, sex, samples, start, end, extra_load=0.0, calibration=None):
        load = cardio_load(z, sex, samples, start, end)
        score = strain(load["trimp"] + extra_load)
        if calibration:
            CALIBRATION[calibration[0]] = (score, calibration[1], calibration[2])
        cases.append({"name": name, "input": dict(profile, sex=sex, samples=samples, start=start, end=end, extraLoad=extra_load),
                      "expected": dict(load, strain=score, tolerance=1e-6)})

    run = steady(0.65, 45)
    add("calibration: 45 minutes in zone 2 scores 10 to 12", "unspecified", run, T0, T0 + 2700, calibration=("zone 2 run", 10, 12))
    add("the same run for a man", "male", run, T0, T0 + 2700)
    add("the same run for a woman", "female", run, T0, T0 + 2700)
    add("calibration: a 90 minute hard session scores 15 to 17", "unspecified", steady(0.85, 90), T0, T0 + 5400, calibration=("hard session", 15, 17))
    day = steady(0.0, 480, step=60) + steady(0.08, 880, start=T0 + 480 * 60, step=300) \
        + steady(0.25, 60, start=T0 + 1360 * 60, step=60) + steady(0.35, 20, start=T0 + 1420 * 60, step=60)
    add("calibration: a sedentary day scores 4 to 7", "unspecified", day, T0, T0 + 86400, calibration=("sedentary day", 4, 7))
    lift = steady(0.30, 55)
    add("calibration: strength at low heart rate alone scores 4 to 6", "unspecified", lift, T0, T0 + 3300, calibration=("strength, heart rate only", 4, 6))
    add("calibration: the same session with a typical muscular load scores 9 to 12", "unspecified", lift, T0, T0 + 3300,
        extra_load=CONFIG["strength"]["muscularLoad"]["referenceTRIMP"] * CONFIG["strength"]["muscularLoad"]["lambda"],
        calibration=("strength with muscular load", 9, 12))
    add("minutes at or below a tenth of the reserve do not count", "unspecified", steady(0.1, 60), T0, T0 + 3600)
    add("a gap longer than five minutes counts as five", "unspecified",
        [{"t": T0, "bpm": bpm(0.7)}, {"t": T0 + 1800, "bpm": bpm(0.7)}], T0, T0 + 3600)
    add("samples outside the period are ignored and the last one is cut at the end", "unspecified",
        steady(0.7, 10, start=T0 - 300) + [{"t": T0 + 590, "bpm": bpm(0.9)}], T0, T0 + 600)
    add("no samples", "unspecified", [], T0, T0 + 3600)
    for label, (score, low, high) in CALIBRATION.items():
        if not low <= score <= high:
            raise SystemExit(f"calibration broken: {label} scores {score:.2f}, spec wants {low} to {high}. Tune strain.k / strain.maxLoad.")
    return cases


# ---- 7.8 recovery --------------------------------------------------------------------------
def z_of(reading):
    w = CONFIG["baseline"]["winsorSD"]
    return min(max((reading["value"] - reading["center"]) / reading["sd"], -w), w)


def phi(x):
    return 0.5 * (1 + math.erf(x / math.sqrt(2)))


def recovery(inp, mode, sparse):
    c = CONFIG["recovery"]
    weights = dict(c["fullWeights"] if mode == "full" else c["liteWeights"])
    if mode == "lite" and sparse:
        rest = 1 - c["sparseHRVWeight"]
        weights = {k: v * rest for k, v in weights.items()}
        weights["hrv"] = c["sparseHRVWeight"]
    total = sum(weights.values())
    terms = []
    if inp.get("lnHRV") and weights["hrv"] > 0:
        z = z_of(inp["lnHRV"])
        terms.append(("hrv", weights["hrv"], z, z))
    if inp.get("restingHR"):
        z = z_of(inp["restingHR"])
        terms.append(("rhr", weights["rhr"], -z, z))
    if not terms:
        return None
    if inp.get("sleepPerformance") is not None:
        w = CONFIG["baseline"]["winsorSD"]
        z = min(max((inp["sleepPerformance"] - CONFIG["sleep"]["performanceCenter"]) / CONFIG["sleep"]["performanceSD"], -w), w)
        terms.append(("sleep", weights["sleep"], z, z))
    if inp.get("respiratoryRate"):
        z = z_of(inp["respiratoryRate"])
        terms.append(("resp", weights["resp"], -abs(z), z))
    if inp.get("temperature"):
        z = z_of(inp["temperature"])
        terms.append(("temp", weights["temp"], -abs(z), z))
    present = sum(t[1] for t in terms)
    scale = total / present
    parts = [(name, w * scale, w * scale * term, z) for name, w, term, z in terms]
    if inp.get("spo2"):
        z = z_of(inp["spo2"])
        distance = (inp["spo2"]["value"] - inp["spo2"]["center"]) / inp["spo2"]["sd"]
        parts.append(("spo2", c["spo2Penalty"], -c["spo2Penalty"] if distance < -c["spo2PenaltyBelowSD"] else 0.0, z))
    combined = sum(p[2] for p in parts)

    def percent(z):
        return 100 * phi(z * c["zScale"] + c["zOffset"])

    score = int(min(100, max(0, math.floor(percent(combined) + 0.5))))
    readings = [inp.get(k) for k in ("lnHRV", "restingHR", "respiratoryRate", "temperature", "spo2")]
    calibrating = any(r["calibrating"] for r in readings if r)
    hrv_used = bool(inp.get("lnHRV")) and weights["hrv"] > 0
    if calibrating or (hrv_used and inp.get("hrvIsLowConfidence")) or (mode == "full" and not hrv_used):
        confidence = "low"
    else:
        confidence = "high" if mode == "full" else "medium"
    band = "green" if score >= c["greenFrom"] else ("yellow" if score >= c["yellowFrom"] else "red")
    return {"score": score, "band": band, "combinedZ": combined, "confidence": confidence, "isCalibrating": calibrating,
            "contributions": [{"name": n, "weight": w, "zScore": z, "pointsDelta": percent(combined) - percent(combined - part)}
                              for n, w, part, z in parts]}


def recovery_cases():
    cases = []

    def r(value, center, sd, calibrating=False):
        return {"value": value, "center": center, "sd": sd, "calibrating": calibrating}

    typical = {"lnHRV": r(4.0, 4.0, 0.15), "restingHR": r(54, 54, 2.5), "sleepPerformance": 0.85,
               "respiratoryRate": r(14.5, 14.5, 0.4), "temperature": r(35.8, 35.8, 0.15), "spo2": r(96.5, 96.5, 0.8)}

    def add(name, mode="full", sparse=False, **changes):
        inp = dict(typical)
        inp.update(changes)
        inp = {k: v for k, v in inp.items() if v is not None}
        cases.append({"name": name, "input": {"mode": mode, "usesSparseHRV": sparse, "inputs": inp},
                      "expected": {"recovery": recovery(inp, mode, sparse), "tolerance": 1e-9}})

    add("a typical night is about 60")
    add("HRV one SD up", lnHRV=r(4.15, 4.0, 0.15))
    add("HRV one SD down", lnHRV=r(3.85, 4.0, 0.15))
    add("resting heart rate up two SDs", restingHR=r(59, 54, 2.5))
    add("a great night: everything better", lnHRV=r(4.3, 4.0, 0.15), restingHR=r(50, 54, 2.5), sleepPerformance=1.0)
    add("a rough night: everything worse", lnHRV=r(3.6, 4.0, 0.15), restingHR=r(61, 54, 2.5), sleepPerformance=0.55,
        respiratoryRate=r(16.0, 14.5, 0.4), temperature=r(36.4, 35.8, 0.15))
    add("breathing rate off in either direction costs the same", respiratoryRate=r(13.7, 14.5, 0.4))
    add("breathing rate off upwards", respiratoryRate=r(15.3, 14.5, 0.4))
    add("low blood oxygen takes the penalty", spo2=r(94.0, 96.5, 0.8))
    add("blood oxygen slightly low takes none", spo2=r(95.5, 96.5, 0.8))
    add("missing sleep and temperature: weights renormalised", sleepPerformance=None, temperature=None)
    add("only resting heart rate", lnHRV=None, sleepPerformance=None, respiratoryRate=None, temperature=None, spo2=None)
    add("no HRV and no resting heart rate: no score", lnHRV=None, restingHR=None)
    add("extreme values are clamped at three SDs", lnHRV=r(9.0, 4.0, 0.15))
    add("a calibrating baseline lowers confidence", lnHRV=r(4.0, 4.0, 0.15, True))
    add("HRV from a morning sample lowers confidence", hrvIsLowConfidence=True)
    add("full mode without HRV tonight: renormalised, low confidence", lnHRV=None)
    add("lite: typical night", mode="lite", lnHRV=None)
    add("lite ignores HRV even when present", mode="lite", lnHRV=r(4.3, 4.0, 0.15))
    add("lite: resting heart rate down, good sleep", mode="lite", lnHRV=None, restingHR=r(50, 54, 2.5), sleepPerformance=0.98)
    add("lite with sparse HRV: HRV at weight 0.30", mode="lite", sparse=True, lnHRV=r(4.3, 4.0, 0.15))
    add("lite with sparse HRV but none tonight", mode="lite", sparse=True, lnHRV=None)
    return cases


def acwr(days):
    c = CONFIG["strainTarget"]
    if len(days) < c["acwrMinDays"]:
        return None
    chronic_days = min(c["acwrChronicDays"], len(days))
    acute = sum(days[-c["acwrAcuteDays"]:])
    chronic = sum(days[-chronic_days:]) * c["acwrAcuteDays"] / chronic_days
    return acute / chronic if chronic > 0 else None


def strain_target(band, ratio):
    c = CONFIG["strainTarget"]
    low, high = c[band]
    shift = 0.0
    if ratio is not None:
        if ratio > c["acwrSpikeAbove"]:
            shift = c["acwrSpikeShift"]
        if ratio < c["acwrLowBelow"]:
            shift = c["acwrLowShift"]
    top = CONFIG["strain"]["scaleMax"]
    low = min(max(low + shift, 0), top)
    return [low, min(max(high + shift, low), top)]


def strain_target_cases():
    cases = []

    def add(name, band, days):
        ratio = acwr(days)
        cases.append({"name": name, "input": {"band": band, "dailyStrain": days},
                      "expected": {"acwr": ratio, "range": strain_target(band, ratio), "tolerance": 1e-9}})

    steady = [10.0] * 28
    add("green, steady load", "green", steady)
    add("yellow, steady load", "yellow", steady)
    add("red, steady load", "red", steady)
    add("too little history: no ratio, no shift", "green", [12.0] * 13)
    add("a spike week moves the target down", "green", [8.0] * 21 + [16.0] * 7)
    add("a spike on a red day cannot go below zero", "red", [8.0] * 21 + [16.0] * 7)
    add("a lull moves the target up", "yellow", [12.0] * 21 + [5.0] * 7)
    add("fourteen days are enough", "green", [10.0] * 7 + [18.0] * 7)
    add("no load at all: no ratio", "green", [0.0] * 28)
    add("only the last 28 days count", "green", [20.0] * 30 + [10.0] * 28)
    return cases


FILES = {
    "baselines.json": ("Spec 7.1 rolling baseline: median and MAD x madToSD of the latest valid nights before the scored day, winsorised at winsorSD. expected.baseline is null below minNights.", baseline_cases),
    "nightly_hrv.json": ("Spec 7.2 nightly HRV. Times are seconds since 1970. beats: the i-th beat is at firstBeatAt + (ms[0] + ... + ms[i]) / 1000, plus the seconds of each pause with before <= i, and ends interval ms[i]. expected.hrv is null when there is no usable data.", hrv_cases),
    "resting_hr.json": ("Spec 7.3 resting heart rate: lowest rolling mean during the sleep, else the device value. Times are seconds since 1970.", rhr_cases),
    "sleep_need.json": ("Spec 7.4 sleep need: baseline + strain adjustment + debt adjustment - nap credit, in seconds. history is oldest first. expected.debt is the summed shortfall of the previous debtNights nights.", sleep_need_cases),
    "sleep_consistency.json": ("Spec 7.4 sleep consistency: mean over the previous nights of (minutes both periods cover) / (minutes either covers) on a 24-hour clock.", consistency_cases),
    "zones.json": ("Spec 7.5 maximum and resting heart rate and the zone (0 = below zone 1) of each bpm value.", zone_cases),
    "cardio_load.json": ("Spec 7.6 Banister TRIMP of the samples in start..<end and the strain of trimp + extraLoad. Times are seconds since 1970. The calibration cases are the spec's targets.", cardio_cases),
    "recovery.json": ("Spec 7.8 and 7.8b Recovery. Each reading has today's value, the baseline centre and SD, and whether the baseline is still calibrating. lnHRV is the natural log of HRV in ms. expected.recovery is null without HRV and resting heart rate.", recovery_cases),
    "strain_target.json": ("Spec 7.8 recommended strain range per recovery band, shifted by the acute:chronic workload ratio (7.10). dailyStrain is oldest first.", strain_target_cases),
    "strain_scale.json": ("Spec 7.6 strain scale: scaleMax x ln(1 + load/k) / ln(1 + maxLoad/k), clamped to 0...scaleMax.", strain_cases),
}


def main():
    check = "--check" in sys.argv
    stale = []
    for name, (description, make) in FILES.items():
        cases = ",\n".join("  " + json.dumps(case) for case in make())
        text = (
            "{\n"
            f' "description": {json.dumps(description)},\n'
            f' "algoVersion": {json.dumps(CONFIG["algoVersion"])},\n'
            f' "cases": [\n{cases}\n ]\n'
            "}\n"
        )
        path = OUT / name
        if check:
            if not path.exists() or path.read_text() != text:
                stale.append(name)
        else:
            OUT.mkdir(parents=True, exist_ok=True)
            path.write_text(text)
    if stale:
        print("stale fixtures (run Tools/generate_core_fixtures.py and commit):", ", ".join(stale))
        return 1
    print(f"core scoring fixtures: {len(FILES)} files " + ("up to date" if check else "written"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
