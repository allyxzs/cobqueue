# Operação e recuperação

## Armazenamento

Use disco local e mantenha todos os workers no mesmo host. Não compartilhe o arquivo WAL via NFS/SMB entre máquinas. O banco, `-wal` e `-shm` devem permanecer no mesmo diretório. Não remova esses arquivos com processos ativos.

A durabilidade depende do filesystem, do dispositivo e da preservação do volume. Checkpoints não substituem backups. SQLite serializa escritas; handlers que esperam rede ou seguram transações longas prejudicam todos os workers.

Proteja o diretório com permissões do sistema operacional. O runtime Docker usa UID/GID 10001. Com bind mounts, prepare a propriedade/permissões antes de iniciar; o volume nomeado do Compose é o caminho padrão.

## Inspecionar um incidente

```bash
./build/cobqueue list --queue default
./build/cobqueue show --id 1
./build/cobqueue history --id 1
```

Se o worker desapareceu, aguarde o prazo e execute `recover --queue default`, ou mantenha um worker `--watch` ativo. A recuperação não é imediata após SIGKILL: aguarda lease e backoff. O comando não rouba lotes com lease ainda válido.

Depois de entender e corrigir a falha de um lote dead:

```bash
./build/cobqueue retry --id 1
./build/cobqueue worker --watch
```

O checkpoint permanece. `retry` não apaga os resultados, não reinicia desde o primeiro item e não altera automaticamente a causa da falha.

## Encerrar ou cancelar

`docker compose stop worker` envia SIGTERM. Uma tarefa em andamento registra a interrupção e vai a retry ou dead. O tempo de encerramento deve exceder a duração máxima de uma transação mais o busy timeout; o Compose reserva 15 segundos para o handler curto incluído.

`cancel --id N` invalida o token de um lote ativo e preserva os registros já confirmados. Um worker pode terminar a transação que já detinha antes de o cancelamento adquirir o lock. Depois de o cancelamento ser confirmado, ele não consegue gravar outro item.

## Backup consistente

A ferramenta sqlite3 é opcional na instalação nativa e já existe na imagem runtime. Use sua API de backup, sem copiar apenas o arquivo `.db` enquanto o WAL estiver ativo:

```bash
sqlite3 cobqueue.db ".backup 'cobqueue-backup.db'"
sqlite3 cobqueue-backup.db 'PRAGMA integrity_check;'
```

No Docker, com a imagem construída e o volume inicializado:

```bash
docker compose run --rm --entrypoint sqlite3 cli \
  /data/cobqueue.db ".backup '/data/cobqueue-backup.db'"
docker compose run --rm --entrypoint sqlite3 cli \
  /data/cobqueue-backup.db 'PRAGMA integrity_check;'
```

Esse backup ainda está no mesmo volume: exporte-o para armazenamento independente conforme a política operacional. Para uma restauração sem perder efeitos externos recentes, use janela de manutenção: pare produtores e workers, faça o backup e valide antes de retomar. Um backup online é consistente como banco, mas uma restauração posterior pode voltar no tempo e repetir efeitos externos.

Na restauração, feche todas as conexões, restaure em um diretório limpo, valide a integridade e a versão do schema, e aponte `--db` para o arquivo restaurado. Lotes salvos como running só serão recuperados após o lease expirar. Nunca misture o backup com arquivos WAL/SHM de outra versão do banco.

## Crescimento e manutenção

Monitore com `cobqueue doctor` (integridade, leases expirados, dead,
espera mais antiga) e `cobqueue queues` (todas as filas). Para conter o
crescimento, rode a retenção periodicamente — por exemplo, via cron do
sistema, sempre com um `--dry-run` de conferência antes de automatizar:

```bash
./build/cobqueue purge --older-than-days 30 --dry-run
./build/cobqueue purge --older-than-days 30
```

O purge apaga apenas lotes `done`/`cancelled` antigos, com registros e
auditoria, numa transação. Não há arquivamento: se o histórico importa,
faça o backup consistente antes. Lotes `dead` nunca são apagados pelo
purge. Não desative as triggers de auditoria como rotina operacional.
Um disco cheio causa erro e rollback, mas exige liberar espaço para que
o trabalho possa continuar. Bancos da 0.1.0 migram com um único
`cobqueue init` (schema v1→v2, dados preservados); faça backup antes
de migrar em produção.

Mantenha relógio do host sincronizado e atualize SQLite por pacotes com correções do fornecedor. Saltos de relógio afetam agendamentos e leases. Não há criptografia, controle de usuários ou serviço de rede integrado.
