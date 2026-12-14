       >>source format free
identification division.
program-id. cobqueue.
environment division.
configuration section.
repository. function all intrinsic.
data division.
working-storage section.
01 command-name pic x(32).
01 arg pic x(4096).
01 option-name pic x(64).
01 arg-count binary-long.
01 arg-index binary-long.
01 rc binary-long.
01 stop-flag binary-long value 0.
01 changed binary-long.
01 char-index binary-long.
01 n binary-long-long signed.
01 db-path pic x(512) value 'cobqueue.db'.
01 queue-name pic x(48) value 'default'.
01 job-name pic x(80) value 'batch'.
01 dedup-key pic x(80) value spaces.
01 worker-mode pic x(8) value 'once'.
01 job-token pic x(32).
01 event-name pic x(32).
01 detail-text pic x(160).
01 actor-name pic x(32) value 'cli'.
01 sql-text pic x(8192).
01 found-job binary-char value 0.
01 owned-job binary-char value 0.
01 worker-failed binary-char value 0.
01 doctor-failed binary-char value 0.
01 dry-run-flag binary-char value 0.
01 queue-set binary-char value 0.
01 queue-all binary-long-long signed value 1.
01 output-format pic x(8) value 'table'.
01 status-filter pic x(16) value spaces.
01 integrity-text pic x(64) value spaces.
01 journal-text pic x(16) value spaces.
01 purge-cond pic x(200) value
  "status IN ('done','cancelled') AND updated_at<unixepoch()-:days*86400".
01 limit-value binary-long-long signed value 0.
01 purge-days binary-long-long signed value 30.
01 purged-jobs binary-long-long signed value 0.
01 purged-records binary-long-long signed value 0.
01 purged-audit binary-long-long signed value 0.
01 job-id binary-long-long signed value 0.
01 priority-value binary-long-long signed value 50.
01 delay-seconds binary-long-long signed value 0.
01 at-time binary-long-long signed value 0.
01 total-items binary-long-long signed value 10.
01 max-attempts binary-long-long signed value 3.
01 retry-base binary-long-long signed value 5.
01 retry-delay binary-long-long signed value 5.
01 fail-until binary-long-long signed value 0.
01 fail-at binary-long-long signed value 1.
01 lease-seconds binary-long-long signed value 30.
01 step-ms binary-long-long signed value 0.
01 attempt-no binary-long-long signed value 0.
01 checkpoint-no binary-long-long signed value 0.
01 result-value binary-long-long signed value 0.
01 next-item binary-long-long signed value 0.
01 new-result binary-long-long signed value 0.
01 schema-version binary-long-long signed value 0.
01 recovery-cutoff binary-long-long signed value 0.
01 printed-number pic Z(18)9.
procedure division.
main.
    accept arg-count from argument-number
    if arg-count = 0 perform show-help stop run returning 0 end-if
    accept command-name from argument-value
    if command-name = 'help' or '--help' or '-h'
        perform show-help stop run returning 0
    end-if
    if command-name = 'version' or '--version'
        display 'CobQueue 0.2.0' stop run returning 0
    end-if
    evaluate command-name
      when 'init' when 'enqueue' when 'worker' when 'list'
      when 'show' when 'history' when 'stats' when 'recover'
      when 'cancel' when 'retry' when 'queues' when 'doctor'
      when 'purge' continue
      when other move 'Comando desconhecido.' to detail-text
        perform usage-error
    end-evaluate
    move 1 to arg-index
    perform until arg-index >= arg-count
        accept arg from argument-value
        add 1 to arg-index
        if arg = '--once' or '--drain' or '--watch'
            if command-name not = 'worker'
                move 'Modo permitido apenas em worker.' to detail-text
                perform usage-error
            end-if
            move arg(3:) to worker-mode
        else if arg = '--dry-run'
            if command-name not = 'purge'
                move '--dry-run permitido apenas em purge.'
                  to detail-text
                perform usage-error
            end-if
            move 1 to dry-run-flag
        else
            move arg to option-name
            if arg-index >= arg-count
                move 'Opcao sem valor.' to detail-text
                perform usage-error
            end-if
            accept arg from argument-value
            add 1 to arg-index
            perform parse-option
        end-if
    end-perform
    if delay-seconds > 0 and at-time > 0
        move 'Use --delay OU --at.' to detail-text
        perform usage-error
    end-if
    if fail-at > total-items
        move '--fail-at deve ser <= --items.' to detail-text
        perform usage-error
    end-if
    if command-name = 'worker' and step-ms >= lease-seconds * 1000
        move '--step-ms deve ser menor que o lease em ms.'
          to detail-text
        perform usage-error
    end-if
    call static 'cq_open' using
      by reference concatenate(trim(db-path), x'00') returning rc
    perform check-rc
    move 'PRAGMA user_version' to sql-text
    perform prepare-query
    perform step-query
    call static 'cq_number' using by value 0
      by reference schema-version returning rc
    perform finish-query
    if command-name = 'init'
        if schema-version > 2
            move 'Banco de uma versao mais nova.' to detail-text
            perform fatal-error
        end-if
        if schema-version = 1
            call static 'cq_migrate' returning rc
            perform check-rc
            display 'Schema migrado de v1 para v2 (dados preservados).'
        end-if
        call static 'cq_schema' returning rc
        perform check-rc
        display 'Banco inicializado: ' trim(db-path)
    else
        if schema-version not = 2
            move 'Schema antigo/incompativel. Execute init p/ migrar.'
              to detail-text
            perform fatal-error
        end-if
        evaluate command-name
          when 'enqueue' perform enqueue-job
          when 'worker' perform worker-loop
          when 'recover'
            perform begin-tx perform recover-expired perform commit-tx
          when 'list' perform list-jobs
          when 'stats' perform stats-jobs
          when 'show' perform require-job perform show-job
          when 'history' perform require-job perform history-job
          when 'cancel' perform require-job perform cancel-job
          when 'retry' perform require-job perform retry-job
          when 'queues' perform queues-jobs
          when 'doctor' perform doctor-db
          when 'purge' perform purge-jobs
        end-evaluate
    end-if
    call static 'cq_close' returning rc
    perform check-rc
    if doctor-failed = 1 stop run returning 1 end-if
    if worker-failed = 1 stop run returning 3 end-if
    stop run returning 0.

