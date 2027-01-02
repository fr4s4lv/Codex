"""Dizionario italiano per il controllo ortografico: parole con la loro frequenza (le più comuni prima)."""
import gzip
import os
import re
import sys
import urllib.request

URL = 'https://raw.githubusercontent.com/hermitdave/FrequencyWords/master/content/2018/it/it_full.txt'
DEST = os.path.join(os.path.dirname(__file__), '..', 'assets', 'dizionario', 'it.txt.gz')
parola = re.compile(r"^[a-zàáâäèéêëìíîïòóôöùúûüçñ']+$")

if os.path.exists(DEST):
    print('dizionario già presente')
    sys.exit(0)
try:
    with urllib.request.urlopen(URL, timeout=120) as r:
        righe = r.read().decode('utf-8').splitlines()
except Exception as e:  # noqa: BLE001
    print('dizionario non scaricato:', e, file=sys.stderr)
    sys.exit(0)
tenute = []
for riga in righe:
    parti = riga.split(' ')
    if len(parti) != 2:
        continue
    w, n = parti[0], int(parti[1])
    if n < 3 or len(w) > 30 or not parola.match(w):
        continue
    tenute.append(f'{w}\t{n}')
with open(DEST, 'wb') as f:
    f.write(gzip.compress('\n'.join(tenute).encode('utf-8'), 9))
print(len(tenute), 'parole nel dizionario')
