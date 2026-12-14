# Arquitetura

## Responsabilidades

O executável principal em COBOL mantém a máquina de estados e emite SQL parametrizado. `bridge.c` adapta chamadas para SQLite e sinais POSIX. `CQSUM`, também em COBOL, é o handler determinístico do exemplo. Não há broker, servidor HTTP ou subprocesso de shell no caminho de execução.

```mermaid
flowchart TD
    P["Cadastro CLI"] --> J["SQLite: jobs"]
    J --> W["Worker COBOL"]
    W --> H["Handler CQSUM"]
    H --> T["Transação por registro"]
    T --> R["records: efeito"]
    T --> C["jobs: checkpoint e lease"]
    T --> A["audit: evento"]
    C --> W
```

## Estados

```mermaid
stateDiagram-v2
    [*] --> pending
    pending --> running: horário elegível e reserva
    running --> done: todos os registros confirmados
    running --> retry: falha ou lease expirado
    running --> dead: tentativas esgotadas
    retry --> running: backoff concluído
    dead --> retry: retry manual
    pending --> cancelled: cancelamento
    retry --> cancelled: cancelamento
    running --> cancelled: cancelamento
```

`done` e `cancelled` são terminais nesta versão. `dead` permite intervenção explícita. Prioridade não causa preempção de um lote em andamento; filas com chegada constante de alta prioridade podem atrasar indefinidamente trabalhos de baixa prioridade.

## Reserva e fencing

A reserva usa `BEGIN IMMEDIATE`, recupera os leases expirados da fila e seleciona um único lote pronto por `priority DESC, run_at, id`. A atualização para running, o token aleatório de 128 bits e o evento started são confirmados juntos. O lock de escrita impede dois workers de reservarem o mesmo lote simultaneamente.

Antes de cada efeito, outra transação verifica `id`, `status=running`, `token` e `lease_until > unixepoch()`. O token identifica uma execução, não uma credencial de autenticação. Um processo que ficou suspenso e voltou após uma nova reserva não pode confirmar registros com seu token antigo.

A validação e a escrita estão dentro do mesmo lock de escrita. Mesmo que o relógio atravesse o instante de expiração durante essa transação curta, outro worker não consegue recuperar o lote antes do commit. A verificação seguinte exige um lease válido. Handlers devem permanecer rápidos e não fazer I/O externo dentro desse lock.

## Unidade atômica

Por registro, uma transação contém:

1. Verificação de propriedade do lote.
2. Cálculo do resultado pelo handler.
3. Inserção em records com chave primária `(job_id,item)`.
4. Atualização de checkpoint, resultado acumulado e lease.
5. Inserção do evento checkpoint na auditoria.

Qualquer erro antes do commit encerra a conexão e desfaz a transação. Se a conexão cair após um commit cujo resultado o processo não observou, o estado persistido continua sendo a referência na próxima reserva. Uma falha entre o último registro e a conclusão retoma com checkpoint=total e apenas finaliza o lote, sujeita ao orçamento de tentativas.

O banco usa WAL, `synchronous=FULL`, foreign keys e busy timeout de 10 segundos. O checkpoint de execução de um lote é um conceito diferente do checkpoint interno do WAL do SQLite.

## Modelo de dados

| Tabela | Conteúdo e invariantes principais |
|---|---|
| jobs | Estado atual, prioridade, horário, tentativas, backoff, checkpoint, resultado, token e lease |
| records | Resultado de cada item confirmado; chave composta evita duplicatas |
| audit | Histórico ordenado, tentativa, checkpoint, ator e detalhe |
| maintenance | Chaves internas; `purge=1` só existe dentro da transação de retenção |

O schema tem versão 2 (`PRAGMA user_version`). `init` é idempotente e migra bancos v1 para v2 com `sql/migrate-v1-v2.sql`, preservando os dados; schema desconhecido ou mais novo é rejeitado, e os demais comandos recusam schema antigo até o `init` migrar. As triggers da auditoria bloqueiam UPDATE sempre e DELETE salvo quando a chave `maintenance.purge=1` — que o comando `purge` só liga dentro da própria transação, de modo que uma queda desfaz flag e exclusões juntas. Nada disso protege contra um administrador que altere o banco diretamente.

## Adaptar o handler

O exemplo está em `src/handlers/sum.cob`, programa `CQSUM`:

| Campo | Direção | Tipo |
|---|---|---|
| item-number | entrada | inteiro nativo assinado de 64 bits |
| current-result | entrada | acumulado confirmado |
| next-result | saída | novo acumulado |
| handler-status | saída | inteiro nativo de 32 bits; 0=sucesso |

Para uma rotina de negócio, adapte o cálculo e o modelo de resultados; as inserções em records ficam no parágrafo `process-job` de `src/cobqueue.cob`. Se o efeito tiver de ocorrer no mesmo banco, mantenha a gravação dentro da transação já aberta. Não use COMMIT/ROLLBACK no handler, não lance `STOP RUN` e informe falha pelo status.

Não há registro dinâmico de handlers, payload JSON ou importador CSV nesta versão. Um handler de importação também precisará persistir a identidade e a versão do arquivo de entrada para que a retomada processe os mesmos dados.

Para sistemas externos, use uma chave de idempotência como `(job_id,item)` no destino ou implemente uma outbox transacional. Uma API externa não participa da transação SQLite; executar de novo pode repetir seu efeito. Ao acrescentar um handler, acrescente testes de interrupção antes e depois de cada fronteira de persistência.

## Referências técnicas

- [Manual do GnuCOBOL](https://gnucobol.sourceforge.io/doc/gnucobol.html)
- [SQLite: WAL e restrições de filesystem](https://www.sqlite.org/wal.html)
- [SQLite: transações](https://www.sqlite.org/lang_transaction.html)
- [SQLite: API de backup](https://www.sqlite.org/backup.html)