parse-option.
    evaluate option-name
      when '--db'
        if length(trim(arg)) = 0 or > 500 perform bad-value end-if
        move arg to db-path
      when '--queue'
        if command-name = 'show' or 'history' or 'cancel' or 'retry'
          or 'queues' or 'doctor'
            perform bad-option end-if
        if length(trim(arg)) = 0 or > 48 perform bad-value end-if
        perform safe-text move arg to queue-name
        move 1 to queue-set move 0 to queue-all
      when '--name' when '--key'
        if command-name not = 'enqueue' perform bad-option end-if
        if length(trim(arg)) = 0 or > 80 perform bad-value end-if
        perform safe-text
        if option-name = '--name' move arg to job-name
        else move arg to dedup-key end-if
      when '--format'
        if command-name not = 'list' and not = 'stats'
          and not = 'show' and not = 'history'
          and not = 'queues' and not = 'doctor'
            perform bad-option end-if
        if arg not = 'table' and not = 'json' perform bad-value end-if
        move arg to output-format
      when '--status'
        if command-name not = 'list' perform bad-option end-if
        evaluate trim(arg)
          when 'pending' when 'running' when 'retry'
          when 'done' when 'dead' when 'cancelled' continue
          when other perform bad-value
        end-evaluate
        move arg to status-filter
      when other
        if length(trim(arg)) = 0 or > 10 perform bad-value end-if
        if function test-numval(trim(arg)) not = 0
            perform bad-value end-if
        *> Only decimal digits, no sign, exponent, spaces or fractions.
        perform varying char-index from 1 by 1 until char-index > length(trim(arg))
            if arg(char-index:1) < '0' or > '9' perform bad-value end-if
        end-perform
        compute n = function numval(trim(arg))
        evaluate option-name
          when '--id'
            if command-name not = 'show' and not = 'history'
              and not = 'cancel' and not = 'retry'
                perform bad-option end-if
            if n < 1 perform bad-value end-if
            move n to job-id
          when '--lease' when '--step-ms'
            if command-name not = 'worker' perform bad-option end-if
            if option-name = '--lease'
                if n < 2 or > 3600 perform bad-value end-if
                move n to lease-seconds
            else
                if n > 60000 perform bad-value end-if
                move n to step-ms
            end-if
          when '--limit'
            if command-name not = 'list' and not = 'history'
                perform bad-option end-if
            if n < 1 or > 100000 perform bad-value end-if
            move n to limit-value
          when '--older-than-days'
            if command-name not = 'purge' perform bad-option end-if
            if n > 3650 perform bad-value end-if
            move n to purge-days
          when other
            if command-name not = 'enqueue' perform bad-option end-if
            evaluate option-name
              when '--priority'
                if n > 100 perform bad-value end-if
                move n to priority-value
              when '--items'
                if n < 1 or > 1000000 perform bad-value end-if
                move n to total-items
              when '--delay'
                if n > 31536000 perform bad-value end-if
                move n to delay-seconds
              when '--at'
                if n < 1 or > 4102444800 perform bad-value end-if
                move n to at-time
              when '--max-attempts'
                if n < 1 or > 20 perform bad-value end-if
                move n to max-attempts
              when '--retry-base'
                if n < 1 or > 3600 perform bad-value end-if
                move n to retry-base retry-delay
              when '--fail-until'
                if n > 20 perform bad-value end-if
                move n to fail-until
              when '--fail-at'
                if n < 1 or > 1000000 perform bad-value end-if
                move n to fail-at
              when other perform bad-option
            end-evaluate
        end-evaluate
    end-evaluate.
