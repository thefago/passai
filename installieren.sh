#!/bin/sh
# SysGo.IT PassAI auf einem Server mit Debian 13 installieren oder aktualisieren.
#
#   curl -fsSL https://thefago.github.io/passai/installieren.sh | sudo sh
#
# Was passiert: PassAI kommt nach /opt/aisec (gehört root), der Tresor nach /var/lib/aisec (lesbar
# nur für das Konto „aisec“), der Befehl „aisec“ nach /usr/local/bin. PassAI läuft als Dienst und
# ist nur auf diesem Server erreichbar. Entfernen: sudo aisec server entfernen
#
# Das Paket und alle Bibliotheken prüfen wir gegen Prüfsummen. Bricht etwas ab, bleibt eine
# vorhandene Installation, wie sie war.
#
# Diese Datei erzeugt verteilung/bauen.py aus dem Repository von PassAI. Nicht von Hand ändern.
set -eu

QUELLE="https://thefago.github.io/passai"
PAKET="pakete/359f15b7875d7e00/aisecconnect-0.2.0-py3-none-any.whl"
PRUEFSUMME="359f15b7875d7e00bb22d9f8bc3f9f42f52ec2dcc4448fc50e08a6da2e146134"
ZIEL=/opt/aisec

abbruch() {
    printf '\nAbgebrochen: %s\n' "$1" >&2
    exit 1
}

holen() {
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --proto '=https' --retry 3 -o "$2" "$1"
    elif command -v wget >/dev/null 2>&1; then
        wget -q --https-only --tries=3 -O "$2" "$1"
    else
        abbruch "Es fehlt curl oder wget. Installier eines davon: apt install curl"
    fi
}

# Bringt den vorigen Stand zurück. „venv.alt“ gibt es nur, solange ein Austausch läuft.
getauscht=nein
zurueck() {
    [ -d "$ZIEL/venv.alt" ] || return 0
    systemctl stop aisec-agent.service 2>/dev/null || true
    rm -rf "$ZIEL/venv"
    mv "$ZIEL/venv.alt" "$ZIEL/venv"
}

aufraeumen() {
    ergebnis=$?
    trap '' INT TERM HUP
    set +e
    rm -rf "$arbeit"
    if [ "$getauscht" = ja ]; then
        zurueck
        # Der alte Stand richtet sich selbst wieder ein und prüft, ob sein Dienst antwortet
        if "$ZIEL/venv/bin/python" -I -u -m aisec server einrichten >/dev/null 2>&1; then
            printf '\nAbgebrochen: Der bisherige Stand läuft wieder.\n' >&2
        else
            printf '\nAbgebrochen: Der bisherige Stand ist zurück, sein Dienst startet aber nicht. %s\n' \
                "Der Grund steht hier: sudo journalctl -u aisec-agent -n 30" >&2
        fi
        [ "$ergebnis" = 0 ] && ergebnis=1
    fi
    exit "$ergebnis"
}

# Alles in einer Funktion, die erst die letzte Zeile aufruft: Reißt der Download mittendrin ab,
# führt die Shell nichts Halbes aus.
installieren() {
    [ "$(id -u)" = 0 ] || abbruch "Dafür braucht es root. Führ den Befehl mit sudo aus oder als root."
    [ "$(uname -s)" = Linux ] || abbruch "Dieses Skript ist für Linux-Server."
    [ -d /run/systemd/system ] || abbruch "Dieser Rechner läuft nicht mit systemd."
    umask 022

    if ! python3 -I -c 'import ensurepip, venv' 2>/dev/null; then
        command -v apt-get >/dev/null 2>&1 ||
            abbruch "Es fehlen python3 und python3-venv. Installier sie über deine Paketverwaltung."
        echo "Python wird über die Paketverwaltung installiert …"
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -qq
        apt-get install -y -qq --no-install-recommends python3 python3-venv ca-certificates \
            >/dev/null
    fi
    python3 -I -c 'import sys; sys.exit(sys.version_info < (3, 11))' ||
        abbruch "Python ist zu alt. PassAI braucht Version 3.11 oder neuer, Debian 13 bringt 3.13 mit."

    arbeit=$(mktemp -d)
    trap aufraeumen EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM HUP
    echo "PassAI wird geladen …"
    datei="$arbeit/$(basename "$PAKET")"
    holen "$QUELLE/$PAKET" "$datei" || abbruch "Der Download hat nicht geklappt. Versuch es später erneut."
    echo "$PRUEFSUMME  $datei" | sha256sum -c --status ||
        abbruch "Die Prüfsumme des Pakets stimmt nicht. Es ist nichts installiert."

    echo "Bibliotheken werden geladen und geprüft …"
    mkdir -p "$ZIEL"
    chown root:root "$ZIEL"
    chmod 755 "$ZIEL"
    neu="$ZIEL/venv.neu"
    rm -rf "$neu"
    /usr/bin/env python3 -I -m venv "$neu"
    pip() {
        "$neu/bin/python" -I -m pip install --isolated --quiet --disable-pip-version-check \
            --no-cache-dir --no-deps "$@"
    }
    pip --no-index "$datei" || abbruch "Das Paket ließ sich nicht entpacken."
    sperrdatei=$("$neu/bin/python" -I -c \
        'import importlib.util as u, os; print(os.path.join(os.path.dirname(u.find_spec("aisec").origin), "dienst.lock"))')
    pip --only-binary :all: --require-hashes -r "$sperrdatei" ||
        abbruch "Eine Bibliothek fehlt oder ihre Prüfsumme stimmt nicht. Prüf die Verbindung zu pypi.org."
    "$neu/bin/python" -I -m aisec --version >/dev/null || abbruch "PassAI startet hier nicht."

    # Erst jetzt den alten Stand ablösen. Liegt noch einer da, wurde der letzte Aufruf mittendrin
    # beendet; dann ist der beiseitegelegte der letzte, der sicher lief.
    if [ -d "$ZIEL/venv.alt" ]; then
        zurueck
    fi
    aktualisiert=nein
    if [ -d "$ZIEL/venv" ]; then
        aktualisiert=ja
        systemctl stop aisec-agent.service 2>/dev/null || true
        getauscht=ja
        mv "$ZIEL/venv" "$ZIEL/venv.alt"
    fi
    mv "$neu" "$ZIEL/venv"
    "$ZIEL/venv/bin/python" -I -u -m aisec server einrichten || exit 1
    if [ "$aktualisiert" = ja ]; then
        getauscht=nein
        rm -rf "$ZIEL/venv.weg"
        mv "$ZIEL/venv.alt" "$ZIEL/venv.weg"
        rm -rf "$ZIEL/venv.weg"
        echo "PassAI ist aktualisiert. Ist der Tresor jetzt gesperrt, entsperr ihn: aisec entsperren"
    fi
}

installieren
