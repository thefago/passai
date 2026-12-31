#!/bin/sh
# Tresor-Server von SysGo.IT PassAI auf einem Server mit Docker einrichten oder aktualisieren.
#
#   curl -fsSL https://thefago.github.io/passai/tresor-server.sh | sudo sh -s -- <Adresse> [Port]
#
# <Adresse> ist der Name oder die IPv4-Adresse, unter der dieser Server aus dem Internet erreichbar
# ist, zum Beispiel passai.example.org. Der Port ist frei wählbar, Standard 47122. Beim
# Aktualisieren lässt du beides weg.
#
# Was passiert: In /opt/passai-tresor (nur für root) entsteht aus dem geprüften Paket das Abbild
# „passai-tresor“, und ein Container startet damit. Von außen erreichbar ist ein einziger Port: SSH
# für das Konto „ki“. Es hat keine Shell und darf nur zwei Ports von PassAI weiterleiten – die
# Werkzeuge für KI-Programme und den Proxy für Befehle. Verwaltet wird nur von diesem Server aus,
# mit dem Befehl „aisec“, den das Skript samt Man-Page anlegt. Der Tresor liegt in /opt/passai-tresor/daten.
#
# Entfernen (der Tresor bleibt liegen):  … | sudo sh -s -- entfernen
#
# Was wir prüfen: Das Paket von PassAI und alle Python-Bibliotheken haben feste Prüfsummen. Das
# Grundabbild (Debian 13 von Docker Hub) und die Debian-Pakete darin holt Docker in der jeweils
# aktuellen Fassung – so kommen Sicherheitsupdates ohne neues Skript an; die Debian-Pakete sind von
# Debian signiert. Willst du das Grundabbild selbst festlegen: PASSAI_BASIS=debian@sha256:…
# Startet der neue Stand nicht, kommt der zurück, der zuletzt nachweislich lief.
#
# Diese Datei erzeugt verteilung/bauen.py aus dem Repository von PassAI. Nicht von Hand ändern.
set -eu

# Alles Weitere steht in einem einzigen Block. Die Shell liest ihn ganz, bevor sie etwas davon
# ausführt: Reißt der Download mittendrin ab, passiert nichts – auch nicht mit weniger Angaben, als
# du gemacht hast.
{
QUELLE="https://thefago.github.io/passai"
PAKET="pakete/08b5c3f933a95002/aisecconnect-0.2.0-py3-none-any.whl"
PRUEFSUMME="08b5c3f933a95002e5dda51cc5353d29dbe8fcd0d837fadc1be64c6c10d12b7e"
ZIEL=/opt/passai-tresor
BEFEHL=/usr/local/bin/aisec
MANPAGE=/usr/local/share/man/man1/aisec.1
SPERRE=/run/passai-tresor.sperre
NAME=passai-tresor
BILD=passai-tresor
# Nummern der Konten im Container (stehen so auch im Dockerfile)
KONTO_AISEC=47110
KONTO_KI=47111
KONTO_VERWALTER=47112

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

braucht_root() {
    [ "$(id -u)" = 0 ] || abbruch "Dafür braucht es root. Führ den Befehl mit sudo aus oder als root."
    [ "$(uname -s)" = Linux ] || abbruch "Dieses Skript ist für Linux-Server."
}

braucht_docker() {
    command -v docker >/dev/null 2>&1 ||
        abbruch "Docker fehlt auf diesem Server. Installier es zuerst: https://docs.docker.com/engine/install/"
    docker compose version >/dev/null 2>&1 ||
        abbruch "Es fehlt „docker compose“. Installier das Paket docker-compose-plugin."
    docker info >/dev/null 2>&1 ||
        abbruch "Docker läuft nicht. Starte es mit: systemctl start docker"
    # Die Ordner des Tresors gehören festen Kontonummern. Setzt Docker die Nummern um, stimmen sie
    # im Container nicht mehr.
    case "$(docker info --format '{{.SecurityOptions}}' 2>/dev/null)" in
    *rootless* | *userns*)
        abbruch "Docker läuft hier ohne root-Rechte oder mit umgesetzten Kontonummern (rootless, userns-remap). Damit kann der Tresor-Server noch nicht umgehen. Nimm einen Server, auf dem Docker wie üblich als root läuft."
        ;;
    esac
}