safe-text.
    perform varying char-index from 1 by 1 until char-index > length(trim(arg))
        if arg(char-index:1) < x'20' or = x'7f' or = '|'
            perform bad-value end-if
    end-perform.
bad-option.
    move concatenate('Opcao nao permitida: ', trim(option-name))
      to detail-text
    perform usage-error.
bad-value.
    move concatenate('Valor invalido: ', trim(option-name))
      to detail-text
    perform usage-error.
usage-error.
    display 'Erro: ' trim(detail-text) upon syserr
    display 'Use cobqueue help.' upon syserr
    stop run returning 2.
fatal-error.
    display 'Erro: ' trim(detail-text) upon syserr
    call static 'cq_close' returning rc
    stop run returning 1.
check-rc.
    if rc not = 0
        move 'Operacao de banco falhou; transacao nao confirmada.'
          to detail-text
        perform fatal-error
    end-if.

prepare-query.
    call static 'cq_prepare' using
      by reference concatenate(trim(sql-text), x'00') returning rc
    perform check-rc
    perform bind-parameters.
bind-parameters.
    call static 'cq_int' using by reference z':cutoff'
      by reference recovery-cutoff returning rc
    perform check-rc
    call static 'cq_text' using by reference z':queue'
      by reference concatenate(trim(queue-name), x'00') returning rc
    perform check-rc
    call static 'cq_text' using by reference z':name'
      by reference concatenate(trim(job-name), x'00') returning rc
    perform check-rc
    call static 'cq_text' using by reference z':key'
      by reference concatenate(trim(dedup-key), x'00') returning rc
    perform check-rc
    call static 'cq_text' using by reference z':token'
      by reference concatenate(trim(job-token), x'00') returning rc
    perform check-rc
    call static 'cq_text' using by reference z':event'
      by reference concatenate(trim(event-name), x'00') returning rc
    perform check-rc
    call static 'cq_text' using by reference z':detail'
      by reference concatenate(trim(detail-text), x'00') returning rc
    perform check-rc
    call static 'cq_text' using by reference z':actor'
      by reference concatenate(trim(actor-name), x'00') returning rc
    perform check-rc
    call static 'cq_int' using by reference z':id'
      by reference job-id returning rc
    perform check-rc
    call static 'cq_int' using by reference z':priority'
      by reference priority-value returning rc
    perform check-rc
    call static 'cq_int' using by reference z':delay'
      by reference delay-seconds returning rc
    perform check-rc
    call static 'cq_int' using by reference z':at'
      by reference at-time returning rc
    perform check-rc
    call static 'cq_int' using by reference z':total'
      by reference total-items returning rc
    perform check-rc
    call static 'cq_int' using by reference z':max'
      by reference max-attempts returning rc
    perform check-rc
    call static 'cq_int' using by reference z':base'
      by reference retry-base returning rc
    perform check-rc
    call static 'cq_int' using by reference z':backoff'
      by reference retry-delay returning rc
    perform check-rc
    call static 'cq_int' using by reference z':fail_until'
      by reference fail-until returning rc
    perform check-rc
    call static 'cq_int' using by reference z':fail_at'
      by reference fail-at returning rc
    perform check-rc
    call static 'cq_int' using by reference z':lease'
      by reference lease-seconds returning rc
    perform check-rc
    call static 'cq_int' using by reference z':attempt'
      by reference attempt-no returning rc
    perform check-rc
    call static 'cq_int' using by reference z':checkpoint'
      by reference checkpoint-no returning rc
    perform check-rc
    call static 'cq_int' using by reference z':next'
      by reference next-item returning rc
    perform check-rc
    call static 'cq_int' using by reference z':result'
      by reference new-result returning rc
    perform check-rc
    call static 'cq_text' using by reference z':status'
      by reference concatenate(trim(status-filter), x'00') returning rc
    perform check-rc
    call static 'cq_int' using by reference z':limit'
      by reference limit-value returning rc
    perform check-rc
    call static 'cq_int' using by reference z':days'
      by reference purge-days returning rc
    perform check-rc
    call static 'cq_int' using by reference z':queue_all'
      by reference queue-all returning rc
    perform check-rc
    call static 'cq_int' using by reference z':schema'
      by reference schema-version returning rc
    perform check-rc
    call static 'cq_text' using by reference z':integrity'
      by reference concatenate(trim(integrity-text), x'00')
      returning rc
    perform check-rc
    call static 'cq_text' using by reference z':journal'
      by reference concatenate(trim(journal-text), x'00') returning rc
    perform check-rc.
