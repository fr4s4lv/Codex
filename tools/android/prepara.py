"""Completa il progetto Android creato da «flutter create»: nome, «Apri con Codex» per i PDF e firma.

La firma dev'essere sempre la stessa, altrimenti Android rifiuta gli aggiornamenti.
Si usa la chiave di prova di questa cartella, oppure quella propria indicata con le variabili
ANDROID_KEYSTORE, ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_ALIAS e ANDROID_KEY_PASSWORD.
"""
import json
import os
import re

QUI = os.path.dirname(os.path.abspath(__file__))
APP = os.path.join(os.path.dirname(os.path.dirname(QUI)), 'android', 'app')

FILTRI = '''
            <intent-filter>
                <action android:name="android.intent.action.VIEW" />
                <category android:name="android.intent.category.DEFAULT" />
                <data android:scheme="content" />
                <data android:scheme="file" />
                <data android:mimeType="application/pdf" />
            </intent-filter>
            <intent-filter>
                <action android:name="android.intent.action.SEND" />
                <action android:name="android.intent.action.SEND_MULTIPLE" />
                <category android:name="android.intent.category.DEFAULT" />
                <data android:mimeType="application/pdf" />
            </intent-filter>
            <intent-filter android:label="Crea PDF con Codex">
                <action android:name="android.intent.action.SEND" />
                <category android:name="android.intent.category.DEFAULT" />
                <data android:mimeType="text/plain" />
            </intent-filter>
            <meta-data android:name="flutter_deeplinking_enabled" android:value="false" />
        </activity>'''


def manifesto():
    f = os.path.join(APP, 'src', 'main', 'AndroidManifest.xml')
    t = open(f, encoding='utf-8').read()
    if 'application/pdf' in t:
        return
    t = re.sub(r'android:label="[^"]*"', 'android:label="Codex"', t, count=1)
    t = t.replace('<application', '<application\n        android:largeHeap="true"', 1)
    t, n1 = re.subn(r'android:launchMode="[^"]*"', 'android:launchMode="singleTask"', t, count=1)
    t, n2 = re.subn(r'\n\s*</activity>', lambda _: FILTRI, t, count=1)
    if not (n1 and n2):
        raise SystemExit('AndroidManifest.xml diverso dal previsto:\n' + t)
    open(f, 'w', encoding='utf-8').write(t)


def gradle():
    f = os.path.join(APP, 'build.gradle.kts')
    t = open(f, encoding='utf-8').read()
    if 'create("codex")' in t:
        return
    chiave = os.environ.get('ANDROID_KEYSTORE') or os.path.join(QUI, 'chiave-prova.jks')
    parola = os.environ.get('ANDROID_KEYSTORE_PASSWORD') or 'musicalia-prova'
    alias = os.environ.get('ANDROID_KEY_ALIAS') or 'musicalia'
    parola_chiave = os.environ.get('ANDROID_KEY_PASSWORD') or parola

    def k(s):
        return json.dumps(s).replace('$', '\\$')

    firma = f'''signingConfigs {{
        create("codex") {{
            storeFile = file({k(chiave)})
            storePassword = {k(parola)}
            keyAlias = {k(alias)}
            keyPassword = {k(parola_chiave)}
        }}
    }}

    buildTypes {{'''
    t, n1 = re.subn(r'buildTypes\s*\{', lambda _: firma, t, count=1)
    t, n2 = re.subn(r'signingConfig = signingConfigs.getByName\("debug"\)',
                    'signingConfig = signingConfigs.getByName("codex")', t, count=1)
    if not (n1 and n2):
        raise SystemExit('build.gradle.kts diverso dal previsto:\n' + t)
    open(f, 'w', encoding='utf-8').write(t)


def radice():
    """Alcuni pacchetti dichiarano una versione vecchia dell'SDK, rifiutata dalle librerie recenti."""
    f = os.path.join(os.path.dirname(APP), 'build.gradle.kts')
    t = open(f, encoding='utf-8').read()
    if 'compileSdk minimo' in t:
        return
    t = '''// l'analisi lint dei pacchetti in compilazione si blocca su alcuni di essi (image_picker): non serve all'app
subprojects {
    tasks.matching { it.name.startsWith("lintVital") }.configureEach { enabled = false }
}

// compileSdk minimo per tutti i pacchetti
subprojects {
    afterEvaluate {
        val android = extensions.findByName("android") ?: return@afterEvaluate
        val leggi = android.javaClass.methods.firstOrNull { it.name == "getCompileSdk" && it.parameterCount == 0 }
        val scrivi = android.javaClass.methods.firstOrNull { it.name == "setCompileSdk" && it.parameterCount == 1 }
        if (leggi != null && scrivi != null && ((leggi.invoke(android) as? Int) ?: 0) < 36) scrivi.invoke(android, 36)
    }
}

''' + t
    open(f, 'w', encoding='utf-8').write(t)


manifesto()
gradle()
radice()
print('progetto Android di Codex pronto')
