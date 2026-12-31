# SysGo.IT PassAI – Webseite

Startseite, Datenschutzerklärung und Öffnen-Seite von SysGo.IT PassAI, veröffentlicht mit GitHub Pages:

* Startseite: <https://thefago.github.io/passai/>
* Datenschutzerklärung: <https://thefago.github.io/passai/datenschutz.html>
* Weitergegebene Datei öffnen: <https://thefago.github.io/passai/oeffnen>

Diese Adressen stehen bei Google auf der Zustimmungsseite (Google Auth Platform → Branding).

## PassAI auf einem Server installieren (Testversion)

Für Debian 13. Der Befehl installiert PassAI als Dienst, derselbe Befehl aktualisiert es später:

```bash
curl -fsSL https://thefago.github.io/passai/installieren.sh | sudo sh
```

Danach in deinem eigenen Konto, nicht im Konto der KI-Programme:

```bash
aisec init
```

Vorher ansehen kannst du das Skript hier: [installieren.sh](installieren.sh). Es prüft das Paket unter
`pakete/` und alle Bibliotheken gegen Prüfsummen. Entfernen: `sudo aisec server entfernen`, dein Tresor bleibt
dabei verschlüsselt liegen.

## Tresor-Server: PassAI getrennt von den KI-Programmen (Testversion)

Für Server, auf denen KI-Programme mit vollen Rechten arbeiten: Der Tresor läuft als Container auf einem
zweiten Server mit Docker. Der Server mit den KI-Programmen verbindet sich über SSH und kann freigegebene
Einträge verwenden, aber nichts im Klartext sehen, ändern oder verwalten. Noch auf keinem Server im Internet
gelaufen.

Auf dem Server für den Tresor, mit seinem Namen oder seiner IPv4-Adresse:

```bash
curl -fsSL https://thefago.github.io/passai/tresor-server.sh | sudo sh -s -- passai.example.org
```

Auf dem Server mit den KI-Programmen, nur das Programm ohne Tresor und Dienst:

```bash
curl -fsSL https://thefago.github.io/passai/verbinden.sh | sudo sh
```

Beide Skripte sagen am Ende, wie es weitergeht. Vorher ansehen: [tresor-server.sh](tresor-server.sh),
[verbinden.sh](verbinden.sh). Derselbe Befehl aktualisiert später; startet der neue Stand des Tresor-Servers
nicht, läuft der alte weiter.

Zum Nachlesen auf dem Tresor-Server: `man aisec`.

## Aufbau

* `index.html`, `datenschutz.html` – reines HTML, keine Skripte, keine Cookies, strenge CSP.
* `assets/tokens.css`, `assets/fonts.css`, `assets/fonts/` – Design-Tokens und Schriften von
  SysGo.IT, lokal eingebunden (Schriften unter SIL Open Font License, siehe `OFL-*.txt`).
* `assets/style.css` – Grundstile aus den Markenvorgaben, Abschnitt 10.4.
* Logo, Favicon und App-Kachel unverändert aus dem Programm übernommen.

* `installieren.sh`, `verbinden.sh`, `tresor-server.sh`, `oeffnen.html`, `pakete/` – erzeugt aus dem Repository
  von PassAI, nicht von Hand ändern.
* `oeffnen.html` – entschlüsselt Dateien, die jemand mit PassAI weitergegeben hat, im Browser. Die einzige Seite
  mit einem Skript; sie spricht nur mit dem Zeitschloss (`zeitschloss.sysgo.it`).

## Ändern

Auf GitHub die Datei öffnen, auf den Stift klicken, ändern, „Commit changes“. Nach etwa einer
Minute ist die Seite neu.

In `datenschutz.html` stehen unter „Verantwortlich“ noch Platzhalter «…» für Anschrift und
E-Mail-Adresse von SysGo.IT. Die trägt SysGo.IT selbst ein.