step-query.
    call static 'cq_step' returning rc
    if rc not = 100 and not = 101 perform check-rc end-if.
finish-query.
    call static 'cq_finish' returning rc
    perform check-rc.
execute-query.
    perform prepare-query perform step-query
    if rc not = 101
        move 'Resultado inesperado em comando SQL.' to detail-text
        perform fatal-error
    end-if
    call static 'cq_changes' returning changed
    perform finish-query.
dump-query.
    perform prepare-query
    if output-format = 'json'
        call static 'cq_dump_json' returning rc
    else
        call static 'cq_dump' returning rc
    end-if
    perform check-rc perform finish-query.
begin-tx.
    call static 'cq_exec' using by reference z'BEGIN IMMEDIATE'
      returning rc perform check-rc.
commit-tx.
    call static 'cq_exec' using by reference z'COMMIT'
      returning rc perform check-rc.
rollback-tx.
    call static 'cq_exec' using by reference z'ROLLBACK'
      returning rc perform check-rc.
audit-event.
    move concatenate(
      "INSERT INTO audit(job_id,event,attempt,checkpoint,actor,detail) ",
      "SELECT id,:event,attempts,checkpoint,:actor,:detail ",
      "FROM jobs WHERE id=:id") to sql-text
    perform execute-query.

enqueue-job.
    perform begin-tx
    move concatenate(
      "INSERT INTO jobs(queue,name,dedup_key,priority,run_at,",
      'max_attempts,retry_base,retry_delay,total,fail_until,fail_at) ',
      "VALUES(:queue,:name,NULLIF(:key,''),:priority,",
      'CASE WHEN :at>0 THEN :at ELSE unixepoch()+:delay END,',
      ':max,:base,:base,:total,:fail_until,:fail_at) ',
      "ON CONFLICT(queue,dedup_key) DO NOTHING") to sql-text
    perform execute-query
    if changed = 0
        move "SELECT id FROM jobs WHERE queue=:queue AND dedup_key=:key"
          to sql-text
        perform prepare-query perform step-query
        call static 'cq_number' using by value 0
          by reference job-id returning rc
        perform finish-query perform commit-tx
        move job-id to printed-number
        display 'DEDUP id=' trim(printed-number)
    else
        move "SELECT last_insert_rowid()" to sql-text
        perform prepare-query perform step-query
        call static 'cq_number' using by value 0
          by reference job-id returning rc
        perform finish-query
        move 'enqueued' to event-name
        move 'Lote cadastrado' to detail-text
        perform audit-event perform commit-tx
        move job-id to printed-number
        display 'ENQUEUED id=' trim(printed-number)
          ' queue=' trim(queue-name)
    end-if.

