import CoreModels
import Foundation
import SyncEngine

/// `daily_metrics`: one row per wake date. The column list is the app's open data format; the
/// same table is written as CSV and as JSON. Changing a column is a format change: update
/// `ExportReadme` with it.
enum DailyExport {
    static let columns = [
        "date", "source_profile", "recovery", "recovery_mode", "recovery_confidence", "day_strain",
        "sleep_performance", "sleep_need_min", "hrv_ms", "hrv_metric", "rhr", "resp_rate", "spo2",
        "temp_delta", "asleep_min", "light_min", "deep_min", "rem_min", "awake_min", "sleep_onset",
        "wake_onset", "readiness_1_5", "soreness_1_5", "muscular_load", "algo_version"
    ]

    /// Morning check-in answers of one day.
    struct CheckIn: Equatable, Sendable {
        var readiness: Int?
        var soreness: Int?
    }

    static func table(days: [DayScore], checkIns: [LocalDay: CheckIn]) -> ExportTable {
        var table = ExportTable(columns: columns)
        table.rows = days.map { row(for: $0, checkIn: checkIns[$0.cycle.wakeDay]) }
        return table
    }

    static func row(for day: DayScore, checkIn: CheckIn?) -> [ExportValue] {
        let metrics = day.metrics
        let sleep = day.mainSleep
        let onset = sleep.start.addingTimeInterval(sleep.latencySeconds ?? 0)
        func minutes(_ seconds: Double?) -> ExportValue { .number(seconds.map { $0 / 60 }, decimals: 1) }
        // Some devices (WHOOP through Apple Health) share only asleep and awake, no stages.
        let hasStages = sleep.lightSeconds + sleep.deepSeconds + sleep.remSeconds > 0
        return [
            .text(day.cycle.wakeDay.description),
            .text(metrics.sourceProfileID),
            .integer(metrics.recovery),
            .text(metrics.recoveryMode?.rawValue),
            .text(day.recovery?.confidence.rawValue),
            .number(metrics.dayStrain, decimals: 2),
            .number(metrics.sleepPerformance.map { $0 * 100 }, decimals: 1),
            minutes(metrics.sleepNeedSeconds),
            .number(metrics.hrvMs, decimals: 1),
            .text(metrics.hrvMetric?.rawValue),
            .number(metrics.restingHeartRate, decimals: 1),
            .number(metrics.respiratoryRate, decimals: 2),
            .number(metrics.spo2Percent, decimals: 1),
            .number(metrics.temperatureDeltaCelsius, decimals: 2),
            minutes(sleep.asleepSeconds),
            hasStages ? minutes(sleep.lightSeconds) : .missing,
            hasStages ? minutes(sleep.deepSeconds) : .missing,
            hasStages ? minutes(sleep.remSeconds) : .missing,
            minutes(sleep.awakeSeconds),
            .localInstant(onset, timeZoneID: sleep.timeZoneID),
            .localInstant(sleep.end, timeZoneID: sleep.timeZoneID),
            .integer(checkIn?.readiness),
            .integer(checkIn?.soreness),
            .number(metrics.muscularLoad, decimals: 1),
            .text(metrics.algoVersion)
        ]
    }
}

/// The text file that documents the export.
enum ExportReadme {
    static func text(appVersion: String, algoVersion: String, exportedAt: Date) -> String {
        """
        OpenStrain data export
        Exported \(exportedAt.formatted(.iso8601)) by OpenStrain \(appVersion), scoring version \(algoVersion).
        Everything in this folder is your own data. Scores are wellness estimates, not medical measurements.

        FORMAT
        CSV files are UTF-8 with a header row, comma separated, "." as the decimal mark, empty cell = no value.
        Instants are ISO 8601 in UTC (2026-12-07T01:00:00Z) unless a column says otherwise. Days are YYYY-MM-DD.

        daily_metrics.csv / daily_metrics.json   one row per wake date (the local date you woke up)
          date                 wake date
          source_profile       device profile Recovery was computed from (apple_watch, whoop_hk, sample ...)
          recovery             0-100
          recovery_mode        full | lite (lite = no HRV from the source)
          recovery_confidence  high | medium | low
          day_strain           0-21, from waking until the next waking (the newest day is still running)
          sleep_performance    0-100, time asleep / sleep need
          sleep_need_min       minutes
          hrv_ms, hrv_metric   overnight HRV in ms and what it is: sdnn | rmssd (never compare the two)
          rhr                  resting heart rate, bpm
          resp_rate            breaths per minute
          spo2                 percent
          temp_delta           wrist temperature minus your baseline, degrees C
          asleep_min, light_min, deep_min, rem_min, awake_min   minutes of the main sleep; the three stage columns
                               are empty when the device shares no sleep stages (WHOOP through Apple Health)
          sleep_onset, wake_onset   ISO 8601 with the local UTC offset
          readiness_1_5, soreness_1_5   your morning check-in answers
          muscular_load        load from strength sessions that day, in the same units as cardio load
          algo_version         scoring version that produced the row

        samples/                raw data as stored, every source kept; `source` refers to sources.csv
          heart_rate.csv        timestamp, bpm, context, source
          hrv.csv               timestamp, value_ms, metric, context, source
          rr_intervals.csv      timestamp (the beat ending the interval), ms, source
          resting_hr.csv        day, timestamp, bpm, method, source
          respiratory_rate.csv  timestamp, breaths_per_min, context, source
          spo2.csv              timestamp, percent, source
          wrist_temperature.csv day, timestamp, celsius, kind, source
          vo2max.csv            timestamp, ml_per_kg_min, source
          steps.csv             start, end, count, source
          active_energy.csv     start, end, kcal, source
          body_mass.csv         timestamp, kg, source
          sleep_stages.csv      session_start, session_end, is_nap, stage_start, stage_end, stage, source
          workouts.csv          id, start, end, type, avg_hr, max_hr, kcal, distance_m, trimp, strain, muscular_load, notes, source
          strength_sets.csv     workout_id, exercise_id, order, set_type, reps, weight_kg, duration_s, distance_m, rpe, rir, rest_s, completed_at

        journal.csv             date, question, value (1 = yes, 0 = no, or the 1-5 answer)
        imported_scores.csv     date, source, recovery, day_strain, sleep_performance: scores from another product's export that you imported
        sources.csv             source, name, kind, profile, priority, connected_at
        profile.json            the profile you entered (birth year, sex used in formulas, height, weight, overrides, units)
        routines.json           your workout routines
        personal_records.csv    exercise_id, kind, value, at_weight_kg, achieved_at

        NOT INCLUDED
        Values the app derives and can recompute from the files above (baselines, muscle freshness), and the app's
        internal settings and sync positions. A workout you have started and not finished is kept with the settings;
        it is in the export once you finish it.
        """ + "\n"
    }
}
