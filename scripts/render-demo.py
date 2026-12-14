#!/usr/bin/env python3
"""Render actual CLI stdout to a PNG/GIF. Optional dependency: Pillow.
No queue data is mocked: commands execute against a temporary database.
"""
from pathlib import Path
import subprocess
import tempfile
import time
from PIL import Image, ImageDraw, ImageFont

ROOT=Path(__file__).resolve().parents[1]
OUT=ROOT/'docs/assets'
OUT.mkdir(parents=True,exist_ok=True)
FONTDIR=Path('/usr/share/fonts/truetype/dejavu')
def font(size,mono=False,bold=False):
    name=('DejaVuSansMono' if mono else 'DejaVuSans')+('-Bold' if bold else '')+'.ttf'
    return ImageFont.truetype(str(FONTDIR/name),size)
BG='#0a1020'; PANEL='#111c2f'; EDGE='#23324b'; INK='#e7edf8'; MUTED='#8d9eb9'; TEAL='#59e4c6'; BLUE='#6ca7ff'; GOLD='#ffca80'

# Typographic project cover, not an application screenshot.
im=Image.new('RGB',(1440,560),BG);d=ImageDraw.Draw(im)
for x in range(32,1440,40):
    for y in range(30,560,40):d.ellipse((x,y,x+2,y+2),fill='#1c2a42')
d.rounded_rectangle((54,48,285,85),radius=18,fill='#17342f')
d.text((74,57),'BATCH PROCESSING',font=font(16,bold=True),fill=TEAL)
d.text((52,120),'CobQueue',font=font(94,bold=True),fill=INK)
d.text((58,242),'Progresso persistente.',font=font(31),fill=INK)
d.text((58,286),'Retomada previsível.',font=font(31),fill=INK)
d.text((58,384),'COBOL  /  SQLite  /  Docker',font=font(21,mono=True),fill=MUTED)
d.text((58,478),'v0.2.0     •     Filas com checkpoints e auditoria',font=font(18),fill=MUTED)
d.rounded_rectangle((845,95,1378,462),radius=24,fill=PANEL,outline=EDGE,width=2)
d.text((875,123),'CHECKPOINT POR REGISTRO',font=font(19,bold=True),fill=TEAL)
for i,(n,title,sub,color) in enumerate([('01','Reservar','Token exclusivo por execução',BLUE),('02','Processar','Resultado + progresso + auditoria',TEAL),('03','Retomar','Último checkpoint confirmado',GOLD)]):
    y=190+i*82
    d.rounded_rectangle((875,y,922,y+43),radius=12,fill='#22324c')
    d.text((883,y+10),n,font=font(18,mono=True,bold=True),fill=color)
    d.text((940,y-2),title,font=font(24,bold=True),fill=INK)
    d.text((940,y+31),sub,font=font(15),fill=MUTED)
im.save(OUT/'cover.png',optimize=True)

frames=[];transcript=[]
def terminal(title,lines):
    im=Image.new('RGB',(1440,850),BG);d=ImageDraw.Draw(im)
    d.text((44,30),'CobQueue',font=font(30,bold=True),fill=INK)
    d.text((250,40),title,font=font(20),fill=TEAL)
    d.rounded_rectangle((36,92,1404,786),radius=18,fill=PANEL,outline=EDGE,width=2)
    for i,c in enumerate(['#ed7780','#ffca80','#59e4c6']):
        d.ellipse((61+25*i,113,73+25*i,125),fill=c)
    d.text((160,109),'terminal  /  execução real da CLI',font=font(16),fill=MUTED)
    d.line((37,146,1402,146),fill=EDGE,width=2)
    for i,line in enumerate(lines):
        color=INK
        if line.startswith('$'):color=BLUE
        elif line.startswith(('DONE','ENQUEUED','PURGED')):color=TEAL
        elif line.startswith('FAILED'):color=GOLD
        elif line.startswith('#'):color=MUTED
        d.text((62,170+i*31),line,font=font(19,mono=True),fill=color)
    d.text((44,809),'Saída real renderizada • banco temporário • handler de soma 1..N',font=font(17),fill=MUTED)
    return im

with tempfile.TemporaryDirectory() as tmp:
    db=str(Path(tmp)/'demo.db')
    def run(args,expected=0):
        p=subprocess.run([str(ROOT/'build/cobqueue'),*args,'--db',db],text=True,capture_output=True,check=False)
        if p.returncode!=expected:raise RuntimeError((args,p.returncode,p.stderr))
        out=p.stdout.strip().splitlines()
        # Hide the ephemeral path only; don't rewrite execution results.
        if args[0]=='init':out=['Banco inicializado: <banco temporário>']
        transcript.extend(['$ cobqueue '+' '.join(args),*out,''])
        return out
    run(['init'])
    a=run(['enqueue','--name','fechamento','--items','8','--priority','90','--fail-until','1','--fail-at','4','--retry-base','1'])
    b=run(['enqueue','--name','relatorio','--items','5','--priority','10'])
    frames.append(terminal('01 / Dois lotes, prioridades diferentes',[
      '$ cobqueue enqueue --name fechamento --items 8 --priority 90',
      '# Configuração adicional: --fail-until 1 --fail-at 4 --retry-base 1',*a,'',
      '$ cobqueue enqueue --name relatorio --items 5 --priority 10',*b,'',
      '# O worker seleciona o maior valor de prioridade entre os lotes prontos.'
    ]))
    fail=run(['worker','--once'],3)
    pending=run(['list'])
    frames.append(terminal('02 / A falha preserva o progresso',[
      '$ cobqueue worker --once',*fail,'', '$ cobqueue list',*pending,'',
      '# Três registros já foram confirmados; a tentativa seguinte parte deles.'
    ]))
    time.sleep(2)
    done=run(['worker','--drain'])
    finished=run(['list'])
    lines=['$ cobqueue worker --drain',*done,'','$ cobqueue list',*finished,'',
           '# Resultado do lote 1: 1 + 2 + ... + 8 = 36, sem repetir registros.']
    final=terminal('03 / Retomada a partir do checkpoint 3',lines)
    frames.append(final)
    final.save(OUT/'terminal.png',optimize=True)
    run(['enqueue','--queue','financeiro','--name','conciliacao','--items','500','--delay','3600'])
    queues=run(['queues'])
    doctor=run(['doctor'])
    obs=terminal('04 / Visão global e saúde do banco (0.2.0)',[
      '$ cobqueue queues',*queues,'',
      '$ cobqueue doctor',*doctor,'',
      '# Todas as consultas também aceitam --format json.'])
    frames.append(obs)
    obs.save(OUT/'observability.png',optimize=True)
    time.sleep(1.2)  # cutoff 0 needs updated_at < now
    dry=run(['purge','--older-than-days','0','--dry-run'])
    purged=run(['purge','--older-than-days','0'])
    after=run(['queues'])
    ret=terminal('05 / Retenção com dry-run (0.2.0)',[
      '$ cobqueue purge --older-than-days 0 --dry-run',*dry,'',
      '$ cobqueue purge --older-than-days 0',*purged,'',
      '$ cobqueue queues',*after,'',
      '# Só lotes done/cancelled antigos; dead aguarda intervenção.'])
    frames.append(ret)
    ret.save(OUT/'purge.png',optimize=True)
(OUT/'demo-transcript.txt').write_text('\n'.join(transcript)+'\n')
frames[0].save(OUT/'demo.gif',save_all=True,append_images=frames[1:],duration=[3300,4500,5500,5500,5500],loop=0,optimize=True)
print('Generated cover.png, terminal.png, observability.png, purge.png, demo.gif and demo-transcript.txt')