recover-expired.
    *> One cutoff for both statements: crossing a second cannot skip audit.
    move "SELECT unixepoch()" to sql-text
    perform prepare-query perform step-query
    call static 'cq_number' using by value 0
      by reference recovery-cutoff returning rc
    perform finish-query
    *> Log recovery before clearing the expired owner's token.
    move concatenate(
      "INSERT INTO audit(job_id,event,attempt,checkpoint,actor,detail) ",
      "SELECT id,'lease_expired',attempts,checkpoint,'recovery',",
      "'Prazo do worker expirou' FROM jobs WHERE queue=:queue ",
      "AND status='running' AND lease_until<=:cutoff")
      to sql-text
    perform execute-query
    move concatenate(
      "UPDATE jobs SET status=CASE WHEN attempts>=max_attempts ",
      "THEN 'dead' ELSE 'retry' END, ",
      "run_at=unixepoch()+retry_delay, ",
      "retry_delay=min(3600,retry_delay*2),token=NULL,lease_until=NULL,",
      "last_error='Lease expired',updated_at=unixepoch() ",
      "WHERE queue=:queue AND status='running' ",
      "AND lease_until<=:cutoff") to sql-text
    perform execute-query
    if changed > 0
        move changed to printed-number
        display 'RECOVERED jobs=' trim(printed-number)
    end-if.

worker-loop.
    perform until stop-flag not = 0
        call static 'cq_stopped' returning stop-flag
        if stop-flag not = 0 exit perform end-if
        perform claim-job
        if found-job = 1
            perform process-job
            if worker-mode = 'once' exit perform end-if
        else
            if worker-mode not = 'watch' exit perform end-if
            call static 'cq_pause' using by value 250
              returning stop-flag
        end-if
    end-perform.
claim-job.
    move 0 to found-job
    perform begin-tx perform recover-expired
    move concatenate(
      "SELECT id,total,checkpoint,result,attempts,max_attempts,",
      'fail_until,fail_at,retry_delay FROM jobs WHERE queue=:queue ',
      "AND status IN ('pending','retry') AND run_at<=unixepoch() ",
      "ORDER BY priority DESC,run_at,id LIMIT 1") to sql-text
    perform prepare-query perform step-query
    if rc = 100
        move 1 to found-job
        call static 'cq_number' using by value 0
          by reference job-id returning rc
        call static 'cq_number' using by value 1
          by reference total-items returning rc
        call static 'cq_number' using by value 2
          by reference checkpoint-no returning rc
        call static 'cq_number' using by value 3
          by reference result-value returning rc
        call static 'cq_number' using by value 4
          by reference attempt-no returning rc
        call static 'cq_number' using by value 5
          by reference max-attempts returning rc
        call static 'cq_number' using by value 6
          by reference fail-until returning rc
        call static 'cq_number' using by value 7
          by reference fail-at returning rc
        call static 'cq_number' using by value 8
          by reference retry-delay returning rc
    end-if
    perform finish-query
    if found-job = 0 perform commit-tx exit paragraph end-if
    add 1 to attempt-no
    move concatenate(
      "UPDATE jobs SET status='running',attempts=attempts+1,",
      "token=lower(hex(randomblob(16))),lease_until=unixepoch()+:lease,",
      'updated_at=unixepoch() WHERE id=:id') to sql-text
    perform execute-query
    move "SELECT token FROM jobs WHERE id=:id" to sql-text
    perform prepare-query perform step-query
    call static 'cq_string' using by value 0
      by reference job-token by value 32 returning rc
    perform finish-query
    move job-token to actor-name
    move 'started' to event-name
    move 'Worker reservou o lote' to detail-text
    perform audit-event perform commit-tx
    move job-id to printed-number
    display 'START id=' trim(printed-number) with no advancing
    move attempt-no to printed-number
    display ' attempt=' trim(printed-number) with no advancing
    move checkpoint-no to printed-number
    display ' checkpoint=' trim(printed-number).

verify-owner.
    move 0 to owned-job
    move concatenate("SELECT 1 FROM jobs WHERE id=:id ",
      "AND status='running' AND token=:token ",
      "AND lease_until>unixepoch()") to sql-text
    perform prepare-query perform step-query
    if rc = 100 move 1 to owned-job end-if
    perform finish-query.

