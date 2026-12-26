# SysGo.IT PassAI – Webseite

Startseite und Datenschutzerklärung von SysGo.IT PassAI, veröffentlicht mit GitHub Pages:

* Startseite: <https://thefago.github.io/passai/>
* Datenschutzerklärung: <https://thefago.github.io/passai/datenschutz.html>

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

## Aufbau

* `index.html`, `datenschutz.html` – reines HTML, keine Skripte, keine Cookies, strenge CSP.
* `assets/tokens.css`, `assets/fonts.css`, `assets/fonts/` – Design-Tokens und Schriften von
  SysGo.IT, lokal eingebunden (Schriften unter SIL Open Font License, siehe `OFL-*.txt`).
* `assets/style.css` – Grundstile aus den Markenvorgaben, Abschnitt 10.4.
* Logo, Favicon und App-Kachel unverändert aus dem Programm übernommen.

* `installieren.sh`, `pakete/` – erzeugt aus dem Repository von PassAI, nicht von Hand ändern.

## Ändern

Auf GitHub die Datei öffnen, auf den Stift klicken, ändern, „Commit changes“. Nach etwa einer
Minute ist die Seite neu.

In `datenschutz.html` stehen unter „Verantwortlich“ noch Platzhalter «…» für Anschrift und
E-Mail-Adresse von SysGo.IT. Die trägt SysGo.IT selbst ein.
