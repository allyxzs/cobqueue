-- Migração explícita v1 -> v2 (executada por `cobqueue init`).
-- v2 adiciona a tabela maintenance (chave do purge transacional),
-- torna o DELETE da auditoria condicional a essa chave e indexa
-- (status, updated_at) para purge/relatórios. Nenhum dado é apagado.
BEGIN IMMEDIATE;
CREATE TABLE IF NOT EXISTS maintenance (
 key TEXT PRIMARY KEY,
 value TEXT NOT NULL
);
DROP TRIGGER IF EXISTS audit_no_delete;
CREATE TRIGGER audit_no_delete BEFORE DELETE ON audit
 WHEN NOT EXISTS (SELECT 1 FROM maintenance
                  WHERE key='purge' AND value='1')
 BEGIN SELECT RAISE(ABORT,'audit is append-only'); END;
CREATE INDEX IF NOT EXISTS jobs_status_updated
 ON jobs(status,updated_at);
PRAGMA user_version=2;
COMMIT;