process-job.
    perform until checkpoint-no >= total-items
        call static 'cq_stopped' returning stop-flag
        if stop-flag not = 0
            move 'Worker interrompido por sinal' to detail-text
            perform fail-job exit paragraph
        end-if
        compute next-item = checkpoint-no + 1
        if attempt-no <= fail-until and next-item >= fail-at
            move 'Falha demonstrativa controlada' to detail-text
            perform fail-job exit paragraph
        end-if
        *> Delay is outside the transaction; a stale worker must revalidate.
        if step-ms > 0
            call static 'cq_pause' using by value step-ms
              returning stop-flag
        end-if
        if stop-flag not = 0
            move 'Worker interrompido por sinal' to detail-text
            perform fail-job exit paragraph
        end-if
        perform begin-tx perform verify-owner
        if owned-job = 0
            perform rollback-tx
            display 'LEASE LOST: worker deixou de gravar.'
            move 1 to worker-failed exit paragraph
        end-if
        *> The sample handler sums 1..N; effect and checkpoint commit together.
        call static 'CQSUM' using by reference next-item result-value
          new-result rc
        if rc not = 0
            perform rollback-tx
            move 'Handler retornou erro' to detail-text
            perform fail-job exit paragraph
        end-if
        move "INSERT INTO records(job_id,item,value) VALUES(:id,:next,:next)"
          to sql-text
        perform execute-query
        move concatenate(
          "UPDATE jobs SET checkpoint=:next,result=:result,",
          "lease_until=unixepoch()+:lease,updated_at=unixepoch() ",
          "WHERE id=:id AND token=:token") to sql-text
        perform execute-query
        move 'checkpoint' to event-name
        move 'Registro e progresso confirmados juntos' to detail-text
        perform audit-event perform commit-tx
        move next-item to checkpoint-no
        move new-result to result-value
    end-perform
    perform begin-tx perform verify-owner
    if owned-job = 0
        perform rollback-tx move 1 to worker-failed exit paragraph
    end-if
    move 'completed' to event-name
    move 'Todos os registros confirmados' to detail-text
    perform audit-event
    move concatenate("UPDATE jobs SET status='done',token=NULL,",
      "lease_until=NULL,last_error='',updated_at=unixepoch() ",
      "WHERE id=:id AND token=:token") to sql-text
    perform execute-query perform commit-tx
    move job-id to printed-number
    display 'DONE id=' trim(printed-number) with no advancing
    move checkpoint-no to printed-number
    display ' checkpoint=' trim(printed-number) with no advancing
    move result-value to printed-number
    display ' result=' trim(printed-number).

fail-job.
    perform begin-tx perform verify-owner
    if owned-job = 0
        perform rollback-tx move 1 to worker-failed exit paragraph
    end-if
    if attempt-no >= max-attempts
        move 'dead' to event-name
    else move "retry_scheduled" to event-name end-if
    perform audit-event
    move concatenate(
      "UPDATE jobs SET status=CASE WHEN attempts>=max_attempts ",
      "THEN 'dead' ELSE 'retry' END,run_at=unixepoch()+retry_delay,",
      "retry_delay=min(3600,retry_delay*2),last_error=:detail,",
      "token=NULL,lease_until=NULL,updated_at=unixepoch() ",
      "WHERE id=:id AND token=:token") to sql-text
    perform execute-query perform commit-tx
    move job-id to printed-number
    display 'FAILED id=' trim(printed-number)
      ' event=' trim(event-name)
    move 1 to worker-failed.

require-job.
    if job-id = 0
        move 'Informe --id.' to detail-text perform usage-error
    end-if
    move "SELECT 1 FROM jobs WHERE id=:id" to sql-text
    perform prepare-query perform step-query
    if rc not = 100
        perform finish-query
        display 'Lote inexistente.' upon syserr
        call static 'cq_close' returning rc
        stop run returning 4
    end-if
    perform finish-query.
list-jobs.
    move concatenate(
      "SELECT id,name,status,priority,attempts,",
      "checkpoint||'/'||total AS progress,",
      "datetime(run_at,'unixepoch') AS due_utc ",
      "FROM jobs WHERE queue=:queue ",
      "AND (:status='' OR status=:status) ORDER BY id DESC ",
      "LIMIT CASE WHEN :limit>0 THEN :limit ELSE 100 END")
      to sql-text perform dump-query.
show-job.
    *> Explicit columns: the worker token never leaves the database.
    move concatenate(
      "SELECT id,queue,name,dedup_key,priority,status,",
      "datetime(run_at,'unixepoch') AS run_at_utc,attempts,",
      "max_attempts,retry_base,retry_delay,total,checkpoint,result,",
      "fail_until,fail_at,",
      "datetime(lease_until,'unixepoch') AS lease_until_utc,",
      "last_error,datetime(created_at,'unixepoch') AS created_utc,",
      "datetime(updated_at,'unixepoch') AS updated_utc ",
      "FROM jobs WHERE id=:id") to sql-text
    perform dump-query.
