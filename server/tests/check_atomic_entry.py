"""Check admission's atomicity bound against the pinned CLI GVM's 1024-op slice.

Usage: python3 check_atomic_entry.py server.disasm
This verifies the bytecode property on which the server's event gate relies.
"""
from pathlib import Path
import re
import sys

text = Path(sys.argv[1]).read_text()
functions = dict(re.findall(r'^\.function ([^(]+)[^\n]*\n(.*?)(?=^\.function |\Z)',text,re.M|re.S))
allowed = {'LOAD_LOCAL','STORE_LOCAL','LOAD_CONST','GET_FIELD','SET_FIELD','ADD','MOD'}
for name in ['onConnectionAccepted','onConnectionClosed','onMessageReceived']:
    lines = [line for line in functions[name].splitlines() if re.match(r'^\s+[0-9A-Fa-f]+:',line)]
    finish = next((i for i,line in enumerate(lines) if 'SET_FIELD' in line and 'AppState.nextTicket' in line),None)
    assert finish is not None, f'{name}: missing ticket reservation'
    prefix = lines[:finish+1]
    assert len(prefix)<1024, (name,len(prefix))
    for line in prefix:
        op = line.split(':',1)[1].strip().split()[0]
        assert op in allowed, (name,line)
        if op in {'GET_FIELD','SET_FIELD'}:
            assert 'AppState.nextTicket' in line, (name,line)
    print(f'PASS {name}: ticket reserved in {len(prefix)} non-yielding instructions (<1024)')