# Die Dateien für das Abbild stehen in diesem Skript. So gibt es nur zwei Dinge zu prüfen: dieses
# Skript und das Paket mit seiner Prüfsumme.
schreibe_bauplan() {
    cat >"$1/Dockerfile" <<'PASSAI_DATEI_ENDE'
# Tresor-Server von SysGo.IT PassAI: Agent und SSH-Dienst in einem Container.
# Gebaut wird er auf deinem Server aus dem geprüften Paket (verteilung/tresor-server.sh).
ARG BASIS=debian:trixie-slim
FROM ${BASIS}

ARG PAKET
ENV DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8
# Daran erkennt das Einrichtungsskript alte Abbilder von PassAI und räumt nur sie weg.
LABEL passai.tresor="1"

# Erst alle Pakete des Grundabbilds auf den aktuellen Stand bringen, dann das Nötige installieren.
# Das Einrichtungsskript baut jedes Mal ohne Zwischenspeicher – so kommen Sicherheitsupdates für
# den SSH-Dienst wirklich an.
# Die Schlüssel, die das Paket beim Installieren erzeugt, wären in jedem Abbild gleich: weg damit.
# Der Tresor-Server erzeugt seinen eigenen beim ersten Start im dauerhaften Speicher.
RUN apt-get update -qq \
 && apt-get upgrade -y -qq --no-install-recommends >/dev/null \
 && apt-get install -y -qq --no-install-recommends python3 python3-venv ca-certificates \
        openssh-server tini >/dev/null \
 && rm -rf /var/lib/apt/lists/* /etc/ssh/ssh_host_* /etc/ssh/sshd_config.d

# Feste Nummern: Der dauerhafte Speicher gehört auch nach einem neuen Abbild denselben Konten.
#   aisec      – der Agent, hält den Tresor
#   ki         – einziges Konto für SSH, und das Konto, in dem der SSH-Dienst selbst läuft; seine
#                „Shell“ ist die Auskunft, das Kennwortfeld „*“ heißt: kein Kennwort möglich, das
#                Konto ist aber nicht gesperrt
#   verwalter  – für dich: docker exec -it -u verwalter passai-tresor aisec …
RUN groupadd --gid 47110 aisec \
 && useradd --uid 47110 --gid aisec --no-create-home --home-dir /var/lib/aisec/daten \
        --shell /usr/sbin/nologin aisec \
 && groupadd --gid 47111 ki \
 && install -d -m 555 /usr/local/lib/aisec/leer \
 && useradd --uid 47111 --gid ki --no-create-home --home-dir /usr/local/lib/aisec/leer \
        --shell /usr/local/lib/aisec/fern-info --password '*' ki \
 && groupadd --gid 47112 verwalter \
 && useradd --uid 47112 --gid verwalter --no-create-home --home-dir /austausch \
        --shell /usr/sbin/nologin verwalter

COPY ${PAKET} /tmp/paket/
RUN python3 -I -m venv /opt/aisec/venv \
 && /opt/aisec/venv/bin/python -I -m pip install --isolated --quiet --disable-pip-version-check \
        --no-cache-dir --no-deps --no-index /tmp/paket/*.whl \
 && /opt/aisec/venv/bin/python -I -m pip install --isolated --quiet --disable-pip-version-check \
        --no-cache-dir --no-deps --only-binary :all: --require-hashes \
        -r "$(/opt/aisec/venv/bin/python -I -c 'import importlib.util as u, os; print(os.path.join(os.path.dirname(u.find_spec("aisec").origin), "dienst.lock"))')" \
 && rm -rf /tmp/paket \
 && /opt/aisec/venv/bin/python -I -m aisec --version

COPY sshd_config /etc/aisec/sshd_config
COPY fern-info /usr/local/lib/aisec/fern-info
# Die Verwaltung im Container findet PassAI über diese beiden Dateien; sie entstehen beim ersten
# Start im dauerhaften Speicher.
RUN chmod 644 /etc/aisec/sshd_config \
 && chmod 755 /usr/local/lib/aisec/fern-info \
 && ln -s /var/lib/aisec/oeffentlich/verbindung.json /opt/aisec/verbindung.json \
 && ln -s /var/lib/aisec/oeffentlich/ca.pem /opt/aisec/ca.pem \
 && printf '#!/bin/sh\nexec /opt/aisec/venv/bin/python -I -m aisec "$@"\n' > /usr/local/bin/aisec \
 && chmod 755 /usr/local/bin/aisec
# Einstellungen des SSH-Dienstes schon beim Bauen prüfen (mit einem Wegwerf-Schlüssel). Hier
# läuft die Prüfung als root und braucht dafür den Ordner /run/sshd; im Betrieb läuft der Dienst
# als Konto „ki“ und braucht ihn nicht.
RUN mkdir -p /run/sshd \
 && ssh-keygen -q -t ed25519 -N '' -f /tmp/probe \
 && /usr/sbin/sshd -t -f /etc/aisec/sshd_config -h /tmp/probe \
 && rm -rf /tmp/probe /tmp/probe.pub /run/sshd

EXPOSE 2222
ENTRYPOINT ["/usr/bin/tini", "--", "/opt/aisec/venv/bin/python", "-I", "-m", "aisec", "tresor-server", "start"]
PASSAI_DATEI_ENDE
    cat >"$1/sshd_config" <<'PASSAI_DATEI_ENDE'
# SSH-Dienst des Tresor-Servers von SysGo.IT PassAI.
#
# Er nimmt aus dem Internet genau ein Konto an: „ki“. Dieses Konto bekommt keine Shell, kein
# Terminal und keine Dateiübertragung. Es darf nur zwei Ports von PassAI weiterleiten: die Werkzeuge
# für KI-Programme (47112) und den Proxy für Befehle (47111). Die Verwaltung (47110) erreicht es
# nicht. Alle Grenzen stehen hier – was in den Schlüsselzeilen steht, kann sie nur enger machen.
#
# Der Dienst läuft selbst als Konto „ki“, ohne root-Rechte und ohne ein einziges Sonderrecht. Ein
# anderes Konto könnte er gar nicht annehmen. Seine eigene Sandbox für den Teil, der vor der
# Anmeldung mit Fremden spricht, behält er dabei.
#
# Diese Datei gehört zum Abbild und ist im laufenden Container nicht änderbar.

Port 2222
AddressFamily inet
ListenAddress 0.0.0.0
HostKey /var/lib/aisec/ssh/ssh_host_ed25519_key
PidFile none

# --- Wer sich anmelden darf: nur „ki“, nur mit einem eingetragenen Ed25519-Schlüssel
AllowUsers ki
PermitRootLogin no
AuthenticationMethods publickey
PubkeyAuthentication yes
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitEmptyPasswords no
HostbasedAuthentication no
IgnoreRhosts yes
KerberosAuthentication no
GSSAPIAuthentication no
UsePAM no
StrictModes yes
# Die Liste führt PassAI in seinem eigenen Ordner. Der SSH-Dienst liest sie über ein Programm des
# Abbilds: höchstens 256 KiB, ohne einer Verknüpfung zu folgen und ohne auf eine Leitung zu warten.
AuthorizedKeysFile none
AuthorizedKeysCommand /usr/bin/dd iflag=nofollow,nonblock,fullblock bs=262144 count=1 status=none if=/var/lib/aisec/oeffentlich/authorized_keys
AuthorizedKeysCommandUser ki

# --- Was eine Verbindung darf: zwei Ports weiterleiten, sonst nichts
AllowTcpForwarding local
PermitOpen 127.0.0.1:47112 127.0.0.1:47111
PermitListen none
GatewayPorts no
AllowStreamLocalForwarding no
AllowAgentForwarding no
X11Forwarding no
PermitTunnel no
PermitTTY no
PermitUserEnvironment no
PermitUserRC no
# Fragt jemand trotzdem nach einer Sitzung, läuft nur diese eine Auskunft (Ports und Zertifikat).
ForceCommand /usr/local/lib/aisec/fern-info
MaxSessions 2

# --- Verfahren: nur aktuelle
HostKeyAlgorithms ssh-ed25519
PubkeyAcceptedAlgorithms ssh-ed25519
CASignatureAlgorithms ssh-ed25519
KexAlgorithms mlkem768x25519-sha256,sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org
Ciphers chacha20-poly1305@openssh.com,aes256-gcm@openssh.com,aes128-gcm@openssh.com
MACs hmac-sha2-512-etm@openssh.com,hmac-sha2-256-etm@openssh.com
Compression no

# --- Schutz vor Ausprobieren und Überlast
MaxAuthTries 3
LoginGraceTime 20
# Höchstens 60 Verbindungen gleichzeitig vor der Anmeldung, je Adresse 20. Jede belegt zwei
# Prozesse; das Konto „ki“ bekommt insgesamt 384 (Start des Containers).
MaxStartups 20:30:60
PerSourceMaxStartups 20
# Nach Fehlversuchen nimmt der Dienst von einer Adresse eine Weile nichts mehr an (je Fehlversuch
# 5 Sekunden, wirksam ab 15). Höchstens zwei Minuten statt der üblichen zehn: Ein Server, dessen
# Schlüssel gerade erst eingetragen wurde, soll nicht lange ausgesperrt bleiben.
PerSourcePenalties max:2m
ClientAliveInterval 30
ClientAliveCountMax 3
TCPKeepAlive no

# --- Sonstiges
UseDNS no
LogLevel VERBOSE
PrintMotd no
PrintLastLog no
Banner none
VersionAddendum none
DebianBanner no
PASSAI_DATEI_ENDE
    cat >"$1/fern-info" <<'PASSAI_DATEI_ENDE'
#!/bin/sh
# Das einzige Programm, das der SSH-Dienst des Tresor-Servers für das Konto „ki“ ausführt – als
# Anmelde-Shell und als erzwungener Befehl. Es beachtet nichts, was der Aufrufer mitschickt, und
# gibt nur aus, was jeder verbundene Rechner wissen darf: die Ports und das Zertifikat von PassAI.
# Die Datei schreibt PassAI in seinen eigenen Ordner. Gelesen wird sie ohne einer Verknüpfung zu
# folgen: Dieses Konto darf auch den Schlüssel des Servers lesen, und der geht niemanden etwas an.
exec /usr/bin/dd iflag=nofollow,nonblock,fullblock bs=262144 count=1 status=none if=/var/lib/aisec/oeffentlich/info.json
PASSAI_DATEI_ENDE
}

schreibe_compose() {
    cat >"$1" <<'PASSAI_DATEI_ENDE'
# Tresor-Server von SysGo.IT PassAI. Adresse und Port stehen in der Datei „.env“ daneben.
#
# Von außen erreichbar ist ein einziger Port: SSH für das Konto „ki“, das nur zwei Ports von
# PassAI weiterleiten darf. Verwaltet wird nur von diesem Server aus:
#     sudo aisec <Befehl>   (das ist: docker exec -it -u verwalter passai-tresor aisec <Befehl>)
name: passai-tresor

services:
  tresor:
    image: passai-tresor:lokal
    container_name: passai-tresor
    hostname: passai-tresor
    restart: unless-stopped
    environment:
      PASSAI_ADRESSE: "${PASSAI_ADRESSE:?Trag PASSAI_ADRESSE in der Datei .env ein}"
      PASSAI_PORT: "${PASSAI_PORT:-47122}"
    # Nur IPv4: Über IPv6 sähe der SSH-Dienst statt der Adresse des Absenders die von Docker –
    # die Bindung eines Schlüssels an eine Adresse (--nur-von) wäre dann wirkungslos.
    ports:
      - "0.0.0.0:${PASSAI_PORT:-47122}:2222/tcp"
    volumes:
      - ./daten:/var/lib/aisec
      - ./austausch:/austausch
    # Das Abbild selbst ist nicht beschreibbar; Vorübergehendes liegt im Arbeitsspeicher.
    read_only: true
    tmpfs:
      - /run:mode=755,size=4m
      - /tmp:mode=1777,size=256m
    # Alle Sonderrechte weg bis auf die, ohne die es nicht geht. Sie braucht nur der Start des
    # Containers; die beiden Dienste laufen in eigenen Konten und haben kein einziges davon:
    #   SETUID, SETGID   PassAI als Konto „aisec“ und den SSH-Dienst als Konto „ki“ starten
    #   KILL             beide beim Beenden des Containers sauber anhalten
    # root kann im Container damit weder fremde Dateien lesen noch Besitzer ändern: Den Ordner
    # des Tresors betritt nur das Konto „aisec“. Als root läuft nur der Start – er prüft Ordner,
    # startet die Dienste und wartet; aus dem Netz liest er nichts.
    cap_drop:
      - ALL
    cap_add:
      - SETUID
      - SETGID
      - KILL
    security_opt:
      - no-new-privileges:true
    # Obergrenzen, keine Reservierung. Der Arbeitsspeicher reicht für das Entsperren auch mit den
    # höchsten Einstellungen, die PassAI für einen Tresor annimmt. Von den Prozessen bekommt das
    # Konto des SSH-Dienstes höchstens die Hälfte – der Rest bleibt PassAI, egal wie viele
    # Verbindungen offen sind.
    pids_limit: 768
    mem_limit: 2g
    memswap_limit: 2g
    networks:
      - tresor
    healthcheck:
      test: ["CMD", "/opt/aisec/venv/bin/python", "-I", "-m", "aisec", "tresor-server", "gesund"]
      interval: 30s
      timeout: 10s
      retries: 3
      start_period: 30s
    logging:
      driver: json-file
      options:
        max-size: "10m"
        max-file: "5"

networks:
  tresor:
    driver: bridge
PASSAI_DATEI_ENDE
}

schreibe_befehl() {
    cat >"$1" <<'PASSAI_DATEI_ENDE'
#!/bin/sh
# SysGo.IT PassAI: führt „aisec“ im Container des Tresor-Servers aus (passai-tresor).
# Angelegt von tresor-server.sh. Dateien für Import und Export: /opt/passai-tresor/austausch
if [ "$(id -u)" != 0 ] && [ ! -w /var/run/docker.sock ]; then
    echo "Dafür braucht es root. Führ aus: sudo aisec $*" >&2
    exit 2
fi
# Docker nennt auch einen Container „laufend“, der immer wieder neu startet oder angehalten ist –
# ein Befehl darin scheitert dann mit einer Meldung von Docker. Deshalb fragen wir den Zustand ab.
case "$(docker inspect -f '{{.State.Status}}' passai-tresor 2>/dev/null)" in
running) ;;
restarting)
    echo "Der Tresor-Server startet immer wieder neu. Was ihn aufhält, steht hier: sudo docker logs --tail 20 passai-tresor" >&2
    exit 1
    ;;
paused)
    echo "Der Tresor-Server ist angehalten. Setz ihn fort mit: sudo docker unpause passai-tresor" >&2
    exit 1
    ;;
*)
    echo "Der Tresor-Server läuft nicht. Starte ihn mit: sudo docker start passai-tresor – startet er nicht, steht der Grund hier: sudo docker logs --tail 20 passai-tresor" >&2
    exit 1
    ;;
esac
# Dateien für Import und Export: Was du in den Austausch-Ordner legst, muss das Konto im
# Container lesen können. Verknüpfungen fassen wir dabei nicht an.
if [ "$(id -u)" = 0 ] && [ -d /opt/passai-tresor/austausch ]; then
    chown -hR 47112:47112 /opt/passai-tresor/austausch 2>/dev/null || true
fi
if [ -t 0 ] && [ -t 1 ]; then
    terminal=-it
else
    terminal=-i
fi
exec docker exec "$terminal" -u verwalter -w /austausch -e "TERM=${TERM:-xterm}" passai-tresor aisec "$@"
PASSAI_DATEI_ENDE
    chmod 755 "$1"
}

schreibe_manpage() {
    cat >"$1" <<'PASSAI_DATEI_ENDE'
.\" Man-Page zu „aisec“ auf dem Tresor-Server von SysGo.IT PassAI (Container passai-tresor).
.\" Angelegt von tresor-server.sh; „tresor-server.sh entfernen“ nimmt sie wieder weg.
.TH AISEC 1 "Dezember 2026" "SysGo.IT PassAI" "Tresor-Server"
.nh
.ad l
.\" dasselbe für neuere Fassungen von groff: linksbündig, ohne Trennung
.ds AD l
.nr HY 0
.SH NAME
aisec \- Tresor für Zugangsdaten auf dem Tresor-Server verwalten
.SH ÜBERSICHT
.B sudo aisec
.I Befehl
.RI [ Angaben ]
.br
.B sudo aisec
.I Befehl
.B \-\-help
.SH BESCHREIBUNG
SysGo.IT PassAI bewahrt Zugangsdaten verschlüsselt auf. KI-Programme können sie verwenden, ohne sie im Klartext zu sehen.
.PP
Auf diesem Server läuft PassAI im Docker-Container
.BR passai-tresor .
.B aisec
gibt deine Eingaben dorthin weiter. Verwaltet wird nur hier: Server mit KI-Programmen erreichen über SSH die freigegebenen Einträge, aber keine Verwaltung.
.PP
Passwörter fragt PassAI immer verdeckt ab. Schreib sie nie als Angabe in die Befehlszeile, sonst stehen sie im Verlauf deiner Shell.
.SH BEGRIFFE
.TP
.B Tresor
Die verschlüsselte Datei mit deinen Einträgen. Es kann mehrere geben, offen ist immer nur einer. KI-Programme erreichen nur den offenen.
.TP
.B Eintrag
Ein Satz Zugangsdaten, zum Beispiel ein API-Schlüssel oder ein SSH-Zugang. Einträge liegen in Gruppen.
.TP
.B Freigabe
Legt fest, welches KI-Programm welche Gruppen verwenden darf. Vor jedem Zugriff fragt es nach deinem OK. Eine Gruppe kannst du auch ohne Rückfrage freigeben.
.TP
.B Freigabe-Code
Neun Ziffern, mit denen du einem KI-Programm im Chat dein OK gibst. Der Code gilt fünf Minuten, einmal und nur für dieses Programm. Er ist kein Passwort und kein Anmeldecode: Codes deiner Bank oder eines Kontos gibst du nie in einen Chat ein.
.TP
.B Fernzugang
Legt fest, welcher Server sich mit diesem Tresor-Server verbinden darf. Ein KI-Programm auf einem anderen Server braucht beides: den Fernzugang seines Servers und eine Freigabe.
.SH ERSTE SCHRITTE
.SS "Neuen Tresor hier anlegen"
.EX
sudo aisec init
sudo aisec gruppe anlegen Server
sudo aisec eintrag anlegen \-\-gruppe Server
.EE
.PP
Den Wiederherstellungsschlüssel zeigt PassAI nur einmal. Schreib ihn auf Papier. Ohne ihn kommst du nicht mehr an den Tresor, wenn du das Hauptpasswort vergisst.
.SS "Tresor vom Handy oder PC über Google Drive holen"
Leg den Tresor zuerst auf dem anderen Gerät auf Google Drive ab. Dann hier, ohne
.BR init :
.PP
.EX
sudo aisec drive anmelden
sudo aisec drive holen
.EE
.PP
Beim Anmelden zeigt PassAI eine Adresse. Öffne sie in einem Browser, auch auf einem anderen Gerät, und melde dich bei Google an. Danach bleibt der Browser bei einer Adresse stehen, die mit http://127.0.0.1 beginnt und nicht lädt. Das ist richtig so: Kopier die ganze Adresse und füg sie hier ein. Gib sie niemandem weiter.
.PP
Gibt es hier schon einen Tresor, holst du einen weiteren mit
.BR "sudo aisec tresor hinzufuegen \-\-drive" .
.SS "Server mit KI-Programmen verbinden"
.IP 1. 4
Hier den Verbindungscode zeigen. Er ist nicht geheim:
.IP
.EX
sudo aisec fernzugang code
.EE
.IP 2. 4
Auf dem anderen Server, im Konto der KI-Programme und ohne sudo:
.IP
.EX
aisec fern einrichten \fIVerbindungscode\fR
.EE
.IP
Vergleich die Zeilen, mit denen sich der Tresor-Server ausweist, mit denen aus Schritt 1.
.IP 3. 4
Hier den Schlüssel zulassen, den der andere Server zeigt, und eine Gruppe freigeben, nur mit deinem OK:
.IP
.EX
sudo aisec fernzugang anlegen \-\-name \fIName\fR \e
    \-\-schluessel '\fISchlüssel\fR' \-\-nur-von \fIAdresse\fR
sudo aisec freigabe anlegen \-\-fuer claude-code \-\-fuer codex \e
    \-\-gruppe Server
.EE
.IP
.B \-\-nur-von
lässt du weg, wenn der andere Server keine feste Adresse hat.
.IP
Jedes
.B \-\-fuer
legt eine eigene Freigabe an, mit eigener Kennung und eigenem Zugangsschlüssel. Lass weg, was du nicht verwendest. Bei
.B \-\-gruppe
steht die Gruppe im Tresor, in der die Zugangsdaten für die KI-Programme liegen, Untergruppen gehören dazu. Alle Namen zeigt
.BR "sudo aisec gruppe liste" .
Namen mit Leerzeichen setzt du in Anführungszeichen.
.IP 4. 4
Auf dem anderen Server fertig machen:
.IP
.EX
aisec fern pruefen
aisec fern adressen erlauben \fIWebadresse\fR
aisec verbinden claude-code \-\-grant \fIKennung\fR
aisec verbinden codex \-\-grant \fIKennung\fR
.EE
.IP
Jedes Programm verbindest du mit der Kennung seiner eigenen Freigabe. Du findest sie hier mit
.BR "sudo aisec freigabe liste" .
Erlaube nur die Webadressen deiner Einträge.
.SH ALLTAG
.SS "Nach einem Neustart"
Der Tresor ist dann gesperrt, KI-Programme bekommen nichts. Entsperren:
.PP
.EX
sudo aisec status
sudo aisec entsperren
.EE
.SS "Tresor länger offen halten"
Der Tresor sperrt sich nach 15 Minuten ohne Verwendung, spätestens 4 Stunden nach deiner letzten Eingabe. Ändern oder ausschalten:
.PP
.EX
sudo aisec einstellungen \-\-auto-sperre 60 \-\-nur-hier
sudo aisec einstellungen \-\-auto-sperre 0 \-\-nur-hier
.EE
.PP
Mit 0 bleibt er offen, bis du ihn sperrst oder der Server neu startet. Ohne
.B \-\-nur-hier
gilt der Wert auf allen Geräten mit diesem Tresor, auch auf deinem Handy. Mit
.B \-\-beim-start ja
öffnet er sich nach einem Neustart von selbst. Dann liegt der Schlüssel dafür neben dem Tresor auf diesem Server: Wer hier root ist, kommt an deine Einträge.
.SS "Etwas stimmt nicht: Zugang sofort beenden"
.EX
sudo aisec sperren
.EE
.PP
Ab jetzt bekommt kein KI\-Programm mehr etwas. Zum Aufräumen fragt PassAI wieder nach dem Hauptpasswort und öffnet dabei den Tresor. Nimm deshalb zuerst dem Server den Zugang, das beendet auch offene Verbindungen:
.PP
.EX
sudo aisec fernzugang entfernen \fIName\fR
sudo aisec freigabe widerrufen \fIFreigabe\fR
sudo aisec protokoll
.EE
.SS "Einem KI\-Programm dein OK geben"
Braucht ein KI-Programm dein OK, bittet es dich im Chat um einen Freigabe-Code. Liegt der Tresor auf Google Drive, holst du ihn auf deinem Handy oder PC mit „Freigabe-Code holen“. Sonst hier:
.PP
.EX
sudo aisec freigabe code
.EE
.PP
Oder du beantwortest die Anfragen gleich hier. Lass dafür diesen Befehl in einem eigenen Fenster laufen, bis du ihn mit Strg+C beendest:
.PP
.EX
sudo aisec anfragen \-\-warten
.EE
.PP
Jedes Erlauben und jeder Code fragen nach dem Hauptpasswort. Dein OK gilt je nach Wahl einmal, 15 Minuten oder 1 Stunde, für diesen Chat des Programms und für die Einträge, die du dabei siehst.
.PP
Ein Eintrag kann zusätzlich verlangen, dass du jede einzelne Verwendung bestätigst
.RB ( "eintrag anlegen \-\-bestaetigung ja" ).
.SS "Zugangsdaten an jemanden weitergeben"
.EX
sudo aisec weitergeben \fIEintrag\fR
.EE
.PP
PassAI legt eine verschlüsselte Datei in den Austausch-Ordner und zeigt danach das Passwort dazu, nur einmal. Der Empfänger öffnet die Datei in seinem Browser oder in PassAI, ohne weitere Angaben einmal in den nächsten sieben Tagen. Schick ihm die Datei und sag ihm das Passwort auf einem anderen Weg, am sichersten am Telefon.
.PP
Was der Empfänger einmal gelesen hat, holst du nicht zurück. Braucht er den Zugang nicht mehr, ändere das Passwort beim Dienst.
.B sudo aisec bericht
erinnert dich daran, sobald die Zeit um ist.
.PP
Bequemer geht das Weitergeben am Handy oder PC, wenn dort derselbe Tresor liegt.
.SS "Mehrere Befehle nacheinander"
.B sudo aisec konsole
fragt einmal nach dem Hauptpasswort. Danach gibst du die Befehle ohne „sudo aisec“ ein.
.SH BEFEHLE
Alle Angaben zu einem Befehl zeigt
.BR \-\-help ,
zum Beispiel
.BR "sudo aisec eintrag anlegen \-\-help" .
Das ändert nichts.
.SS "Tresor öffnen und schließen"
.TP
.B status
Zeigen, ob der Tresor offen oder gesperrt ist.
.TP
\fBentsperren\fR [\fB\-\-tresor\fR \fIName\fR]
Tresor mit dem Hauptpasswort öffnen.
.TP
.B sperren
Tresor sofort schließen.
.TP
.B konsole
Einmal anmelden, dann mehrere Befehle nacheinander.
.SS "Tresore"
.TP
.B init
Den ersten Tresor anlegen.
.TP
.B tresor liste
Alle Tresore auf diesem Server zeigen.
.TP
\fBtresor waehlen\fR \fIName\fR
Einen anderen Tresor wählen. Sperr den offenen zuerst.
.TP
\fBtresor anlegen\fR [\fB\-\-name\fR \fIName\fR]
Weiteren Tresor anlegen.
.TP
\fBtresor hinzufuegen \-\-drive\fR | \fB\-\-datei\fR \fIDatei\fR
Tresor von Google Drive oder aus einer Tresordatei dazunehmen.
.TP
\fBtresor umbenennen\fR \fIName\fR
Dem offenen Tresor einen neuen Namen geben.
.TP
.B tresor entfernen
Den offenen Tresor von diesem Server löschen. Eine Kopie auf Google Drive bleibt. Gibt es keine Kopie, sind seine Einträge verloren.
.SS "Google Drive"
.TP
.B drive status
Zeigen, wo der Tresor liegt und wann er zuletzt abgeglichen wurde.
.TP
.B drive anmelden
Diesen Tresor bei einem Google-Konto anmelden.
.TP
.B drive holen
Den ersten Tresor dieses Servers aus dem Google-Konto holen.
.TP
.B drive ablegen
Den offenen Tresor in das Google-Konto legen.
.TP
.B drive trennen
Den Tresor wieder nur auf diesem Server führen. Die Datei bei Google bleibt.
.SS "Gruppen und Einträge"
.TP
.B gruppe liste
Alle Gruppen zeigen.
.TP
\fBgruppe anlegen\fR \fIName\fR [\fB\-\-in\fR \fIGruppe\fR]
Gruppe anlegen. Dazu gibt es
.BR umbenennen ,
.B verschieben
und
.BR loeschen .
.TP
\fBeintrag liste\fR [\fISuche\fR]
Einträge zeigen oder suchen, ohne Werte.
.TP
\fBeintrag zeigen\fR \fIEintrag\fR
Alles zu einem Eintrag zeigen außer den geheimen Werten.
.TP
\fBeintrag werte\fR \fIEintrag\fR
Die geheimen Werte im Klartext zeigen. Fragt nach dem Hauptpasswort.
.TP
\fBeintrag anlegen\fR [\fIName\fR]
Eintrag anlegen. Was fehlt, fragt PassAI ab; mit
.B \-\-kurz
nur das Nötige.
.TP
\fBeintrag aendern\fR \fIEintrag\fR
Eintrag ändern. Nach einem neuen Passwort fragt
.BR \-\-neuer-wert .
.TP
\fBeintrag verlauf\fR \fIEintrag\fR
Einen früheren Wert zurückholen oder den Verlauf leeren.
.TP
\fBeintrag loeschen\fR \fIEintrag\fR
In den Papierkorb legen.
.TP
\fBpapierkorb\fR \fBliste\fR | \fBzurueckholen\fR | \fBloeschen\fR | \fBleeren\fR
Gelöschte Einträge zurückholen oder endgültig löschen.
.SS "KI-Programme und andere Server"
.TP
.B freigabe liste
Alle Freigaben mit ihrer Kennung zeigen, dazu was gerade mit deinem OK gilt.
.TP
\fBfreigabe anlegen \-\-fuer\fR \fIProgramm\fR \fB\-\-gruppe\fR \fIGruppe\fR
Einem KI-Programm eine Gruppe freigeben, nur mit deinem OK. Programme:
.BR claude-desktop ", " claude-code ", " codex ", " chatgpt-business ", " other .
Beide Angaben gehen mehrfach; jedes Programm bekommt seine eigene Freigabe.
Mit
.B \-\-ablauf
.I JJJJ-MM-TT
nennst du den letzten Tag, an dem sie gilt. Mit
.B \-\-ohne-rueckfrage
.I Gruppe
darf das Programm diese Gruppe jederzeit verwenden, solange der Tresor offen ist.
.TP
\fBfreigabe code\fR [\fIFreigabe\fR] [\fB\-\-eintrag\fR \fIName\fR | \fB\-\-gruppe\fR \fIGruppe\fR] [\fB\-\-dauer einmal\fR | \fB15min\fR | \fB1std\fR]
Freigabe-Code holen, den du dem Programm in den Chat schreibst.
.TP
\fBfreigabe aendern\fR \fIFreigabe\fR
Gruppen, Bezeichnung oder den letzten Tag ändern.
.TP
\fBfreigabe beenden\fR \fIFreigabe\fR
Alle laufenden OKs und offenen Freigabe-Codes beenden. Die Freigabe bleibt.
.TP
\fBfreigabe codes-zulassen\fR \fIFreigabe\fR
Nach drei falschen Codes wieder Codes annehmen.
.TP
\fBfreigabe widerrufen\fR \fIFreigabe\fR
Freigabe sofort ungültig machen.
.B freigabe loeschen
nimmt sie danach aus der Liste.
.TP
.B fernzugang code
Verbindungscode für einen neuen Server zeigen.
.TP
.B fernzugang liste
Zeigen, welche Server sich verbinden dürfen.
.TP
\fBfernzugang anlegen\fR
Einem Server die Verbindung erlauben, siehe ERSTE SCHRITTE.
.TP
\fBfernzugang entfernen\fR \fIName\fR
Einem Server den Zugang nehmen. Offene Verbindungen enden sofort.
.TP
\fBanfragen\fR [\fB\-\-warten\fR]
Anfragen von KI-Programmen erlauben oder ablehnen. Mit
.B \-\-warten
läuft der Befehl weiter und zeigt neue.
.SS "Überblick und Passwörter"
.TP
\fBprotokoll\fR [\fISuche\fR] [\fB\-\-anzahl\fR \fIZahl\fR]
Zeigen, was wann verwendet wurde.
.TP
\fBbericht\fR [\fB\-\-lecks\fR]
Schwache, mehrfach verwendete und alte Passwörter finden, dazu Zugangsdaten, die du weitergegeben hast. Braucht ein Empfänger seinen Zugang weiter, hört die Erinnerung auf mit
.B \-\-nicht-erinnern
.IR Eintrag .
.TP
\fBpasswort\fR [\fB\-\-laenge\fR \fIZahl\fR | \fB\-\-woerter\fR \fIZahl\fR]
Ein starkes Passwort oder eine Wortfolge erzeugen.
.SS "Einstellungen und Schutz"
.TP
.B einstellungen
Einstellungen des offenen Tresors zeigen und ändern. Einen eigenen Wert für die automatische Sperre nimmst du mit
.B \-\-sperre-wie-alle
wieder weg.
.TP
.B hauptpasswort
Hauptpasswort ändern. Andere Geräte, die diesen Tresor über Google Drive verwenden, sperren sich, bis du sie mit dem neuen entsperrst.
.TP
.B wiederherstellung
Neuen Wiederherstellungsschlüssel erzeugen.
.TP
.B recover
Hauptpasswort vergessen: mit dem Wiederherstellungsschlüssel ein neues setzen.
.TP
.B schluesseldatei einrichten
Eine Schlüsseldatei als zweites Geheimnis neben dem Hauptpasswort verlangen.
.SS "Sichern, importieren, exportieren, weitergeben"
.TP
.B sicherung liste
Datensicherungen des Tresors zeigen.
.TP
\fBsicherung zurueckspielen\fR \fIName\fR
Einen früheren Stand zurückholen.
.TP
\fBimportieren\fR \fIDatei\fR
Datei von PassAI oder einem anderen Passwortmanager übernehmen, auch eine, die dir jemand weitergegeben hat.
.TP
\fBexportieren\fR [\fIDatei\fR]
Gruppen in eine Datei schreiben. Je nach Format stehen Passwörter darin im Klartext.
.TP
\fBweitergeben\fR [\fIEintrag\fR ...] [\fB\-\-gruppe\fR \fIGruppe\fR] [\fB\-\-neu\fR]
Einträge als verschlüsselte Datei für jemand anderen speichern. Mit
.B \-\-neu
fragt PassAI nach einem Eintrag, der nur in diese Datei kommt.
.IP
Wie oft sich die Datei öffnen lässt, sagt
.B \-\-oeffnungen
.IR Anzahl :
1 bis 5, mit 0 beliebig oft. Wie lange, sagt
.B \-\-tage
.I Anzahl
(1 bis 14) oder
.B \-\-bis
.IR JJJJ-MM-TT ,
ab wann
.B \-\-von
.IR JJJJ-MM-TT .
Eine Uhrzeit gehört mit in Anführungszeichen, zum Beispiel "2027-01-05 18:00". Dieser Server rechnet in Weltzeit (UTC): In Mitteleuropa ist es im Winter eine Stunde später, im Sommer zwei.
.IP
Notizen, weitere Felder, Gruppennamen und der Schlüssel für Einmalcodes gehen nur auf Wunsch mit:
.BR "\-\-mit notizen" ", " felder ", " gruppen " oder " einmalcode .
Sperrt ein Mailprogramm HTML-Dateien, hilft
.BR \-\-nur-daten .
.PP
Dateien für Import, Export, Weitergeben und
.B tresor hinzufuegen \-\-datei
liegen im Austausch-Ordner. Nenn beim Befehl nur den Dateinamen und lösch sie danach.
.SH NUR FÜR DEN PC
.B aisec \-\-help
nennt auch Befehle, die du auf diesem Server nicht brauchst, darunter
.BR agent ", " oeffnen ", " verknuepfung ", " tray ", " dienst ", " https ", " server ", " mcp ", " verbinden
und
.BR fern .
Die letzten beiden verwendest du auf dem Server mit den KI-Programmen.
.SH DATEIEN
.TP
.I /opt/passai-tresor/daten
Tresor, Protokoll und Schlüssel dieses Servers. Nur für root, nicht von Hand ändern.
.TP
.I /opt/passai-tresor/austausch
Austausch-Ordner für Import, Export und Weitergeben.
.TP
.I /opt/passai-tresor/.env
Adresse und Port des Tresor-Servers. Ändern kannst du beides, indem du das Einrichtungsskript mit der neuen Adresse ausführst.
.SH WENN ETWAS NICHT KLAPPT
.TP
.B Läuft der Container?
.EX
sudo docker ps \-\-filter name=passai-tresor
.EE
In der Zeile sollte „healthy“ stehen.
.TP
.B Er startet nicht
.EX
sudo docker logs \-\-tail 20 passai-tresor
.EE
.TP
.B Der andere Server kommt nicht durch
Prüf dort mit
.B aisec fern pruefen
und sieh nach, ob eine Firewall den Port sperrt, normalerweise 47122 (TCP).
.TP
.B Umlaute fehlen auf dieser Seite
.EX
LC_ALL=C.UTF-8 man aisec
.EE
.SH AKTUALISIEREN UND ENTFERNEN
Aktualisieren, danach einmal entsperren:
.PP
.EX
curl -fsSL https://thefago.github.io/passai/tresor-server.sh | sudo sh
.EE
.PP
Entfernen. Der Tresor bleibt verschlüsselt in /opt/passai-tresor/daten liegen:
.PP
.EX
curl -fsSL https://thefago.github.io/passai/tresor-server.sh \e
    | sudo sh -s \-\- entfernen
.EE
.SH SIEHE AUCH
.BR docker (1),
.BR ssh (1)
PASSAI_DATEI_ENDE
    chmod 644 "$1"
}

# Zum Nachlesen: man aisec. Eine fremde Seite gleichen Namens bleibt stehen, und ohne die Man-Page
# läuft der Tresor-Server genauso – deshalb bricht hier nichts ab. Rückgabe 1: nicht angelegt.
manpage_anlegen() {
    if [ -e "$MANPAGE" ] || [ -L "$MANPAGE" ]; then
        grep -q "$NAME" "$MANPAGE" 2>/dev/null || return 1
    fi
    # umask 077 gilt hier nicht: Nachlesen darf jeder
    (umask 022 && mkdir -p "$(dirname "$MANPAGE")") 2>/dev/null || return 1
    { schreibe_manpage "$MANPAGE.neu" && mv -f "$MANPAGE.neu" "$MANPAGE"; } 2>/dev/null && return 0
    rm -f "$MANPAGE.neu"
    return 1
}

# Eine Frage an den Tresor-Server selbst (aisec tresor-server …), als root im Container. Im Konto
# des SSH-Dienstes liefe sie mit weniger Rechten – aber wer diesen Dienst übernommen hat, könnte
# dann die Antwort fälschen, also auch den Verbindungscode. root liest dafür nur, was root selbst
# und PassAI geschrieben haben, und fragt sonst den Kernel.
im_container() {
    docker exec "$NAME" /opt/aisec/venv/bin/python -I -m aisec tresor-server "$@"
}

# „docker compose“ mit genau unserer Datei und unseren Angaben. Sonst gingen Variablen aus der
# Umgebung von root vor (PASSAI_PORT, COMPOSE_FILE …), und eine compose.override.yaml im Ordner
# würde eingemischt – der Tresor-Server liefe dann anders, als dieses Skript es geprüft hat.
compose() (
    unset PASSAI_ADRESSE PASSAI_PORT COMPOSE_FILE COMPOSE_PROJECT_NAME COMPOSE_PROFILES \
        COMPOSE_ENV_FILES COMPOSE_PATH_SEPARATOR
    cd "$ZIEL" &&
        exec docker compose -p "$NAME" -f "$ZIEL/compose.yaml" --env-file "$ZIEL/.env" "$@"
)

# Nur ein Lauf zur selben Zeit: Zwei brächten einander Abbild, Dateien und den bewiesenen Stand
# durcheinander. Die Sperre hält der Kernel – endet dieser Lauf, wie auch immer, ist sie wieder
# frei. Die Datei darf nur root öffnen: Wer sie lesen kann, könnte die Sperre halten und jeden Lauf
# aufhalten. Ohne das Werkzeug dafür (flock, auf Debian und Ubuntu immer da) oder ohne den Ordner
# /run geht es ohne Sperre weiter.
sperren() {
    command -v flock >/dev/null 2>&1 || return 0
    (umask 077 && : >>"$SPERRE" && chmod 600 "$SPERRE") 2>/dev/null || return 0
    exec 9<"$SPERRE"
    flock -n 9 ||
        abbruch "Gerade läuft schon ein anderer Lauf dieses Skripts. Warte, bis er fertig ist, und versuch es dann noch einmal. Dieser Lauf hat nichts verändert."
}

# Strg+C und das Ende der Sitzung beenden den Lauf geordnet: Danach räumt „aufraeumen“ auf.
signale_an() {
    trap 'exit 130' INT
    trap 'exit 143' TERM HUP
}

# Der Befehl „aisec“ gehört entweder dem Tresor-Server oder einer direkten Installation von
# PassAI – nie beiden.
befehl_frei() {
    [ ! -d "$BEFEHL" ] ||
        abbruch "$BEFEHL ist ein Ordner. Dort legt dieses Skript den Befehl „aisec“ an. Benenn den Ordner um und versuch es dann noch einmal."
    if [ -e "$BEFEHL" ] && ! grep -q "$NAME" "$BEFEHL" 2>/dev/null; then
        abbruch "Auf diesem Server ist PassAI schon direkt installiert ($BEFEHL). Beides zusammen geht nicht. Entferne es zuerst mit: sudo aisec server entfernen – der Tresor bleibt dabei in /var/lib/aisec liegen."
    fi
}

# Läuft der Tresor-Server und lauschen alle seine Ports? Wir fragen ihn selbst, statt auf die
# Zustandsprüfung von Docker zu warten – die meldet sich je nach Version erst nach einer Minute.
# Zweimal hintereinander muss es stimmen: Ein Container, der immer wieder neu startet, wirkt sonst
# für einen Augenblick gesund.
gesund() {
    versuch=0
    treffer=0
    while [ "$versuch" -lt 45 ]; do
        if im_container gesund >/dev/null 2>&1; then
            treffer=$((treffer + 1))
            [ "$treffer" -ge 2 ] && return 0
        else
            treffer=0
        fi
        sleep 2
        versuch=$((versuch + 1))
    done
    return 1
}

# Dieselbe Frage ohne Warten: Läuft gerade schon ein Tresor-Server, der gesund ist?
laeuft_gesund() {
    im_container gesund >/dev/null 2>&1 || return 1
    sleep 2
    im_container gesund >/dev/null 2>&1
}

# Datei ersetzen, ohne dass je eine halbe dasteht
ersetze() {
    cp -p "$1" "$2.neu" && mv -f "$2.neu" "$2"
}

# Der bewiesene Stand: das Abbild und die beiden Dateien, mit denen der Tresor-Server zuletzt
# nachweislich lief. Er ändert sich nur hier – nach einem Start, der die Prüfung bestanden hat.
# Alles andere (Abbild „lokal“, compose.yaml, .env) ist das, was gerade laufen soll.
hat_bewiesen() {
    docker image inspect "$BILD:bewiesen" >/dev/null 2>&1 &&
        [ -f "$ZIEL/compose.yaml.bewiesen" ] && [ -f "$ZIEL/.env.bewiesen" ]
}

# $1: das Abbild, das gerade nachweislich läuft. Die drei Teile gehören zusammen: Ein Abbruch
# mittendrin ließe einen Stand zurück, den es so nie gab. Deshalb ohne Unterbrechung – und
# scheitert ein Schritt, bleibt lieber gar kein Stand als ein halber. Rückgabe 1: nicht gemerkt.
merke_bewiesen() {
    trap '' INT TERM HUP
    gemerkt=0
    if ! { ersetze "$ZIEL/.env" "$ZIEL/.env.bewiesen" &&
        ersetze "$ZIEL/compose.yaml" "$ZIEL/compose.yaml.bewiesen" &&
        docker tag "$1" "$BILD:bewiesen"; }; then
        rm -f "$ZIEL/.env.bewiesen" "$ZIEL/compose.yaml.bewiesen"
        docker rmi "$BILD:bewiesen" >/dev/null 2>&1 || true
        gemerkt=1
    fi
    signale_an
    return "$gemerkt"
}

zurueck_zum_bewiesenen() {
    docker tag "$BILD:bewiesen" "$BILD:lokal" >/dev/null 2>&1
    ersetze "$ZIEL/.env.bewiesen" "$ZIEL/.env"
    ersetze "$ZIEL/compose.yaml.bewiesen" "$ZIEL/compose.yaml"
    compose up -d --force-recreate >/dev/null 2>&1
}

# stand: leer = nichts verändert, gebaut = nur das neue Abbild liegt bereit, neu = erster Start
# läuft, tausch = ein neuer Stand löst den bewiesenen ab
stand=""
arbeit=""
aufraeumen() {
    ergebnis=$?
    trap '' INT TERM HUP
    set +e
    [ -n "$arbeit" ] && rm -rf "$arbeit"
    if [ "$stand" = tausch ]; then
        # Der neue Stand hat es nicht geschafft: zurück zu dem, der zuletzt nachweislich lief
        zurueck_zum_bewiesenen
        docker rmi "$BILD:neu" >/dev/null 2>&1
        docker image prune -f --filter "label=passai.tresor=1" >/dev/null 2>&1
        # Nur behaupten, was stimmt
        if gesund; then
            printf '\nDer bisherige Stand läuft wieder. Ist der Tresor gesperrt: sudo aisec entsperren\n' >&2
        else
            printf '\nDer bisherige Stand ließ sich nicht wieder starten. Was ihn aufhält, steht hier: sudo docker logs --tail 20 %s\n' "$NAME" >&2
        fi
        [ "$ergebnis" = 0 ] && ergebnis=1
    elif [ "$stand" = neu ]; then
        # Sonst versuchte Docker den Start immer wieder. Ordner und Tresor bleiben liegen; das
        # Abbild, das nicht starten wollte, bleibt nicht als Stand zurück.
        compose down >/dev/null 2>&1
        docker rmi "$BILD:lokal" "$BILD:neu" >/dev/null 2>&1
        [ "$ergebnis" = 0 ] && ergebnis=1
    elif [ "$stand" = gebaut ]; then
        docker rmi "$BILD:neu" >/dev/null 2>&1
    fi
    exit "$ergebnis"
}

# Das Ende einer Ausgabe, eingerückt. Startet ein Container immer wieder neu, steht dieselbe
# Meldung viele Male da – eine reicht.
zeige_ende() {
    [ -s "$1" ] && tail -n 25 "$1" | uniq | sed 's/^/    /' >&2
    return 0
}

einrichten() {
    braucht_root
    braucht_docker
    umask 077

    adresse=${1:-}
    port=${2:-}
    if [ -f "$ZIEL/.env" ]; then
        [ -n "$adresse" ] || adresse=$(sed -n 's/^PASSAI_ADRESSE=//p' "$ZIEL/.env")
        [ -n "$port" ] || port=$(sed -n 's/^PASSAI_PORT=//p' "$ZIEL/.env")
    fi
    [ -n "$port" ] || port=47122
    [ -n "$adresse" ] ||
        abbruch "Es fehlt die Adresse, unter der dieser Server erreichbar ist. Häng sie an: … | sudo sh -s -- passai.example.org"
    # Geprüft wie in PassAI selbst (tunnel/keys.py): Was hier durchgeht, steht nachher genau so
    # im Verbindungscode. Erst die Zeichen, dann die Form.
    case "$adresse" in
    *[!A-Za-z0-9.-]*)
        abbruch "Die Adresse darf nur Buchstaben, Ziffern, Punkte und Bindestriche enthalten, zum Beispiel passai.example.org."
        ;;
    esac
    # Namen im Netz unterscheiden nicht zwischen Groß und Klein; der Verbindungscode nennt sie klein
    adresse=$(printf '%s' "$adresse" | tr 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' 'abcdefghijklmnopqrstuvwxyz')
    while [ "${adresse%.}" != "$adresse" ]; do adresse=${adresse%.}; done # Punkt am Ende zählt nicht
    form="Die Adresse muss ein Name wie passai.example.org sein oder eine IPv4-Adresse wie 203.0.113.7."
    case "$adresse" in
    "" | .* | -* | *- | *..* | *.-* | *-.*) abbruch "$form" ;;
    esac
    [ "${#adresse}" -le 253 ] || abbruch "$form"
    zu_lang=nein
    alt=$IFS
    IFS=.
    for teil in $adresse; do
        [ "${#teil}" -le 63 ] || zu_lang=ja
    done
    IFS=$alt
    [ "$zu_lang" = nein ] || abbruch "$form"
    # Endet sie auf eine Zahl (auch „0x7f“ läse das Netz als eine), ist sie kein Name: dann genau
    # vier Zahlen bis 255, ohne führende Null.
    zahl='(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])'
    if printf '%s\n' "${adresse##*.}" | grep -Eqx '[0-9]+|0x[0-9a-f]*'; then
        printf '%s\n' "$adresse" | grep -Eqx "($zahl\.){3}$zahl" || abbruch "$form"
    fi
    case "$port" in
    *[!0-9]* | "" | 0*) abbruch "Der Port muss eine Zahl zwischen 1 und 65535 sein." ;;
    esac
    { [ "${#port}" -le 5 ] && [ "$port" -le 65535 ]; } ||
        abbruch "Der Port muss eine Zahl zwischen 1 und 65535 sein."

    befehl_frei
    sperren
    for fremd in compose.override.yaml compose.override.yml docker-compose.override.yaml docker-compose.override.yml; do
        [ ! -e "$ZIEL/$fremd" ] ||
            echo "Hinweis: $ZIEL/$fremd wird nicht verwendet. Der Tresor-Server startet nur mit den Einstellungen, die dieses Skript prüft." >&2
    done

    arbeit=$(mktemp -d)
    trap aufraeumen EXIT
    signale_an
    mkdir "$arbeit/bau"
    echo "PassAI wird geladen …"
    datei="$arbeit/bau/$(basename "$PAKET")"
    holen "$QUELLE/$PAKET" "$datei" || abbruch "Der Download hat nicht geklappt. Versuch es später erneut."
    echo "$PRUEFSUMME  $datei" | sha256sum -c --status ||
        abbruch "Die Prüfsumme des Pakets stimmt nicht. Es ist nichts verändert."
    schreibe_bauplan "$arbeit/bau"

    echo "Das Abbild wird gebaut. Das dauert ein paar Minuten …"
    # PASSAI_BASIS: anderes Grundabbild, etwa aus einem eigenen Spiegel. Sonst das aktuelle Debian 13.
    if [ -n "${PASSAI_BASIS:-}" ]; then
        set -- --build-arg "BASIS=$PASSAI_BASIS"
    else
        set -- --pull
    fi
    # Ohne Zwischenspeicher: Nur so holt ein erneuter Lauf auch neue Sicherheitsupdates.
    # Unter eigenem Namen: Was gerade läuft („lokal“), bleibt unberührt, bis der neue Stand startet.
    docker build "$@" --no-cache -t "$BILD:neu" --build-arg "PAKET=$(basename "$PAKET")" "$arbeit/bau" \
        >"$arbeit/bau.log" 2>&1 || {
        zeige_ende "$arbeit/bau.log"
        abbruch "Das Abbild ließ sich nicht bauen. Prüf die Verbindung zu Docker Hub, deb.debian.org und pypi.org. Es ist nichts verändert."
    }
    stand=gebaut

    # Ordner und Rechte. Der Container ändert daran nichts, er prüft sie nur.
    install -d -m 700 -o 0 -g 0 "$ZIEL"
    install -d -m 755 -o 0 -g 0 "$ZIEL/daten"
    install -d -m 700 -o "$KONTO_AISEC" -g "$KONTO_AISEC" "$ZIEL/daten/daten"
    install -d -m 755 -o "$KONTO_AISEC" -g "$KONTO_AISEC" "$ZIEL/daten/oeffentlich"
    # Schlüssel des Tresor-Servers: root schreibt, das Konto des SSH-Dienstes liest nur
    install -d -m 750 -o 0 -g "$KONTO_KI" "$ZIEL/daten/ssh"
    schluessel="$ZIEL/daten/ssh/ssh_host_ed25519_key"
    if [ -f "$schluessel" ] && [ ! -L "$schluessel" ]; then
        chown -h "0:$KONTO_KI" "$schluessel"
        chmod 640 "$schluessel"
    fi
    install -d -m 700 -o "$KONTO_VERWALTER" -g "$KONTO_VERWALTER" "$ZIEL/austausch"

    # Gibt es einen Stand, zu dem wir zurückkehren können? Der bewiesene. Fehlt er, obwohl gerade
    # ein Tresor-Server gesund läuft (die Marke wurde entfernt, oder ein früherer Lauf brach hart
    # ab), dann ist es der – mit dem Abbild, aus dem er wirklich läuft. Was nur herumliegt, ohne
    # zu laufen, ist kein Stand, zu dem wir zurückkehren.
    bisher=nein
    if hat_bewiesen; then
        bisher=ja
    elif [ -f "$ZIEL/compose.yaml" ] && [ -f "$ZIEL/.env" ] && laeuft_gesund; then
        laufend=$(docker inspect -f '{{.Image}}' "$NAME" 2>/dev/null) || laufend=""
        # Er läuft gesund – ohne Weg zurück zu ihm fassen wir ihn nicht an
        { [ -n "$laufend" ] && merke_bewiesen "$laufend"; } ||
            abbruch "Der laufende Tresor-Server ließ sich nicht als Rückfallstand festhalten – ist der Speicher voll? Es ist nichts verändert. Schaff Platz und versuch es dann noch einmal."
        bisher=ja
    fi

    echo "Der Tresor-Server wird gestartet …"
    # Erst festhalten, wohin es bei einem Fehler zurückgeht – dann das Erste verändern
    if [ "$bisher" = ja ]; then stand=tausch; else stand=neu; fi
    docker tag "$BILD:neu" "$BILD:lokal"
    printf 'PASSAI_ADRESSE=%s\nPASSAI_PORT=%s\n' "$adresse" "$port" >"$ZIEL/.env.neu"
    mv -f "$ZIEL/.env.neu" "$ZIEL/.env"
    schreibe_compose "$ZIEL/compose.yaml.neu"
    mv -f "$ZIEL/compose.yaml.neu" "$ZIEL/compose.yaml"
    compose up -d --force-recreate --remove-orphans >"$arbeit/start.log" 2>&1 || {
        zeige_ende "$arbeit/start.log"
        abbruch "Der Container startet nicht. Ist der Port $port auf diesem Server schon belegt?"
    }
    if ! gesund; then
        docker logs --tail 25 "$NAME" >"$arbeit/start.log" 2>&1 || true
        zeige_ende "$arbeit/start.log"
        abbruch "Der Tresor-Server startet nicht. Was ihn aufhält, steht oben."
    fi
    merke_bewiesen "$BILD:lokal" ||
        echo "Hinweis: Der laufende Stand ließ sich nicht als Rückfallstand festhalten – ist der Speicher voll? Der Tresor-Server läuft trotzdem." >&2
    stand=""
    docker rmi "$BILD:neu" "$BILD:vorher" >/dev/null 2>&1 || true
    docker image prune -f --filter "label=passai.tresor=1" >/dev/null 2>&1 || true
    befehl_frei # noch einmal: Der Bau hat Minuten gedauert
    schreibe_befehl "$BEFEHL.neu"
    mv -f "$BEFEHL.neu" "$BEFEHL"
    nachlesen="sudo aisec --help"
    if manpage_anlegen && command -v man >/dev/null 2>&1; then
        nachlesen="man aisec"
    fi

    # Den Verbindungscode nennt der Tresor-Server selbst. Aus seinem Protokoll lesen wir ihn nie:
    # Dort steht auch, was fremde Rechner beim Verbinden mitschicken. Und er muss zu Adresse und
    # Port passen, die du angegeben hast. Dahinter stehen genau zwei Angaben, getrennt durch einen
    # Doppelpunkt: der Schlüssel des SSH-Dienstes und das Kennzeichen des Zertifikats von PassAI.
    code=$(im_container code 2>/dev/null) || code=""
    rest=${code#"passai1:$adresse:$port:"}
    if [ "$rest" = "$code" ]; then
        code=""
    else
        case "$rest" in
        *[!A-Za-z0-9+/=:]* | :* | *: | *:*:*) code="" ;;
        *:*) ;;
        *) code="" ;;
        esac
    fi
    [ -n "$code" ] || code="(zeigt dir: sudo aisec fernzugang code)"
    if [ -f "$ZIEL/daten/daten/aisec.vault" ]; then
        cat <<ENDE

Der Tresor-Server läuft mit dem neuen Stand. Der Tresor ist jetzt gesperrt, entsperr ihn mit:
  sudo aisec entsperren

Verbindungscode (unverändert, solange Adresse und Port gleich bleiben):
  $code

Alle Befehle zum Nachlesen: $nachlesen
ENDE
        return 0
    fi
    cat <<ENDE

Fertig. Der Tresor-Server läuft und startet mit diesem Server.

Verbindungscode – er ist nicht geheim:
  $code

So geht es weiter, hier auf diesem Server:
  1. sudo aisec init
       Tresor anlegen und Hauptpasswort festlegen. Liegt er schon auf Google Drive, holst du ihn
       stattdessen: sudo aisec drive anmelden, danach sudo aisec drive holen
  2. sudo aisec eintrag anlegen
       Einträge speichern. Oder eine Datei übernehmen: sudo aisec importieren <Datei>
  3. Auf dem Server mit den KI-Programmen: aisec fern einrichten <Verbindungscode>
       Er zeigt einen Schlüssel und den Befehl, mit dem du ihn hier einträgst – und wie du
       dort die Webadressen erlaubst, an die Befehle Zugangsdaten schicken dürfen.
  4. sudo aisec freigabe anlegen --fuer claude-code --fuer codex --gruppe <Gruppe>
       Lass weg, was du nicht verwendest; jedes Programm bekommt seine eigene Freigabe. <Gruppe>
       ist die Gruppe im Tresor mit den Zugangsdaten für sie. Alle zeigt: sudo aisec gruppe liste
       Das KI-Programm bittet dich dann vor jedem Zugriff um einen Freigabe-Code. Du holst ihn auf
       deinem Handy oder PC, wenn dort derselbe Tresor liegt, oder hier: sudo aisec freigabe code

Noch zu tun:
  - Port $port (TCP) in der Firewall für diesen Server freigeben, am besten nur für die Adresse
    des Servers mit den KI-Programmen. Docker öffnet den Port an ufw vorbei; eine Firewall beim
    Anbieter wirkt davor.
  - Nach jedem Neustart ist der Tresor gesperrt: sudo aisec entsperren
  - Der Tresor sperrt sich von selbst: nach 15 Minuten ohne Verwendung, spätestens 4 Stunden nach
    deiner letzten Eingabe. Soll er auf diesem Server offen bleiben:
    sudo aisec einstellungen --auto-sperre 0 --nur-hier

Dateien für Import und Export legst du in $ZIEL/austausch – im Container ist das der
aktuelle Ordner. Alle Befehle zum Nachlesen: $nachlesen
ENDE
}

entfernen() {
    braucht_root
    braucht_docker
    sperren
    if [ -f "$ZIEL/compose.yaml" ]; then
        compose down >/dev/null 2>&1 || true
    fi
    docker rm -f "$NAME" >/dev/null 2>&1 || true
    docker rmi "$BILD:lokal" "$BILD:bewiesen" "$BILD:neu" "$BILD:vorher" >/dev/null 2>&1 || true
    rm -f "$ZIEL/compose.yaml.bewiesen" "$ZIEL/.env.bewiesen"
    if [ -e "$BEFEHL" ] && grep -q "$NAME" "$BEFEHL" 2>/dev/null; then
        rm -f "$BEFEHL"
    fi
    if [ -e "$MANPAGE" ] && grep -q "$NAME" "$MANPAGE" 2>/dev/null; then
        rm -f "$MANPAGE"
    fi
    echo "Der Tresor-Server ist entfernt. Deinen Tresor haben wir nicht gelöscht: Er liegt weiter verschlüsselt in $ZIEL/daten, lesbar nur für root. Brauchst du ihn nicht mehr, lösch den Ordner selbst."
}

start() {
    case "${1:-}" in
    entfernen) entfernen ;;
    *) einrichten "$@" ;;
    esac
}

start "$@"
exit
}
