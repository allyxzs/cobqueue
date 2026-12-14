BEGIN IMMEDIATE;
CREATE TABLE IF NOT EXISTS jobs (
 id INTEGER PRIMARY KEY AUTOINCREMENT,
 queue TEXT NOT NULL CHECK(length(queue) BETWEEN 1 AND 48),
 name TEXT NOT NULL CHECK(length(name) BETWEEN 1 AND 80),
 dedup_key TEXT,
 priority INTEGER NOT NULL CHECK(priority BETWEEN 0 AND 100),
 status TEXT NOT NULL DEFAULT 'pending'
  CHECK(status IN ('pending','running','retry','done','dead','cancelled')),
 run_at INTEGER NOT NULL,
 attempts INTEGER NOT NULL DEFAULT 0 CHECK(attempts>=0),
 max_attempts INTEGER NOT NULL CHECK(max_attempts BETWEEN 1 AND 20),
 retry_base INTEGER NOT NULL CHECK(retry_base BETWEEN 1 AND 3600),
 retry_delay INTEGER NOT NULL,
 total INTEGER NOT NULL CHECK(total BETWEEN 1 AND 1000000),
 checkpoint INTEGER NOT NULL DEFAULT 0 CHECK(checkpoint BETWEEN 0 AND total),
 result INTEGER NOT NULL DEFAULT 0,
 fail_until INTEGER NOT NULL DEFAULT 0,
 fail_at INTEGER NOT NULL DEFAULT 1,
 token TEXT,
 lease_until INTEGER,
 last_error TEXT NOT NULL DEFAULT '',
 created_at INTEGER NOT NULL DEFAULT (unixepoch()),
 updated_at INTEGER NOT NULL DEFAULT (unixepoch()),
 UNIQUE(queue, dedup_key),
 CHECK((status='running' AND token IS NOT NULL AND lease_until IS NOT NULL)
    OR (status<>'running' AND token IS NULL AND lease_until IS NULL))
);
CREATE INDEX IF NOT EXISTS jobs_ready ON jobs(queue,status,priority DESC,run_at,id);
CREATE INDEX IF NOT EXISTS jobs_expired ON jobs(status,lease_until);
CREATE INDEX IF NOT EXISTS jobs_status_updated ON jobs(status,updated_at);
CREATE TABLE IF NOT EXISTS maintenance (
 key TEXT PRIMARY KEY,
 value TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS records (
 job_id INTEGER NOT NULL REFERENCES jobs(id),
 item INTEGER NOT NULL CHECK(item>0),
 value INTEGER NOT NULL,
 PRIMARY KEY(job_id,item)
);
CREATE TABLE IF NOT EXISTS audit (
 id INTEGER PRIMARY KEY AUTOINCREMENT,
 job_id INTEGER NOT NULL REFERENCES jobs(id),
 event TEXT NOT NULL,
 attempt INTEGER NOT NULL,
 checkpoint INTEGER NOT NULL,
 actor TEXT NOT NULL,
 detail TEXT NOT NULL,
 created_at INTEGER NOT NULL DEFAULT (unixepoch())
);
CREATE INDEX IF NOT EXISTS audit_job ON audit(job_id,id);
CREATE TRIGGER IF NOT EXISTS audit_no_update BEFORE UPDATE ON audit
 BEGIN SELECT RAISE(ABORT,'audit is append-only'); END;
CREATE TRIGGER IF NOT EXISTS audit_no_delete BEFORE DELETE ON audit
 WHEN NOT EXISTS (SELECT 1 FROM maintenance
                  WHERE key='purge' AND value='1')
 BEGIN SELECT RAISE(ABORT,'audit is append-only'); END;
PRAGMA user_version=2;
COMMIT;
