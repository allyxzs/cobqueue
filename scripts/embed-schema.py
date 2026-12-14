#!/usr/bin/env python3
"""Generate a C string from the authoritative SQL migration."""
import json
from pathlib import Path
root = Path(__file__).resolve().parents[1]
(root / 'build').mkdir(exist_ok=True)
def embed(name, path):
    return ('static const char %s[] =\n' % name +
        '\n'.join(json.dumps(line + '\n')
                   for line in path.read_text().splitlines()) + ';\n')
(root / 'build/schema.h').write_text(
    embed('schema_sql', root / 'sql/schema.sql') +
    embed('migrate_v1_v2_sql', root / 'sql/migrate-v1-v2.sql'))
