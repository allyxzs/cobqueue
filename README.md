<div align="center">

![CobQueue — processamento em lote com recuperação](docs/assets/cover.png)

# CobQueue

**O lote pode parar. O progresso confirmado fica.**

Filas persistentes · Agendamento · Prioridades · Retentativas · Checkpoints · Auditoria · Retenção

[![CI](https://github.com/allyxzs/cobqueue/actions/workflows/ci.yml/badge.svg)](https://github.com/allyxzs/cobqueue/actions/workflows/ci.yml)
[![Licença MIT](https://img.shields.io/badge/licen%C3%A7a-MIT-blue.svg)](LICENSE)
![Versão 0.2.0](https://img.shields.io/badge/vers%C3%A3o-0.2.0-teal.svg)
![COBOL](https://img.shields.io/badge/COBOL-GnuCOBOL-navy.svg)
![SQLite](https://img.shields.io/badge/SQLite-WAL-003B57.svg)

[Começar](#começar-com-docker) · [Demonstração](#veja-a-retomada) · [Comandos](docs/CLI.md) · [Arquitetura](docs/ARCHITECTURE.md)

</div>

---

## Por que existe

Um processo interrompido no registro 7.431 não deveria obrigar uma equipe a recomeçar o lote inteiro nem a adivinhar quais registros foram confirmados.

O **CobQueue** mantém uma fila no SQLite, reserva cada lote para um worker e registra o progresso em transações curtas. Após uma falha, o próximo worker parte do último checkpoint confirmado. Se as tentativas se esgotarem, o lote continua disponível no estado `dead`, com histórico e resultados parciais.

**Esta é uma primeira versão funcional para estudo e evolução.** Ela oferece uma CLI e um handler demonstrativo em COBOL que processa os números de `1` a `N`, persiste cada registro e calcula a soma. O núcleo de filas é real; a integração com uma rotina empresarial específica deve ser implementada no handler. Não há execução de comandos de shell enviados como tarefas.

## Veja a retomada

![Demonstração do CobQueue: falha, checkpoint e retomada](docs/assets/demo.gif)

*Saída real do executável, renderizada em um painel de terminal. O lote falha antes do registro 4, conserva o checkpoint 3 e conclui na segunda tentativa com resultado 36.*

<details>
<summary>Ver captura estática da execução</summary>

![Lotes concluídos após recuperação](docs/assets/terminal.png)

</details>

Para reproduzir localmente: `make demo`. O script usa um banco temporário separado.

### Novidades da 0.2.0

![Visão global das filas e doctor](docs/assets/observability.png)

![Retenção com dry-run antes de apagar](docs/assets/purge.png)

```bash
./build/cobqueue queues                    # todas as filas de uma vez
./build/cobqueue doctor                    # integridade e saúde do banco
./build/cobqueue list --status dead --format json
./build/cobqueue purge --older-than-days 30 --dry-run   # só conta
./build/cobqueue purge --older-than-days 30             # apaga de verdade
```

Banco criado pela 0.1.0? Rode `./build/cobqueue init` uma vez: o schema
migra de v1 para v2 preservando lotes, registros e auditoria.

## O que está implementado

| Recurso | Comportamento nesta versão |
|---|---|
| Filas | Filas lógicas independentes, criadas ao cadastrar o primeiro lote |
| Agendamento | Execução única por atraso em segundos ou timestamp UTC |
| Prioridades | De `0` a `100`; valores maiores primeiro, entre os lotes prontos |
| Retentativas | Backoff exponencial, limite de tentativas e estado `dead` |
| Checkpoints | Um por registro; resultado, progresso e evento de auditoria na mesma transação |
| Recuperação | Lease expirado volta para retry, preservando registros confirmados |
| Concorrência | Vários workers no mesmo host; reserva transacional e token por execução |
| Idempotência de cadastro | `--key` impede duplicação dentro da mesma fila |
| Auditoria | Cadastro, reserva, checkpoint, falha, retomada, conclusão e ações manuais |
| Operação | Listagem com filtro/limite, estatísticas, inspeção sem token, cancelamento e retry manual |
| Visão global | `queues` resume todas as filas; `doctor` checa integridade, leases e espera |
| Saída JSON | `--format json` nas consultas, para scripts e monitoramento |
| Retenção | `purge` apaga lotes terminais antigos (com `--dry-run`); `dead` fica para intervenção |
| Migração | Schema v2; `init` migra bancos v1 preservando os dados |

## Começar com Docker

Requisitos: Docker Engine e Docker Compose v2.

```bash
# Constrói a imagem, inicializa o volume e inicia o worker
# A inicialização é idempotente.
docker compose up -d --build

# Cadastra um lote de 1.000 registros
docker compose run --rm cli enqueue \
  --name fechamento-diario --items 1000 --priority 90 \
  --key fechamento-demo-001

# Consulta o processamento
docker compose run --rm cli list
docker compose run --rm cli stats
docker compose run --rm cli history --id 1
```

O banco fica no volume `queue-data`, em `/data/cobqueue.db`. `docker compose down` preserva esse volume; `docker compose down -v` o apaga. Os serviços executam como usuário sem privilégios e não expõem portas.

Para acompanhar o worker:

```bash
docker compose logs -f worker
```

Para executar três workers na mesma fila e no mesmo host:

```bash
docker compose up -d --scale worker=3
```

A CLI e o worker usam a fila `default` por padrão. Outras filas precisam de workers com o mesmo `--queue`; veja [CLI](docs/CLI.md).

## Executar sem Docker

Ambiente de referência: Linux, GnuCOBOL 3.2, SQLite 3.46.1 e GCC. Python 3 participa da geração do header SQL e dos testes; não é necessário para executar o binário compilado.

```bash
# Debian 13 / derivados com esses pacotes disponíveis
sudo apt-get update
sudo apt-get install -y gnucobol gcc make libsqlite3-dev python3

make
./build/cobqueue init
./build/cobqueue enqueue --name exemplo --items 100 --priority 80
./build/cobqueue worker --drain
./build/cobqueue list
```

Use `--db /caminho/fila.db` em todos os comandos para escolher outro banco. O diretório precisa existir e permitir gravação. Windows pode usar Docker ou WSL2; execução nativa em Windows não foi validada.

## Um erro que se recupera

Este exemplo usa uma fila separada. O handler falha antes do quarto registro apenas na primeira tentativa:

```bash
./build/cobqueue enqueue --queue demo --name fechamento \
  --items 8 --priority 90 --fail-until 1 --fail-at 4 --retry-base 1

./build/cobqueue worker --queue demo --once
# START id=... attempt=1 checkpoint=0
# FAILED id=... event=retry_scheduled
# A saída 3 indica a falha registrada; o checkpoint ficou em 3.

./build/cobqueue worker --queue demo --watch
# Na segunda tentativa: checkpoint=3 → checkpoint=8; result=36.
# Ctrl+C encerra o worker.
```

As opções `--fail-until` e `--fail-at` existem para demonstração e testes. Sem elas, o handler não injeta falhas.

## Agendar e priorizar

```bash
# Elegível em 60 segundos
./build/cobqueue enqueue --name relatorio --delay 60 --priority 20

# Execução única em uma data UTC; date -d é sintaxe GNU/Linux
./build/cobqueue enqueue --name fechamento-agendado \
  --at "$(date -u -d '2030-01-15 02:00:00' +%s)" --priority 100

# Permanece ativo e acompanha o horário das tarefas
./build/cobqueue worker --watch
```

`--once` tenta um lote pronto. `--drain` processa os lotes prontos e termina quando não encontra outro; ele não espera agendamentos nem retries futuros. `--watch` continua consultando a fila a cada 250 ms quando ocioso.

A prioridade se aplica **entre lotes**, sem interromper um lote já em execução. O desempate usa horário de elegibilidade e ID. Não há agendamentos recorrentes ou expressões cron nesta versão.

## Como a recuperação funciona

1. O worker reserva o lote dentro de `BEGIN IMMEDIATE` e recebe um token exclusivo.
2. Cada registro confirma seu resultado, o checkpoint e a auditoria em uma única transação.
3. O lease é renovado a cada checkpoint. Antes de gravar, o worker verifica token, estado e prazo.
4. Uma falha conhecida agenda outra tentativa com backoff. Uma interrupção abrupta deixa o lote reservado até o lease expirar.
5. Um worker ativo ou o comando `recover` recupera os leases expirados da fila selecionada. Se não houver tentativas restantes, o estado passa a `dead`.

O backoff é `min(3600, retry_base × 2^(tentativa−1))` segundos. Uma interrupção também consome uma tentativa. O padrão é 3 tentativas totais e lease de 30 segundos.

**Limite da garantia:** a execução de um handler pode ser repetida. No handler incluído, os efeitos no SQLite e o checkpoint são atômicos, e `(job_id, item)` é único. Chamadas externas, como pagamentos, e-mails ou gravações em outro sistema, precisam de idempotência própria ou de um padrão outbox; o projeto não promete execução exatamente uma vez fora do banco.

## Testes e qualidade

```bash
make test

# Mesma suíte dentro do ambiente de compilação Docker
docker build --target test -t cobqueue:test .
```

A suíte de **23 testes de integração** cobre:

- Lote de 1.000 registros, soma final e integridade do banco.
- Prioridades, desempate, isolamento de filas e agendamento real.
- Retry, backoff, limite de tentativas e checkpoint preservado.
- Produtores concorrentes com a mesma chave e seis workers simultâneos.
- Encerramento com `SIGKILL`, parada por `SIGTERM` e worker antigo retomado após perder o lease.
- Cancelamento durante execução, parâmetros inválidos, SQL com apóstrofos e proteção da auditoria.
- Migração v1→v2 com dados preservados, purge com dry-run/filtro de fila e proteção da auditoria restaurada.
- JSON com escapes e tipos, filtros de listagem, `queues`/`doctor` e token fora do `show`.

O workflow de CI compila, executa os testes, constrói a imagem final e verifica a persistência por volume. Consulte [o registro de validação desta entrega](docs/VALIDATION.md) para distinguir o que foi executado localmente do que está configurado para CI.

## Organização do código

| Caminho | Responsabilidade |
|---|---|
| `src/cobqueue.cob` | CLI, políticas de fila, agendamento, retry e ciclo de processamento |
| `src/handlers/sum.cob` | Handler demonstrativo e contrato simples para evolução |
| `src/bridge.c` | Adaptador SQLite/POSIX: bindings, sinais, espera e saída tabular |
| `sql/schema.sql` | Schema, índices e proteção contra alteração da auditoria |
| `tests/test_queue.py` | Testes reais contra o executável COBOL |
| `scripts/` | Demonstração, geração do header e reprodução dos materiais visuais |
| `docs/` | CLI, arquitetura, operação e validação |

A política de processamento e o handler são escritos em COBOL. O adaptador C não decide prioridades, retries ou transições de estado. SQLite é a única dependência de armazenamento.

## Escopo e próximos passos

O MVP foi projetado para um único host com disco local. SQLite serializa escritas; aumentar workers não garante ganho em tarefas limitadas por escrita. Cada registro gera um checkpoint e um evento, portanto bancos e histórico crescem com o volume processado.

Não há interface web, autenticação, criptografia de dados, cluster distribuído, retenção agendada automática (o `purge` é manual ou via cron do sistema) ou auditoria criptograficamente inviolável. As triggers protegem a auditoria contra mudanças acidentais; quem controla o arquivo do banco pode alterar o schema. Permissões do sistema operacional delimitam o acesso.

Evoluções possíveis: handlers de importação e conciliação, processamento por blocos, cron, exportação de métricas e arquivamento antes do purge. Veja [como adaptar o handler](docs/ARCHITECTURE.md#adaptar-o-handler) e [como operar e fazer backup](docs/OPERATIONS.md).

## Licença

[MIT](LICENSE). Código aberto para estudar, adaptar e evoluir.
