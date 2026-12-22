-- Beock schema. Every table carries updated_at (epoch ms, last-writer-wins), a deleted tombstone
-- flag, and seq: a global, monotonically increasing change number used as the sync cursor.

CREATE TABLE meta (key TEXT PRIMARY KEY, value INTEGER NOT NULL);
INSERT INTO meta (key, value) VALUES ('seq', 0);

CREATE TABLE exercises (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  equipment TEXT NOT NULL,
  increment REAL NOT NULL,
  per_side INTEGER NOT NULL DEFAULT 0,
  muscle TEXT NOT NULL,
  category TEXT NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted INTEGER NOT NULL DEFAULT 0,
  seq INTEGER NOT NULL
);

CREATE TABLE plan_days (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  ord INTEGER NOT NULL,
  weekday INTEGER,
  minute_of_day INTEGER,
  updated_at INTEGER NOT NULL,
  deleted INTEGER NOT NULL DEFAULT 0,
  seq INTEGER NOT NULL
);

CREATE TABLE plan_slots (
  id TEXT PRIMARY KEY,
  day_id TEXT,
  exercise_id TEXT,
  ord INTEGER NOT NULL,
  sets INTEGER NOT NULL,
  rep_min INTEGER NOT NULL,
  rep_max INTEGER NOT NULL,
  notes TEXT NOT NULL DEFAULT '',
  rest_seconds INTEGER NOT NULL DEFAULT 90,
  superset_group TEXT,
  archived INTEGER NOT NULL DEFAULT 0,
  target_weight REAL,
  target_weight_set_at INTEGER,
  updated_at INTEGER NOT NULL,
  deleted INTEGER NOT NULL DEFAULT 0,
  seq INTEGER NOT NULL
);

CREATE TABLE sessions (
  id TEXT PRIMARY KEY,
  day_id TEXT,
  started_at INTEGER NOT NULL,
  ended_at INTEGER,
  notes TEXT NOT NULL DEFAULT '',
  updated_at INTEGER NOT NULL,
  deleted INTEGER NOT NULL DEFAULT 0,
  seq INTEGER NOT NULL
);

CREATE TABLE set_logs (
  id TEXT PRIMARY KEY,
  session_id TEXT,
  slot_id TEXT,
  set_number INTEGER NOT NULL,
  weight REAL NOT NULL,
  reps INTEGER,
  rest_seconds INTEGER,
  completed_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted INTEGER NOT NULL DEFAULT 0,
  seq INTEGER NOT NULL
);

CREATE TABLE health_daily (
  id TEXT PRIMARY KEY,            -- "<metric>:<yyyy-MM-dd>"
  metric TEXT NOT NULL,
  day TEXT NOT NULL,
  value REAL NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted INTEGER NOT NULL DEFAULT 0,
  seq INTEGER NOT NULL
);

CREATE INDEX exercises_seq ON exercises(seq);
CREATE INDEX plan_days_seq ON plan_days(seq);
CREATE INDEX plan_slots_seq ON plan_slots(seq);
CREATE INDEX sessions_seq ON sessions(seq);
CREATE INDEX set_logs_seq ON set_logs(seq);
CREATE INDEX health_daily_seq ON health_daily(seq);
CREATE INDEX set_logs_slot ON set_logs(slot_id);
CREATE INDEX sessions_started ON sessions(started_at);
CREATE INDEX health_metric_day ON health_daily(metric, day);
