# Referência da CLI

```text
cobqueue COMANDO [opções]
```

Os nomes dos comandos são em inglês; mensagens e documentação estão em português. `help` e `version` não abrem o banco. As opções não usam a forma `--opcao=valor`; passe opção e valor separadamente. Em caso de repetição, a última ocorrência prevalece.

## Comandos

| Comando | Operação |
|---|---|
| `init` | Cria schema versão 2 ou migra um banco v1, sem apagar dados |
| `queues` | Resumo global de todas as filas por estado |
| `doctor` | Integridade e saúde do banco; retorna 1 se a integridade falhar |
| `purge` | Retenção: apaga lotes done/cancelled antigos (ver abaixo) |
| `enqueue` | Cadastra um lote para o handler `CQSUM` |
| `worker` | Recupera leases expirados da fila e tenta executar lotes |
| `list` | Mostra os últimos 100 lotes da fila, por ID decrescente |
| `stats` | Contagens e registros processados por estado, na fila |
| `show --id N` | Mostra todos os campos de um lote |
| `history --id N` | Mostra a auditoria completa do lote em ordem crescente |
| `recover` | Recupera leases expirados da fila, sem executar lotes |
| `cancel --id N` | Cancela um lote pending, retry ou running |
| `retry --id N` | Reabre um lote dead, conservando o checkpoint |

IDs são globais ao banco. `show`, `history`, `cancel` e `retry` não recebem `--queue`. Consultas com fila usam `default` quando `--queue` é omitida; `queues` e `doctor` são globais e recusam `--queue`. Em `purge`, omitir `--queue` significa todas as filas.

## Opções gerais

| Opção | Padrão | Limites |
|---|---|---|
| `--db PATH` | `cobqueue.db` | Até 500 bytes; diretório já existente |
| `--queue NAME` | `default` | 1–48 bytes; em init, enqueue, worker, list, stats, recover, purge |
| `--format table\|json` | `table` | Em list, stats, show, history, queues, doctor |
| `--status ESTADO` | todos | Só em list: pending, running, retry, done, dead, cancelled |
| `--limit N` | list: 100; history: sem limite | 1–100.000, em list e history |
| `--id N` | obrigatório em comandos por ID | Inteiro decimal positivo, até 10 dígitos |

`init --queue` é aceito por compatibilidade com comandos de fila, mas inicializa o banco inteiro. Textos são UTF-8; limites de campos são em bytes. Espaços no final são removidos; controles ASCII e `|` são rejeitados em nomes/chaves para preservar a saída tabular. Não há suporte a nomes com quebras de linha.

## Cadastro

| Opção | Padrão | Significado |
|---|---|---|
| `--name TEXT` | `batch` | Rótulo de até 80 bytes |
| `--items N` | `10` | De 1 a 1.000.000 registros |
| `--priority N` | `50` | De 0 a 100; maior primeiro |
| `--delay S` | `0` | Atraso de 0 a 31.536.000 segundos |
| `--at EPOCH` | ausente | Timestamp Unix UTC, de 1 a 4.102.444.800 |
| `--max-attempts N` | `3` | De 1 a 20; inclui a tentativa inicial |
| `--retry-base S` | `5` | Base do backoff, de 1 a 3.600 segundos |
| `--key TEXT` | ausente | Chave de deduplicação, até 80 bytes, dentro da fila |
| `--fail-until N` | `0` | Demonstração: falha nas primeiras N tentativas, até 20 |
| `--fail-at N` | `1` | Demonstração: falha antes deste registro, de 1 a items |

`--delay > 0` e `--at` não podem ser usados juntos. Um timestamp passado deixa a tarefa imediatamente elegível. O agendamento depende de um worker em execução e do relógio do host.

Se a chave já existe, o cadastro retorna `DEDUP id=N` com saída 0 e mantém os dados originais. Isso vale também para tarefas concluídas ou canceladas; use uma chave diferente para outro lote. Sem `--key`, cada cadastro cria um novo lote.

## Worker

| Opção | Padrão | Efeito |
|---|---|---|
| `--once` | sim | Tenta no máximo um lote pronto; encerra se não houver |
| `--drain` | não | Continua enquanto houver lotes prontos; não espera os futuros |
| `--watch` | não | Permanece ativo; polling de 250 ms quando ocioso |
| `--lease S` | `30` | Prazo renovado por checkpoint; 2–3.600 segundos |
| `--step-ms N` | `0` | Pausa demonstrativa antes de cada registro; 0–60.000 ms |

A pausa deve ser menor que o lease em milissegundos. Em uso real, deixe margem ampla: o prazo também precisa acomodar processamento e espera pelo lock do SQLite. O busy timeout do banco é de 10 segundos. A retomada de lease expirado respeita o backoff, contado a partir da recuperação.

`SIGTERM` ou `SIGINT` encerra de forma cooperativa: se estiver processando, o worker preserva o último commit, registra a interrupção e agenda retry ou marca dead. Se estiver ocioso, sai com 0. `SIGKILL` exige recuperação por lease.

## Retorno e observabilidade

| Código | Significado |
|---|---|
| `0` | Comando bem-sucedido; worker sem lote também retorna 0 |
| `1` | Falha de banco, schema ou infraestrutura |
| `2` | Comando, argumento ou valor inválido |
| `3` | Worker observou falha, interrupção de lote ou perda de lease |
| `4` | Lote inexistente ou transição manual não permitida |

Em `--drain` e `--watch`, uma falha não impede o processamento de outros lotes. Se houve qualquer falha durante a vida do worker, sua saída final será 3 mesmo que um retry posterior conclua. Logs são escritos em stdout; erros operacionais vão para stderr. `history` pode produzir muita saída em lotes grandes.

`retry` abre um novo ciclo de tentativas, zera o contador do ciclo e restaura o backoff base. O evento `manual_retry` registra o contador anterior. A configuração de falha demonstrativa permanece igual; uma tarefa configurada para falhar em todas as tentativas continuará falhando até que a rotina seja corrigida.

## Retenção (purge)

```bash
cobqueue purge --older-than-days 30 --dry-run   # conta, não apaga
cobqueue purge --older-than-days 30             # todas as filas
cobqueue purge --older-than-days 90 --queue financeiro
```

Apaga, numa única transação, lotes `done`/`cancelled` cujo
`updated_at` é anterior ao corte, junto com seus `records` e eventos de
auditoria. Lotes `dead`, `pending`, `retry` e `running` nunca são
apagados pelo purge — `dead` aguarda intervenção humana. A saída é
`PURGED jobs=N records=N audit=N` (ou `PURGE DRY-RUN ...`). Não há
arquivamento prévio: faça backup antes se precisar do histórico. O
DELETE da auditoria só é destravado pela chave `maintenance` dentro da
própria transação do purge; fora dela, a auditoria continua append-only.

`doctor` imprime métricas `metric|value`: integridade, versão do
schema, journal, contagens, leases expirados, lotes dead e segundos da
espera mais antiga. Ele só relata — não recupera leases nem corrige
nada. Com `--format json`, todas as consultas emitem um array JSON de
objetos (números sem aspas, NULL como `null`).

## Outra fila no Docker

```bash
docker compose run --rm cli enqueue --queue financeiro --name conciliacao --items 500
docker compose run --rm cli worker --queue financeiro --drain
docker compose run --rm cli stats --queue financeiro
```

Para acompanhamento contínuo dessa fila, execute `worker --queue financeiro --watch` em um serviço ou processo dedicado.
