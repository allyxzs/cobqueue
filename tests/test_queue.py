"""Black-box integration tests against the compiled COBOL executable."""
import concurrent.futures
import json
import os
from pathlib import Path
import re
import signal
import sqlite3
import subprocess
import tempfile
import time
import unittest

BIN = str(Path(os.environ.get('COBQUEUE_BIN', 'build/cobqueue')).resolve())

class QueueTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.db = str(Path(self.temp.name) / 'queue.db')
        self.runq('init')

    def runq(self, *args, code=0):
        p = subprocess.run([BIN, *map(str, args), '--db', self.db], text=True,
                           capture_output=True, timeout=20)
        self.assertEqual(p.returncode, code, (args, p.stdout, p.stderr))
        return p.stdout

    def sql(self, sql, values=()):
        with sqlite3.connect(self.db, timeout=10) as db:
            return db.execute(sql, values).fetchall()

    def add(self, *args):
        return int(re.search(r'id=(\d+)', self.runq('enqueue', *args))[1])

    def worker(self, *args):
        p = subprocess.Popen([BIN, 'worker', '--db', self.db, *map(str, args)],
                             stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        self.addCleanup(lambda: (p.kill(), p.wait()) if p.poll() is None else None)
        self.addCleanup(p.stderr.close)
        return p

    def wait_for(self, query, predicate, seconds=8):
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            rows = self.sql(query)
            if predicate(rows):
                return rows
            time.sleep(.03)
        self.fail('Timed out: ' + query + ' ' + repr(rows))

    def test_checkpoint_result_and_audit(self):
        self.add('--items', 1000)
        self.runq('worker')
        self.assertEqual(self.sql('select status,checkpoint,result from jobs'), [('done',1000,500500)])
        self.assertEqual(self.sql('select count(*),sum(value) from records'), [(1000,500500)])
        self.assertEqual(self.sql("select count(*) from audit where event='checkpoint'"), [(1000,)])
        self.assertEqual(self.sql('pragma integrity_check'), [('ok',)])
        self.runq('init')  # Idempotent initialization keeps existing jobs.
        self.assertEqual(self.sql('select count(*) from jobs'), [(1,)])

    def test_priority_fifo_and_queue_isolation(self):
        self.add('--name','low','--priority',1)
        self.add('--name','first','--priority',100)
        self.add('--name','second','--priority',100)
        self.add('--queue','other','--priority',100)
        self.runq('worker','--drain')
        self.assertEqual(self.sql("select job_id from audit where event='started' order by id"), [(2,),(3,),(1,)])
        self.assertEqual(self.sql('select status from jobs where id=4'), [('pending',)])
        self.runq('worker','--queue','other')

    def test_scheduling_and_watch(self):
        self.add('--delay',2)
        self.add('--at',int(time.time())+3600)
        self.runq('worker','--drain')
        self.assertEqual(self.sql('select status from jobs'), [('pending',),('pending',)])
        p = self.worker('--watch')
        self.wait_for('select status from jobs where id=1', lambda r:r==[('done',)])
        p.terminate()
        self.assertEqual(p.wait(4),0)
        self.assertEqual(self.sql('select status from jobs where id=2'), [('pending',)])

    def test_retry_resume_backoff_and_dead_letter(self):
        self.add('--items',5,'--fail-until',2,'--fail-at',3,'--retry-base',1,'--max-attempts',3)
        self.runq('worker',code=3)
        self.assertEqual(self.sql('select status,checkpoint,retry_delay from jobs'), [('retry',2,2)])
        self.assertEqual(self.sql('select count(*) from records'),[(2,)])
        self.sql('update jobs set run_at=0')
        self.runq('worker',code=3)
        self.assertEqual(self.sql('select retry_delay from jobs'),[(4,)])
        self.sql('update jobs set run_at=0')
        self.runq('worker')
        self.assertEqual(self.sql('select status,attempts,checkpoint,result from jobs'), [('done',3,5,15)])
        self.assertEqual(self.sql('select count(*) from records'), [(5,)])
        self.add('--fail-until',20,'--max-attempts',1)
        self.runq('worker',code=3)
        self.assertEqual(self.sql('select status from jobs where id=2'), [('dead',)])
        self.runq('retry','--id',2)
        self.assertEqual(self.sql('select status,attempts from jobs where id=2'), [('retry',0)])
        self.runq('retry','--id',1,code=4)

    def test_dedup_bound_parameters_and_unicode(self):
        name = "D'Ávila'); DROP TABLE jobs; --"
        self.add('--name',name,'--key','close-2026')
        self.add('--name','different','--key','close-2026')
        self.assertEqual(self.sql('select name from jobs'), [(name,)])
        self.add('--queue','other','--key','close-2026')
        self.assertEqual(self.sql('select count(*) from jobs'), [(2,)])
        self.assertEqual(self.sql('select count(*) from audit'), [(2,)])

    def test_concurrent_workers_and_producers(self):
        with concurrent.futures.ThreadPoolExecutor(6) as pool:
            list(pool.map(lambda _:self.add('--key','same','--items',5),range(12)))
        self.assertEqual(self.sql('select count(*) from jobs'), [(1,)])
        for i in range(23): self.add('--items',20,'--priority',i)
        workers=[self.worker('--drain') for _ in range(6)]
        for p in workers: self.assertEqual(p.wait(20),0,p.stderr.read())
        self.assertEqual(self.sql("select count(*) from jobs where status='done'"),[(24,)])
        self.assertEqual(self.sql('select count(*) from records'),[(465,)])
        self.assertEqual(self.sql('select max(attempts) from jobs'),[(1,)])

    def test_kill_recovery_keeps_confirmed_records(self):
        self.add('--items',20,'--retry-base',1)
        p=self.worker('--lease',2,'--step-ms',150)
        self.wait_for('select checkpoint from jobs',lambda r:r[0][0]>=3)
        p.kill(); p.wait(3)
        checkpoint=self.sql('select checkpoint from jobs')[0][0]
        self.assertGreater(checkpoint,0)
        self.assertLess(checkpoint,20)
        self.runq('recover')
        self.assertEqual(self.sql('select status from jobs'),[('running',)])
        time.sleep(2.1)
        self.runq('recover')
        self.assertEqual(self.sql('select status,checkpoint from jobs'),[('retry',checkpoint)])
        self.sql('update jobs set run_at=0')
        self.runq('worker')
        self.assertEqual(self.sql('select status,result,attempts from jobs'),[('done',210,2)])
        self.assertEqual(self.sql('select count(*) from records'),[(20,)])
        self.assertEqual(self.sql("select count(*) from audit where event='lease_expired'"),[(1,)])

    def test_expired_worker_is_fenced(self):
        self.add('--items',10,'--retry-base',1)
        p=self.worker('--lease',2,'--step-ms',200)
        self.wait_for('select checkpoint from jobs',lambda r:r[0][0]>=1)
        p.send_signal(signal.SIGSTOP)
        time.sleep(2.1)
        self.runq('recover')
        self.sql('update jobs set run_at=0')
        self.runq('worker')
        p.send_signal(signal.SIGCONT)
        self.assertEqual(p.wait(5),3,p.stderr.read())
        self.assertEqual(self.sql('select count(*),sum(value) from records'),[(10,55)])
        self.assertEqual(self.sql('select status,attempts from jobs'),[('done',2)])

    def test_graceful_shutdown_preserves_checkpoint(self):
        self.add('--items',20,'--retry-base',1)
        p=self.worker('--step-ms',200)
        self.wait_for('select checkpoint from jobs',lambda r:r[0][0]>=2)
        p.terminate(); self.assertEqual(p.wait(5),3)
        checkpoint=self.sql('select checkpoint from jobs')[0][0]
        self.assertEqual(self.sql('select status from jobs'),[('retry',)])
        self.assertEqual(self.sql('select count(*) from records'),[(checkpoint,)])
        self.sql('update jobs set run_at=0')
        self.runq('worker')
        self.assertEqual(self.sql('select result from jobs'),[(210,)])

    def test_cancel_running_worker_and_transition_errors(self):
        job=self.add('--items',20)
        p=self.worker('--step-ms',200)
        self.wait_for('select checkpoint from jobs',lambda r:r[0][0]>=1)
        self.runq('cancel','--id',job)
        count=self.sql('select count(*) from records')
        self.assertEqual(p.wait(5),3)
        self.assertEqual(self.sql('select count(*) from records'),count)
        self.assertEqual(self.sql('select status from jobs'),[('cancelled',)])
        self.runq('cancel','--id',job,code=4)
        self.runq('show','--id',999,code=4)

    def test_retry_exhaustion_on_crash(self):
        self.add('--items',50,'--max-attempts',1)
        p=self.worker('--lease',2,'--step-ms',200)
        self.wait_for('select checkpoint from jobs',lambda r:r[0][0]>=1)
        p.kill();p.wait(3)
        time.sleep(2.1)
        self.runq('recover')
        self.assertEqual(self.sql('select status from jobs'),[('dead',)])
        self.runq('worker')
        self.assertEqual(self.sql('select attempts from jobs'),[(1,)])

    def test_rollback_includes_record_checkpoint_and_audit(self):
        self.add('--items',5,'--retry-base',1)
        self.sql("CREATE TRIGGER inject BEFORE INSERT ON audit WHEN NEW.event='checkpoint' BEGIN SELECT RAISE(ABORT,'injected storage failure'); END")
        self.runq('worker',code=1)
        self.assertEqual(self.sql('select checkpoint,result,status from jobs'),[(0,0,'running')])
        self.assertEqual(self.sql('select count(*) from records'),[(0,)])
        self.sql('drop trigger inject')
        self.sql('update jobs set lease_until=0')
        self.runq('recover')
        self.sql('update jobs set run_at=0')
        self.runq('worker')
        self.assertEqual(self.sql('select result from jobs'),[(15,)])

    def test_recovery_between_last_record_and_completion(self):
        self.add('--items',5,'--retry-base',1)
        self.sql("CREATE TRIGGER inject BEFORE INSERT ON audit WHEN NEW.event='completed' BEGIN SELECT RAISE(ABORT,'injected completion failure'); END")
        self.runq('worker',code=1)
        self.assertEqual(self.sql('select checkpoint,result,status from jobs'),[(5,15,'running')])
        self.assertEqual(self.sql('select count(*) from records'),[(5,)])
        self.sql('drop trigger inject')
        self.sql('update jobs set lease_until=0')
        self.runq('recover')
        self.sql('update jobs set run_at=0')
        self.runq('worker')
        self.assertEqual(self.sql('select status,attempts,result from jobs'),[('done',2,15)])
        self.assertEqual(self.sql('select count(*) from records'),[(5,)])

    def test_heartbeat_survives_multiple_lease_periods(self):
        self.add('--items',30)
        p=self.worker('--lease',2,'--step-ms',150)
        self.wait_for('select checkpoint from jobs',lambda r:r[0][0]>=1)
        observer=self.worker('--watch','--lease',2)
        self.assertEqual(p.wait(10),0,p.stderr.read())
        observer.terminate(); self.assertEqual(observer.wait(4),0)
        self.assertEqual(self.sql('select status,attempts from jobs'),[('done',1)])
        self.assertEqual(self.sql("select count(*) from audit where event='lease_expired'"),[(0,)])

    def test_invalid_arguments_and_schema(self):
        for args in [('enqueue','--items','-1'),('enqueue','--priority','101'),
                     ('enqueue','--name','x'*81),('enqueue','--name','x\ny'),
                     ('enqueue','--items','1.5'),('enqueue','--items','x'),
                     ('enqueue','--delay','1','--at','2'),('enqueue','--fail-at','100'),
                     ('worker','--lease','2','--step-ms','2000'),
                     ('init','--items','10'),('worker','--unknown','3'),
                     ('show',),('enqueue','--queue',''),('enqueue','--queue','x'*49)]:
            with self.subTest(args=args):self.runq(*args,code=2)
        p=subprocess.run([BIN,'enqueue','--items'],capture_output=True)
        self.assertEqual(p.returncode,2)
        self.sql('pragma user_version=99')
        self.runq('init',code=1)
        self.runq('list',code=1)

    def test_audit_append_only_and_observability(self):
        job=self.add()
        self.assertIn('pending',self.runq('list'))
        self.assertIn('pending',self.runq('stats'))
        self.assertIn('enqueued',self.runq('history','--id',job))
        self.assertIn('default',self.runq('show','--id',job))
        for sql in ['delete from audit','update audit set detail=\'x\'']:
            with self.assertRaises(sqlite3.IntegrityError):self.sql(sql)


    def test_queues_and_doctor(self):
        self.add('--items',5)
        self.add('--queue','financeiro','--items',7,'--delay',3600)
        self.runq('worker','--drain')
        out=self.runq('queues')
        self.assertIn('default',out); self.assertIn('financeiro',out)
        rows=json.loads(self.runq('queues','--format','json'))
        by={r['queue']:r for r in rows}
        self.assertEqual(by['default']['done'],1)
        self.assertEqual(by['default']['processed'],5)
        self.assertEqual(by['financeiro']['pending'],1)
        self.assertIsNotNone(by['financeiro']['next_due_utc'])
        self.assertIsNone(by['default']['next_due_utc'])
        doc={r['metric']:r['value'] for r in
             json.loads(self.runq('doctor','--format','json'))}
        self.assertEqual(doc['integrity'],'ok')
        self.assertEqual(doc['schema_version'],2)
        self.assertEqual(doc['journal_mode'],'wal')
        self.assertEqual(doc['jobs'],2)
        self.assertEqual(doc['records'],5)
        self.assertEqual(doc['expired_leases'],0)
        self.assertIn('integrity',self.runq('doctor'))
        # Expired lease is reported, not silently fixed by doctor.
        self.sql("update jobs set status='running',token='t',"
                 "lease_until=unixepoch()-10 where id=2")
        doc={r['metric']:r['value'] for r in
             json.loads(self.runq('doctor','--format','json'))}
        self.assertEqual(doc['expired_leases'],1)

    def test_json_format_escapes_and_types(self):
        job=self.add('--name','a"b\\c','--items',3)
        self.runq('worker')
        rows=json.loads(self.runq('list','--format','json'))
        self.assertEqual(rows[0]['name'],'a"b\\c')
        self.assertEqual(rows[0]['id'],job)
        self.assertEqual(rows[0]['progress'],'3/3')
        shown=json.loads(self.runq('show','--id',job,'--format','json'))[0]
        self.assertEqual(shown['result'],6)
        self.assertIsNone(shown['dedup_key'])
        self.assertIsNone(shown['lease_until_utc'])
        hist=json.loads(self.runq('history','--id',job,'--format','json'))
        self.assertEqual(hist[0]['event'],'enqueued')
        stats=json.loads(self.runq('stats','--format','json'))
        self.assertEqual(stats[0]['status'],'done')
        self.assertEqual(json.loads(self.runq(
            'list','--queue','vazia','--format','json')),[])

    def test_list_status_limit_and_history_limit(self):
        for i in range(3): self.add('--name',f'job{i}','--items',2)
        self.add('--name','later','--delay',3600)
        self.runq('worker','--drain')
        done=self.runq('list','--status','done').strip().splitlines()
        self.assertEqual(len(done),4)  # header + 3
        self.assertNotIn('later','\n'.join(done))
        limited=self.runq('list','--limit',2).strip().splitlines()
        self.assertEqual(len(limited),3)
        hist=self.runq('history','--id',1,'--limit',2).strip().splitlines()
        self.assertEqual(len(hist),3)
        full=self.runq('history','--id',1).strip().splitlines()
        self.assertGreater(len(full),3)

    def test_show_never_exposes_worker_token(self):
        job=self.add('--items',20)
        p=self.worker('--step-ms',200)
        self.wait_for('select checkpoint from jobs',lambda r:r[0][0]>=1)
        token=self.sql('select token from jobs')[0][0]
        self.assertTrue(token)
        out=self.runq('show','--id',job)
        self.assertNotIn(token,out)
        self.assertNotIn('token',out.splitlines()[0])
        p.terminate(); p.wait(5)

    def test_purge_retention_dry_run_and_queue_filter(self):
        old=int(time.time())-40*86400
        self.add('--items',3)                       # 1 done, will age
        self.add('--queue','other','--items',2)     # 2 done, will age
        self.add('--items',2,'--fail-until',20,'--max-attempts',1)  # 3 dead
        self.add('--delay',3600)                    # 4 pending
        self.runq('worker','--drain',code=3)  # job 3 dies on purpose
        self.runq('worker','--queue','other','--drain')
        self.assertEqual(self.sql('select status from jobs order by id'),
                         [('done',),('done',),('dead',),('pending',)])
        self.sql('update jobs set updated_at=? where id in (1,2,3,4)',(old,))
        out=self.runq('purge','--older-than-days',30,'--dry-run')
        self.assertIn('PURGE DRY-RUN jobs=2',out)
        self.assertEqual(self.sql('select count(*) from jobs'),[(4,)])
        # Queue filter purges only that queue.
        out=self.runq('purge','--older-than-days',30,'--queue','default')
        self.assertIn('PURGED jobs=1 records=3',out)
        self.assertEqual(self.sql('select id,status from jobs order by id'),
                         [(2,'done'),(3,'dead'),(4,'pending')])
        self.assertEqual(self.sql(
            'select count(*) from records where job_id=1'),[(0,)])
        self.assertEqual(self.sql(
            'select count(*) from audit where job_id=1'),[(0,)])
        # Audit protection is back on after purge (flag rolled to 0).
        with self.assertRaises(sqlite3.IntegrityError):
            self.sql('delete from audit')
        self.assertEqual(self.sql(
            "select value from maintenance where key='purge'"),[('0',)])
        # Recent terminal jobs survive a 30-day purge.
        self.sql('update jobs set updated_at=unixepoch() where id=2')
        out=self.runq('purge','--older-than-days',30)
        self.assertIn('PURGED jobs=0',out)
        self.assertEqual(self.sql('select count(*) from jobs'),[(3,)])

    def test_migration_v1_to_v2_preserves_data(self):
        v1=Path(self.temp.name)/'v1.db'
        schema=Path(__file__).resolve().parents[1].joinpath(
            'tests','schema_v1.sql').read_text()
        with sqlite3.connect(v1) as db:
            db.executescript(schema)
            db.execute("insert into jobs(queue,name,priority,run_at,"
                       "max_attempts,retry_base,retry_delay,total,"
                       "status,checkpoint,result,updated_at) values"
                       "('default','antigo',50,0,3,5,5,4,'done',4,10,"
                       "unixepoch()-40*86400)")
            db.execute("insert into records values(1,1,1),(1,2,2),"
                       "(1,3,3),(1,4,4)")
            db.execute("insert into audit(job_id,event,attempt,"
                       "checkpoint,actor,detail) values"
                       "(1,'completed',1,4,'cli','legado')")
        def runv1(*args,code=0):
            p=subprocess.run([BIN,*map(str,args),'--db',str(v1)],
                             text=True,capture_output=True,timeout=20)
            self.assertEqual(p.returncode,code,(args,p.stdout,p.stderr))
            return p.stdout
        runv1('list',code=1)  # old schema refused until init migrates
        out=runv1('init')
        self.assertIn('migrado de v1 para v2',out)
        with sqlite3.connect(v1) as db:
            self.assertEqual(db.execute(
                'pragma user_version').fetchone(),(2,))
            self.assertEqual(db.execute(
                'select name,status,result from jobs').fetchall(),
                [('antigo','done',10)])
            self.assertEqual(db.execute(
                'select count(*) from records').fetchone(),(4,))
        runv1('init')  # idempotent after migration
        out=runv1('purge','--older-than-days',30)
        self.assertIn('PURGED jobs=1 records=4 audit=1',out)

    def test_new_option_validation(self):
        for args in [('list','--format','xml'),('enqueue','--format','json'),
                     ('list','--status','bogus'),('stats','--status','done'),
                     ('list','--limit','0'),('list','--limit','100001'),
                     ('purge','--older-than-days','3651'),
                     ('purge','--older-than-days','-1'),
                     ('queues','--queue','x'),('doctor','--queue','x'),
                     ('worker','--dry-run'),('list','--dry-run'),
                     ('purge','--limit','5')]:
            with self.subTest(args=args):self.runq(*args,code=2)
        p=subprocess.run([BIN,'version'],capture_output=True,text=True)
        self.assertIn('0.2.0',p.stdout)

if __name__ == '__main__':unittest.main()
