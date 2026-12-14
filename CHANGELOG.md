# Changelog

## 0.2.0 — 2026-12-14

Observabilidade, retenção e migração de schema.

- Schema v2 com migração explícita: `init` migra bancos v1 para v2
  preservando lotes, registros e auditoria; comandos recusam schema
  antigo até migrar. Nova tabela `maintenance` e índice
  `(status, updated_at)`.
- Novo comando `queues`: visão global de todas as filas (contagens por
  estado, progresso e próximo vencimento), sem precisar de SQL manual.
- Novo comando `doctor`: integridade, versão do schema, journal,
  contagens, leases expirados, lotes dead e espera mais antiga;
  retorna 1 se a integridade falhar.
- Novo comando `purge [--older-than-days N] [--queue NOME] [--dry-run]`:
  retenção transacional de lotes `done`/`cancelled` antigos, com seus
  registros e auditoria. Lotes `dead` nunca são apagados pelo purge.
  A chave que destrava o DELETE da auditoria vive na mesma transação,
  então uma queda no meio desfaz flag e exclusões juntas.
- `--format json` em `list`, `stats`, `show`, `history`, `queues` e
  `doctor` (números sem aspas, NULL como `null`, escapes corretos).
- `list --status ESTADO` e `--limit N`; `history --limit N`.
- `show` não expõe mais o token do worker (colunas explícitas).
- Suíte de 16 para 23 testes de integração, incluindo migração
  v1→v2 com o schema antigo versionado em `tests/schema_v1.sql`.

## 0.1.0 — 2026-11-25

Primeira versão funcional do CobQueue.

- CLI e política de processamento em COBOL, com adaptador SQLite/POSIX em C.
- Filas, prioridades, agendamento único, deduplicação e backoff.
- Lease por execução, recuperação após interrupção e checkpoint por registro.
- Histórico persistente, cancelamento e retry manual de tarefas dead.
- Handler demonstrativo de soma com falhas controladas.
- Dockerfile em múltiplos estágios, Compose com volume e CI de integração.
- Documentação em português, GIF e captura de execução real.
