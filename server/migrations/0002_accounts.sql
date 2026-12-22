-- Accounts. Every data row now belongs to a user and is keyed by (user_id, id), because client ids
-- (for example health_daily's "steps:2026-12-15") collide across users. Rows that existed before
-- accounts keep user_id '' until the first account is created, which claims them.

CREATE TABLE users (
  id TEXT PRIMARY KEY,
  email TEXT UNIQUE,
  name TEXT,
  apple_sub TEXT UNIQUE,
  password_hash TEXT,
  password_salt TEXT,
  created_at INTEGER NOT NULL
);

-- Only SHA-256 hashes of bearer tokens are stored.
CREATE TABLE auth_tokens (
  token_hash TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  kind TEXT NOT NULL CHECK (kind IN ('session', 'mcp')),
  created_at INTEGER NOT NULL,
  last_used_at INTEGER NOT NULL
);
CREATE INDEX auth_tokens_user ON auth_tokens(user_id, kind);

-- SQLite can't change a primary key, so each data table is rebuilt.

CREATE TABLE exercises_new (
  user_id TEXT NOT NULL DEFAULT '',
  id TEXT NOT NULL,
  name TEXT NOT NULL,
  equipment TEXT NOT NULL,
  increment REAL NOT NULL,
  per_side INTEGER NOT NULL DEFAULT 0,
  muscle TEXT NOT NULL,
  category TEXT NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted INTEGER NOT NULL DEFAULT 0,
  seq INTEGER NOT NULL,
  PRIMARY KEY (user_id, id)
);
INSERT INTO exercises_new (user_id, id, name, equipment, increment, per_side, muscle, category, updated_at, deleted, seq)
  SELECT '', id, name, equipment, increment, per_side, muscle, category, updated_at, deleted, seq FROM exercises;
DROP TABLE exercises;
ALTER TABLE exercises_new RENAME TO exercises;

CREATE TABLE plan_days_new (
  user_id TEXT NOT NULL DEFAULT '',
  id TEXT NOT NULL,
  name TEXT NOT NULL,
  ord INTEGER NOT NULL,
  weekday INTEGER,
  minute_of_day INTEGER,
  updated_at INTEGER NOT NULL,
  deleted INTEGER NOT NULL DEFAULT 0,
  seq INTEGER NOT NULL,
  PRIMARY KEY (user_id, id)
);
INSERT INTO plan_days_new (user_id, id, name, ord, weekday, minute_of_day, updated_at, deleted, seq)
  SELECT '', id, name, ord, weekday, minute_of_day, updated_at, deleted, seq FROM plan_days;
DROP TABLE plan_days;
ALTER TABLE plan_days_new RENAME TO plan_days;

CREATE TABLE plan_slots_new (
  user_id TEXT NOT NULL DEFAULT '',
  id TEXT NOT NULL,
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
  seq INTEGER NOT NULL,
  PRIMARY KEY (user_id, id)
);
INSERT INTO plan_slots_new (user_id, id, day_id, exercise_id, ord, sets, rep_min, rep_max, notes, rest_seconds,
    superset_group, archived, target_weight, target_weight_set_at, updated_at, deleted, seq)
  SELECT '', id, day_id, exercise_id, ord, sets, rep_min, rep_max, notes, rest_seconds,
    superset_group, archived, target_weight, target_weight_set_at, updated_at, deleted, seq FROM plan_slots;
DROP TABLE plan_slots;
ALTER TABLE plan_slots_new RENAME TO plan_slots;

CREATE TABLE sessions_new (
  user_id TEXT NOT NULL DEFAULT '',
  id TEXT NOT NULL,
  day_id TEXT,
  started_at INTEGER NOT NULL,
  ended_at INTEGER,
  notes TEXT NOT NULL DEFAULT '',
  updated_at INTEGER NOT NULL,
  deleted INTEGER NOT NULL DEFAULT 0,
  seq INTEGER NOT NULL,
  PRIMARY KEY (user_id, id)
);
INSERT INTO sessions_new (user_id, id, day_id, started_at, ended_at, notes, updated_at, deleted, seq)
  SELECT '', id, day_id, started_at, ended_at, notes, updated_at, deleted, seq FROM sessions;
DROP TABLE sessions;
ALTER TABLE sessions_new RENAME TO sessions;

CREATE TABLE set_logs_new (
  user_id TEXT NOT NULL DEFAULT '',
  id TEXT NOT NULL,
  session_id TEXT,
  slot_id TEXT,
  set_number INTEGER NOT NULL,
  weight REAL NOT NULL,
  reps INTEGER,
  rest_seconds INTEGER,
  completed_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted INTEGER NOT NULL DEFAULT 0,
  seq INTEGER NOT NULL,
  PRIMARY KEY (user_id, id)
);
INSERT INTO set_logs_new (user_id, id, session_id, slot_id, set_number, weight, reps, rest_seconds, completed_at,
    updated_at, deleted, seq)
  SELECT '', id, session_id, slot_id, set_number, weight, reps, rest_seconds, completed_at,
    updated_at, deleted, seq FROM set_logs;
DROP TABLE set_logs;
ALTER TABLE set_logs_new RENAME TO set_logs;

CREATE TABLE health_daily_new (
  user_id TEXT NOT NULL DEFAULT '',
  id TEXT NOT NULL,               -- "<metric>:<yyyy-MM-dd>"
  metric TEXT NOT NULL,
  day TEXT NOT NULL,
  value REAL NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted INTEGER NOT NULL DEFAULT 0,
  seq INTEGER NOT NULL,
  PRIMARY KEY (user_id, id)
);
INSERT INTO health_daily_new (user_id, id, metric, day, value, updated_at, deleted, seq)
  SELECT '', id, metric, day, value, updated_at, deleted, seq FROM health_daily;
DROP TABLE health_daily;
ALTER TABLE health_daily_new RENAME TO health_daily;

CREATE INDEX exercises_seq ON exercises(user_id, seq);
CREATE INDEX plan_days_seq ON plan_days(user_id, seq);
CREATE INDEX plan_slots_seq ON plan_slots(user_id, seq);
CREATE INDEX sessions_seq ON sessions(user_id, seq);
CREATE INDEX set_logs_seq ON set_logs(user_id, seq);
CREATE INDEX health_daily_seq ON health_daily(user_id, seq);
CREATE INDEX set_logs_slot ON set_logs(user_id, slot_id);
CREATE INDEX sessions_started ON sessions(user_id, started_at);
CREATE INDEX health_metric_day ON health_daily(user_id, metric, day);
