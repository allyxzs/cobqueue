#!/usr/bin/env python3
"""Generate a C string from the authoritative SQL migration."""
import json
from pathlib import Path
root = Path(__file__).resolve().parents[1]
(root / 'build').mkdir(exist_ok=True)
(root / 'build/schema.h').write_text('static const char schema_sql[] =\n' +
    '\n'.join(json.dumps(line + '\n') for line in (root / 'sql/schema.sql').read_text().splitlines()) + ';\n')
