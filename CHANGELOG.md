# Changelog

## 0.1.0 — 2026-11-25

Primeira versão funcional do CobQueue.

- CLI e política de processamento em COBOL, com adaptador SQLite/POSIX em C.
- Filas, prioridades, agendamento único, deduplicação e backoff.
- Lease por execução, recuperação após interrupção e checkpoint por registro.
- Histórico persistente, cancelamento e retry manual de tarefas dead.
- Handler demonstrativo de soma com falhas controladas.
- Dockerfile em múltiplos estágios, Compose com volume e CI de integração.
- Documentação em português, GIF e captura de execução real.
