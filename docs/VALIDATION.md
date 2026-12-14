# Validação da entrega 0.2.0

Data: 14/12/2026.

## Executado

- Compilação nativa com GnuCOBOL 3.1.2 e GCC neste ambiente (pacotes
  Ubuntu extraídos localmente), sem avisos do código do projeto.
- Suíte de 23 testes de integração aprovada (16 da 0.1.0 + 7 novos):
  migração v1→v2 com o schema antigo versionado, purge com dry-run e
  filtro de fila, proteção da auditoria restaurada após o purge, JSON
  com escapes/tipos, filtros de listagem, `queues`/`doctor` e token
  fora do `show`.
- Demonstração regenerada de saída real: falha, retomada, `queues`,
  `doctor` e purge com dry-run (`make assets`).

## Preparado, mas não executado neste ambiente

O build Docker/Compose e o smoke de volume continuam definidos no CI
(`.github/workflows/ci.yml`); não foram executados localmente nesta
rodada. A migração foi testada com banco v1 sintético, não com um banco
de produção. Sem benchmark novo nem ensaio de queda de energia.

---

# Validação da entrega 0.1.0

Data: 25/11/2026.

## Executado

- Compilação nativa com GnuCOBOL 3.2.0 e GCC, sem avisos do compilador.
- Adaptador C compilado com `-Wall -Wextra -Werror -std=c11`.
- SQLite 3.46.1 do pacote Debian 13, revisão `3.46.1-7+deb13u2`.
- Suíte de 16 testes de integração aprovada em Linux x86_64 com Python 3.12.
- Demonstração da falha no quarto registro e retomada do checkpoint 3 até 8.
- Inspeção visual da capa e da captura do terminal; GIF gerado de saída real.
- Leitura sintática dos YAMLs de Compose e CI.

A suíte usa o binário COBOL compilado, subprocessos reais e bancos SQLite temporários. Os testes de recuperação usam SIGKILL, SIGSTOP/SIGCONT e SIGTERM. Há seis workers concorrentes em um cenário, um lote de 1.000 registros em outro, e injeção de erros SQLite para verificar rollback.

O ambiente local precisou carregar compilador e bibliotecas de um diretório temporário. O runtime COBOL apresentou um aviso de versão de libxml no host; este projeto não usa recursos XML. Esse aviso não apareceu como erro de compilação nem impediu a aprovação da suíte. A distribuição contém fontes, não esses binários ou bibliotecas temporários.

## Preparado, mas não executado neste ambiente

Não havia Docker Engine/daemon disponível. Portanto, o build da imagem, a execução do Compose e o smoke test de volumes não foram executados aqui. Esses passos estão definidos em `.github/workflows/ci.yml` para validação em um runner com Docker. A configuração YAML foi lida, mas isso não equivale a executar `docker compose config` ou iniciar containers.

Não foram feitos ensaios de queda de energia física, falha real de disco, restauração em hardware diferente ou benchmark de produção. A suíte não constitui promessa de throughput, execução exatamente uma vez em serviços externos ou certificação para operações financeiras.
