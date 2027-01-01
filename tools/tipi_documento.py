"""Aggiunge agli Info.plist di iOS e macOS il tipo PDF, così compare «Apri con Codex»
in File, Finder, Mail, Safari e nel menu Condividi."""
import plistlib
import sys


def aggiorna(percorso, mac):
    with open(percorso, 'rb') as f:
        p = plistlib.load(f)
    p['CFBundleDocumentTypes'] = [{
        'CFBundleTypeName': 'Documento PDF',
        'CFBundleTypeRole': 'Editor',
        'LSHandlerRank': 'Alternate',
        'LSItemContentTypes': ['com.adobe.pdf'],
    }]
    # pagine web da «Crea PDF da pagina web» anche se non sono in https
    p['NSAppTransportSecurity'] = {'NSAllowsArbitraryLoadsInWebContent': True}
    if not mac:
        # indirizzi codex://web?url=… dall'estensione «PDF con Codex» del menu Condividi
        p['CFBundleURLTypes'] = [{'CFBundleURLName': 'it.codex.web', 'CFBundleURLSchemes': ['codex']}]
        p['UIFileSharingEnabled'] = True
        p['LSSupportsOpeningDocumentsInPlace'] = True
        p['UISupportsDocumentBrowser'] = False
        # iPad: Split View e Slide Over (accanto ad altre app) in tutte le orientazioni
        p['UIRequiresFullScreen'] = False
        p['UISupportedInterfaceOrientations~ipad'] = [
            'UIInterfaceOrientationPortrait', 'UIInterfaceOrientationPortraitUpsideDown',
            'UIInterfaceOrientationLandscapeLeft', 'UIInterfaceOrientationLandscapeRight']
        p['NSCameraUsageDescription'] = p.get('NSCameraUsageDescription', 'Per scansionare i documenti con la fotocamera.')
    with open(percorso, 'wb') as f:
        plistlib.dump(p, f)
    print('tipo PDF aggiunto a', percorso)


if __name__ == '__main__':
    aggiorna(sys.argv[1], False)
    aggiorna(sys.argv[2], True)
