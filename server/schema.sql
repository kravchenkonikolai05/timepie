-- Apply with: npx wrangler d1 execute timepie-friends --remote --file=schema.sql
-- A database made before groups had names needs, once:
--   npx wrangler d1 execute timepie-friends --remote --command="ALTER TABLE groups ADD COLUMN name TEXT"
-- and one made before live timers needs, once:
--   npx wrangler d1 execute timepie-friends --remote --command="ALTER TABLE members ADD COLUMN live TEXT; ALTER TABLE members ADD COLUMN live_since TEXT; ALTER TABLE members ADD COLUMN live_seen TEXT"
-- and one made before people and friends (2.9.0) needs, once, before this file:
--   npx wrangler d1 execute timepie-friends --remote --command="ALTER TABLE members ADD COLUMN person TEXT; DROP TABLE IF EXISTS global_weeks; DROP TABLE IF EXISTS global_members"

CREATE TABLE IF NOT EXISTS groups (
  code TEXT PRIMARY KEY,
  -- Shared by everyone in it; null shows the code instead.
  name TEXT,
  created_at TEXT NOT NULL
);

-- One row per person per group. `weeks` is the JSON the app last sent: a few weeks of
-- totals and slices, replaced whole on every push, so it can never drift from the app.
CREATE TABLE IF NOT EXISTS members (
  group_code TEXT NOT NULL REFERENCES groups(code),
  id TEXT NOT NULL,
  token_hash TEXT NOT NULL,
  name TEXT NOT NULL,
  weeks TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  -- A timer running right now: { name, colorSlot } as JSON, when it started and when the
  -- app last said it still was, both by the server's clock. Null when nothing's running.
  live TEXT,
  live_since TEXT,
  live_seen TEXT,
  -- The person behind the row, for apps from 2.9.0 on. Null for older ones.
  person TEXT,
  PRIMARY KEY (group_code, id)
);

CREATE INDEX IF NOT EXISTS members_person ON members (person);

-- One row per person, whatever groups they're in: what their friends see. `weeks` is
-- like a member's, and so is the running timer.
CREATE TABLE IF NOT EXISTS people (
  id TEXT PRIMARY KEY,
  token_hash TEXT NOT NULL,
  name TEXT NOT NULL,
  weeks TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  live TEXT,
  live_since TEXT,
  live_seen TEXT
);

-- Two people who are friends, kept once with the smaller id as `a`.
CREATE TABLE IF NOT EXISTS friendships (
  a TEXT NOT NULL,
  b TEXT NOT NULL,
  created_at TEXT NOT NULL,
  PRIMARY KEY (a, b)
);
CREATE INDEX IF NOT EXISTS friendships_b ON friendships (b);

-- A code someone sends a friend. It works once, for a week, and a new one replaces it.
CREATE TABLE IF NOT EXISTS friend_codes (
  code TEXT PRIMARY KEY,
  person TEXT NOT NULL,
  created_at TEXT NOT NULL
);

-- A friend asked into a group, until they join or decline.
CREATE TABLE IF NOT EXISTS invites (
  person TEXT NOT NULL,
  group_code TEXT NOT NULL REFERENCES groups(code),
  from_person TEXT,
  created_at TEXT NOT NULL,
  PRIMARY KEY (person, group_code)
);
