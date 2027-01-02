"""Scarica i caratteri calligrafici (licenza libera) per le firme scritte. Se uno non si scarica, si salta."""
import os
import sys
import urllib.parse
import urllib.request

BASE = 'https://raw.githubusercontent.com/google/fonts/main/'
CARATTERI = [
    'ofl/dancingscript/DancingScript[wght].ttf',
    'ofl/greatvibes/GreatVibes-Regular.ttf',
    'ofl/allura/Allura-Regular.ttf',
    'ofl/sacramento/Sacramento-Regular.ttf',
    'ofl/alexbrush/AlexBrush-Regular.ttf',
    'ofl/parisienne/Parisienne-Regular.ttf',
    'ofl/pinyonscript/PinyonScript-Regular.ttf',
    'ofl/mrdafoe/MrDafoe-Regular.ttf',
    'ofl/caveat/Caveat[wght].ttf',
    'apache/homemadeapple/HomemadeApple-Regular.ttf',
]

dest = os.path.join(os.path.dirname(__file__), '..', 'assets', 'caratteri_firma')
os.makedirs(dest, exist_ok=True)
fatti = 0
for c in CARATTERI:
    nome = c.split('/')[-1].replace('[wght]', '')
    percorso = os.path.join(dest, nome)
    if os.path.exists(percorso):
        fatti += 1
        continue
    url = BASE + urllib.parse.quote(c)
    try:
        with urllib.request.urlopen(url, timeout=60) as r:
            dati = r.read()
        if len(dati) > 1000 and dati[:4] in (b'\x00\x01\x00\x00', b'OTTO', b'true'):
            with open(percorso, 'wb') as f:
                f.write(dati)
            fatti += 1
            print('scaricato', nome)
        else:
            print('non valido', nome, file=sys.stderr)
    except Exception as e:  # noqa: BLE001
        print('saltato', nome, e, file=sys.stderr)
print(f'{fatti} caratteri per le firme')
