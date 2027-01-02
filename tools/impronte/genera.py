"""Archivio delle impronte dei caratteri per il riconoscimento dei font nelle scansioni.

Scarica i caratteri più diffusi di Google Fonts (licenza libera), disegna alcune lettere campione e ne salva
l'impronta: la forma ridotta a una griglia 12×12 (16 toni di grigio), il rapporto larghezza/altezza e l'altezza
rispetto alla «H». Il file (compresso) va in assets/impronte/caratteri.bin.
"""
import gzip
import io
import json
import os
import re
import struct
import sys
import urllib.request

from PIL import Image, ImageDraw, ImageFont

CARATTERI = 'aegkmnrstyfhQRGKMSabdpqx2357'
LATO = 12
QUANTI = int(os.environ.get('QUANTI_FAMIGLIE', '900'))
CARTELLA = os.path.join(os.path.dirname(__file__), 'cache')
DEST = os.path.join(os.path.dirname(__file__), '..', '..', 'assets', 'impronte', 'caratteri.bin')
CATEGORIE = {'SANS_SERIF': 0, 'SERIF': 1, 'DISPLAY': 2, 'HANDWRITING': 3, 'MONOSPACE': 4}


def scarica(url, intestazioni=None):
    r = urllib.request.Request(url, headers=intestazioni or {})
    with urllib.request.urlopen(r, timeout=60) as f:
        return f.read()


def catalogo():
    testo = scarica('https://fonts.google.com/metadata/fonts').decode('utf-8')
    if testo.startswith(")]}'"):
        testo = testo[4:]
    j = json.loads(testo)
    famiglie = j['familyMetadataList']
    famiglie.sort(key=lambda f: f.get('popularity', 99999))
    return famiglie


def file_ttf(famiglia, varianti):
    # l'interfaccia CSS di Google Fonts, chiamata senza un browser, risponde con i file TrueType
    nome = famiglia.replace(' ', '+')
    css = scarica(f'https://fonts.googleapis.com/css?family={nome}:{",".join(varianti)}').decode('utf-8')
    blocchi = re.findall(r'font-style:\s*(\w+);\s*font-weight:\s*(\d+);.*?src:\s*url\(([^)]+)\)', css, re.S)
    return [(s, int(w), u) for s, w, u in blocchi]


def impronta(font, c, altezza_h):
    img = Image.new('L', (200, 200), 0)
    d = ImageDraw.Draw(img)
    d.text((40, 20), c, font=font, fill=255)
    box = img.getbbox()
    if not box:
        return None
    x0, y0, x1, y1 = box
    w, h = x1 - x0, y1 - y0
    if w < 2 or h < 2:
        return None
    ritaglio = img.crop(box)
    lato = max(w, h)
    quadrato = Image.new('L', (lato, lato), 0)
    quadrato.paste(ritaglio, ((lato - w) // 2, (lato - h) // 2))
    piccolo = quadrato.resize((LATO, LATO), Image.BOX)
    valori = [min(15, v // 16) for v in piccolo.getdata()]
    griglia = bytes((valori[i] << 4) | valori[i + 1] for i in range(0, len(valori), 2))
    rapporto = min(255, int(round(w / h * 64)))
    rel = min(255, int(round(h / max(1, altezza_h) * 100)))
    return rapporto, rel, griglia


def main():
    os.makedirs(CARTELLA, exist_ok=True)
    def categoria(f):
        return (f.get('category') or '').upper().replace(' ', '_').replace('-', '_')

    tutte = catalogo()
    print(len(tutte), 'famiglie nel catalogo; categorie:', sorted({categoria(f) for f in tutte}))
    famiglie = [f for f in tutte if categoria(f) in CATEGORIE][:QUANTI]
    voci = []
    for n, f in enumerate(famiglie):
        nome = f['family']
        disponibili = set(f.get('fonts', {}).keys())
        varianti = [v for v in ('400', '700', '400i') if v in disponibili] or sorted(disponibili)[:1]
        try:
            elenco = file_ttf(nome, varianti)
        except Exception as e:  # noqa: BLE001
            print('saltato', nome, e, file=sys.stderr)
            continue
        for stile, peso, url in elenco:
            locale = os.path.join(CARTELLA, re.sub(r'[^A-Za-z0-9]', '', nome) + f'-{peso}{stile[0]}.ttf')
            try:
                if not os.path.exists(locale):
                    with open(locale, 'wb') as out:
                        out.write(scarica(url))
                font = ImageFont.truetype(locale, 96)
            except Exception as e:  # noqa: BLE001
                print('saltato', nome, peso, e, file=sys.stderr)
                continue
            img = Image.new('L', (200, 200), 0)
            ImageDraw.Draw(img).text((40, 20), 'H', font=font, fill=255)
            bh = img.getbbox()
            altezza_h = (bh[3] - bh[1]) if bh else 70
            impronte = [impronta(font, c, altezza_h) for c in CARATTERI]
            voci.append((nome, peso, 1 if stile == 'italic' else 0, CATEGORIE[categoria(f)], impronte))
        if n % 50 == 0:
            print(n, nome, len(voci))
    buf = io.BytesIO()
    buf.write(b'CXFP')
    buf.write(struct.pack('>HHB', 1, len(CARATTERI), LATO))
    buf.write(CARATTERI.encode('ascii'))
    buf.write(struct.pack('>I', len(voci)))
    for nome, peso, corsivo, cat, impronte in voci:
        b = nome.encode('utf-8')
        buf.write(struct.pack('>B', len(b)))
        buf.write(b)
        buf.write(struct.pack('>HBB', peso, corsivo, cat))
        for imp in impronte:
            if imp is None:
                buf.write(b'\x00\x00\x00' + bytes(LATO * LATO // 2))
            else:
                rapporto, rel, griglia = imp
                buf.write(struct.pack('>BBB', 1, rapporto, rel))
                buf.write(griglia)
    os.makedirs(os.path.dirname(DEST), exist_ok=True)
    with open(DEST, 'wb') as out:
        out.write(gzip.compress(buf.getvalue(), 9))
    print(len(voci), 'caratteri,', os.path.getsize(DEST), 'byte')


if __name__ == '__main__':
    main()