history-job.
    move concatenate("SELECT id,event,attempt,checkpoint,actor,detail,",
      "datetime(created_at,'unixepoch') AS utc FROM audit ",
      "WHERE job_id=:id ORDER BY id ",
      "LIMIT CASE WHEN :limit>0 THEN :limit ELSE -1 END") to sql-text
    perform dump-query.
queues-jobs.
    move concatenate(
      "SELECT queue,count(*) AS jobs,",
      "sum(status='pending') AS pending,",
      "sum(status='running') AS running,",
      "sum(status='retry') AS retry,sum(status='done') AS done,",
      "sum(status='dead') AS dead,",
      "sum(status='cancelled') AS cancelled,",
      "sum(checkpoint) AS processed,sum(total) AS total,",
      "datetime(min(CASE WHEN status IN ('pending','retry') ",
      "THEN run_at END),'unixepoch') AS next_due_utc ",
      "FROM jobs GROUP BY queue ORDER BY queue") to sql-text
    perform dump-query.
doctor-db.
    move "PRAGMA integrity_check" to sql-text
    perform prepare-query perform step-query
    call static 'cq_string' using by value 0
      by reference integrity-text by value 64 returning rc
    perform finish-query
    move "PRAGMA journal_mode" to sql-text
    perform prepare-query perform step-query
    call static 'cq_string' using by value 0
      by reference journal-text by value 16 returning rc
    perform finish-query
    if trim(integrity-text) not = 'ok' move 1 to doctor-failed end-if
    move concatenate(
      "SELECT 'integrity' AS metric,:integrity AS value ",
      "UNION ALL SELECT 'schema_version',:schema ",
      "UNION ALL SELECT 'journal_mode',:journal ",
      "UNION ALL SELECT 'jobs',(SELECT count(*) FROM jobs) ",
      "UNION ALL SELECT 'records',(SELECT count(*) FROM records) ",
      "UNION ALL SELECT 'audit_events',(SELECT count(*) FROM audit) ",
      "UNION ALL SELECT 'expired_leases',(SELECT count(*) FROM jobs ",
      "WHERE status='running' AND lease_until<=unixepoch()) ",
      "UNION ALL SELECT 'dead_jobs',(SELECT count(*) FROM jobs ",
      "WHERE status='dead') ",
      "UNION ALL SELECT 'oldest_waiting_seconds',",
      "coalesce((SELECT unixepoch()-min(created_at) FROM jobs ",
      "WHERE status IN ('pending','retry')),0)") to sql-text
    perform dump-query.
purge-jobs.
    *> Retention: only terminal done/cancelled jobs older than the
    *> cutoff; dead jobs stay for human intervention. The audit
    *> DELETE is unlocked by the maintenance flag inside this same
    *> transaction, so a crash rolls the flag back with the deletes.
    perform begin-tx
    move concatenate(
      "SELECT (SELECT count(*) FROM jobs WHERE ", trim(purge-cond),
      " AND (:queue_all=1 OR queue=:queue)),",
      "(SELECT count(*) FROM records WHERE job_id IN ",
      "(SELECT id FROM jobs WHERE ", trim(purge-cond),
      " AND (:queue_all=1 OR queue=:queue))),",
      "(SELECT count(*) FROM audit WHERE job_id IN ",
      "(SELECT id FROM jobs WHERE ", trim(purge-cond),
      " AND (:queue_all=1 OR queue=:queue)))") to sql-text
    perform prepare-query perform step-query
    call static 'cq_number' using by value 0
      by reference purged-jobs returning rc
    call static 'cq_number' using by value 1
      by reference purged-records returning rc
    call static 'cq_number' using by value 2
      by reference purged-audit returning rc
    perform finish-query
    if dry-run-flag = 1
        perform rollback-tx
        display 'PURGE DRY-RUN' with no advancing
    else
        move concatenate(
          "INSERT INTO maintenance(key,value) VALUES('purge','1') ",
          "ON CONFLICT(key) DO UPDATE SET value='1'") to sql-text
        perform execute-query
        move concatenate(
          "DELETE FROM audit WHERE job_id IN ",
          "(SELECT id FROM jobs WHERE ", trim(purge-cond),
          " AND (:queue_all=1 OR queue=:queue))") to sql-text
        perform execute-query
        move concatenate(
          "DELETE FROM records WHERE job_id IN ",
          "(SELECT id FROM jobs WHERE ", trim(purge-cond),
          " AND (:queue_all=1 OR queue=:queue))") to sql-text
        perform execute-query
        move concatenate(
          "DELETE FROM jobs WHERE ", trim(purge-cond),
          " AND (:queue_all=1 OR queue=:queue)") to sql-text
        perform execute-query
        move "UPDATE maintenance SET value='0' WHERE key='purge'"
          to sql-text
        perform execute-query perform commit-tx
        display 'PURGED' with no advancing
    end-if
    move purged-jobs to printed-number
    display ' jobs=' trim(printed-number) with no advancing
    move purged-records to printed-number
    display ' records=' trim(printed-number) with no advancing
    move purged-audit to printed-number
    display ' audit=' trim(printed-number).
