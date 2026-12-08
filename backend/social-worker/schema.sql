-- Focus Social Relational Schema (compatible with Cloudflare D1 SQLite & Postgres)

CREATE TABLE IF NOT EXISTS users (
  user_id TEXT PRIMARY KEY,
  apple_sub TEXT UNIQUE,
  display_name TEXT NOT NULL,
  monogram TEXT NOT NULL,
  timezone_id TEXT NOT NULL DEFAULT 'America/New_York',
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS pods (
  pod_id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  invite_code TEXT NOT NULL UNIQUE,
  style TEXT NOT NULL DEFAULT 'Brother Pact',
  max_members INTEGER NOT NULL DEFAULT 12,
  creator_id TEXT NOT NULL,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS pod_members (
  pod_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  display_name TEXT NOT NULL,
  role TEXT NOT NULL DEFAULT 'member',
  privacy_tier INTEGER NOT NULL DEFAULT 2,
  pact_opt_in INTEGER NOT NULL DEFAULT 0,
  joined_at TEXT NOT NULL,
  PRIMARY KEY (pod_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_pod_members_user ON pod_members(user_id);

CREATE TABLE IF NOT EXISTS day_ribbons (
  pod_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  local_day_key TEXT NOT NULL,
  payload_json TEXT NOT NULL,
  verified_focus_minutes INTEGER NOT NULL DEFAULT 0,
  longest_unbroken_minutes INTEGER NOT NULL DEFAULT 0,
  updated_at TEXT NOT NULL,
  PRIMARY KEY (pod_id, user_id, local_day_key)
);

CREATE INDEX IF NOT EXISTS idx_day_ribbons_pod_day ON day_ribbons(pod_id, local_day_key);

CREATE TABLE IF NOT EXISTS wagers (
  wager_id TEXT PRIMARY KEY,
  pod_id TEXT NOT NULL,
  title TEXT NOT NULL,
  metric TEXT NOT NULL,
  stake_text TEXT NOT NULL,
  starts_at TEXT NOT NULL,
  ends_at TEXT NOT NULL,
  payload_json TEXT NOT NULL,
  winner_user_id TEXT,
  adjudicated_at TEXT
);

CREATE TABLE IF NOT EXISTS remote_config (
  scope TEXT PRIMARY KEY,
  payload_json TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS diagnostics_reports (
  report_id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  display_name TEXT NOT NULL DEFAULT '',
  app_version TEXT NOT NULL DEFAULT '',
  note TEXT NOT NULL DEFAULT '',
  payload_json TEXT NOT NULL,
  created_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_diagnostics_created ON diagnostics_reports(created_at DESC);