stats-jobs.
    move concatenate("SELECT queue,status,count(*) AS jobs,",
      'sum(checkpoint) AS processed,sum(total) AS total ',
      "FROM jobs WHERE queue=:queue GROUP BY queue,status ORDER BY status")
      to sql-text perform dump-query.
cancel-job.
    perform begin-tx
    move concatenate("UPDATE jobs SET status='cancelled',token=NULL,",
      "lease_until=NULL,updated_at=unixepoch() WHERE id=:id ",
      "AND status IN ('pending','retry','running')") to sql-text
    perform execute-query
    if changed = 0 perform invalid-transition end-if
    move 'cancelled' to event-name
    move 'Cancelamento manual; checkpoint preservado' to detail-text
    perform audit-event perform commit-tx
    display 'CANCELLED'.
retry-job.
    perform begin-tx
    move concatenate("SELECT 1 FROM jobs WHERE id=:id AND status='dead'")
      to sql-text
    perform prepare-query perform step-query
    if rc not = 100
        perform finish-query perform invalid-transition
    end-if
    perform finish-query
    move 'manual_retry' to event-name
    move 'Novo ciclo de tentativas; checkpoint preservado' to detail-text
    perform audit-event
    move concatenate("UPDATE jobs SET status='retry',attempts=0,",
      "retry_delay=retry_base,run_at=unixepoch(),updated_at=unixepoch() ",
      "WHERE id=:id AND status='dead'") to sql-text
    perform execute-query perform commit-tx
    display 'REQUEUED'.
invalid-transition.
    perform rollback-tx
    display 'Transicao nao permitida para o estado atual.' upon syserr
    call static 'cq_close' returning rc
    stop run returning 4.

show-help.
    display 'CobQueue 0.2.0 | COBOL + SQLite'
    display 'Uso: cobqueue COMANDO [opcoes]'
    display '  init                         Inicializa o banco'
    display '  enqueue                      Cadastra um lote de soma 1..N'
    display '  worker [--once|--drain|--watch] Processa lotes prontos'
    display '  list | stats | recover       Consulta ou recupera uma fila'
    display '  queues | doctor              Visao global e saude do banco'
    display '  purge [--dry-run]            Retencao de lotes terminais'
    display '  show | history | cancel | retry --id N'
    display '  --format table|json          Saida das consultas'
    display '  list: --status ESTADO --limit N; history: --limit N'
    display '  purge: --older-than-days N (padrao 30) [--queue NOME]'
    display '  --db PATH                    Banco (padrao: cobqueue.db)'
    display '  --queue NAME                 Fila (padrao: default)'
    display 'Enqueue:'
    display '  --name TEXT --items N --priority 0..100 --key TEXT'
    display '  --delay SEG | --at EPOCH_UTC'
    display '  --max-attempts 1..20 --retry-base 1..3600'
    display '  --fail-until 0..20 --fail-at N (falha demonstrativa)'
    display 'Worker:'
    display '  --lease 2..3600 --step-ms 0..60000'
    display 'Padroes: items=10 priority=50 attempts=3 retry-base=5 lease=30'
    display 'Prioridade maior primeiro; desempate por run_at e id.'
    display 'watch aguarda agendados; drain termina quando nao ha prontos.'
    display 'Saidas: 0=OK 1=banco 2=uso 3=falha no worker 4=estado/id.'.
