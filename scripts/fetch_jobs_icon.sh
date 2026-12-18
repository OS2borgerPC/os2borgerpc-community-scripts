#! /usr/bin/env sh

# SYNOPSIS
#    fetch_jobs_icon.sh [ENFORCE] [ADMIN_USER] [SHORTCUT_NAME] [ICON]
#
# DESCRIPTION
#    Lægger en genvej på administratorens skrivebord, der henter og kører
#    ventende jobs fra admin-sitet med det samme, i stedet for at vente på den
#    planlagte kontrol hvert femte minut.
#
#    Inputparametre:
#    1: ENFORCE        Aktivér. Tomt fjerner genvejen igen.
#    2: ADMIN_USER     Admin-bruger. Tom betyder superuser.
#    3: SHORTCUT_NAME  Navn på genvejen. Tomt betyder "Hent nye jobs".
#    4: ICON           Ikon. Helst SVG, men PNG og JPG virker også.
#
# Author: lsp@billund.dk

set -x

if get_os2borgerpc_config os2_product | grep --quiet kiosk; then
    echo "Dette script er ikke designet til at blive anvendt på en kiosk-maskine."
    exit 1
fi

ENFORCE=$1
ADMIN_USER=${2:-superuser}
SHORTCUT_NAME=${3:-Hent nye jobs}
ICON_UPLOAD=$4

JOBMANAGER=/usr/local/bin/jobmanager
WRAPPER=/usr/local/bin/os2borgerpc-fetch-jobs
SUDOERS=/etc/sudoers.d/os2borgerpc-fetch-jobs
DESKTOP_FILE_NAME=os2borgerpc-fetch-jobs.desktop
ICON_BASE_PATH=/usr/local/share/icons

TRUST_HELPER=/usr/local/bin/os2borgerpc-trust-desktop-icons

ADMIN_HOME=$(getent passwd "$ADMIN_USER" | cut --delimiter=: --fields=6)
if [ -z "$ADMIN_HOME" ]; then
    echo "FEJL: brugeren '$ADMIN_USER' findes ikke."
    exit 1
fi

#----------------------------------------------------------------
# 1. Skrivebordsmappen
#    Navnet følger sproget og slås op hos brugeren selv.
#----------------------------------------------------------------
runuser --user "$ADMIN_USER" xdg-user-dirs-update 2>/dev/null
DESKTOP_DIR=$(runuser --user "$ADMIN_USER" xdg-user-dir DESKTOP 2>/dev/null)
[ -n "$DESKTOP_DIR" ] || DESKTOP_DIR="$ADMIN_HOME/Skrivebord"
DESKTOP_FILE="$DESKTOP_DIR/$DESKTOP_FILE_NAME"

AUTOSTART_DIR="$ADMIN_HOME/.config/autostart"
AUTOSTART_FILE="$AUTOSTART_DIR/os2borgerpc-trust-icons.desktop"

#----------------------------------------------------------------
# 2. Oprydning
#    Tillidshjælperen deles med vores øvrige genveje og bliver liggende.
#----------------------------------------------------------------
uninstall() {
    rm --force "$WRAPPER" "$SUDOERS" "$DESKTOP_FILE" \
        /usr/share/applications/"$DESKTOP_FILE_NAME"
    update-desktop-database /usr/share/applications 2>/dev/null
    echo "Genvejen er fjernet."
}

case "$ENFORCE" in
    True|true|1|yes|Yes) : ;;
    *) uninstall; exit 0 ;;
esac

if [ ! -x "$JOBMANAGER" ]; then
    echo "FEJL: $JOBMANAGER findes ikke. Er klienten installeret?"
    exit 1
fi

#----------------------------------------------------------------
# 3. Ikon
#    Uden et uploadet ikon bruges temaets view-refresh.
#----------------------------------------------------------------
if [ -z "$ICON_UPLOAD" ]; then
    ICON="view-refresh"
else
    if ! echo "$ICON_UPLOAD" | grep --quiet '.png\|.svg\|.jpg\|.jpeg'; then
        printf "Error: Only .svg, .png, .jpg and .jpeg are supported as icon-formats."
        exit 1
    else
        ICON_NAME="$(basename "$ICON_UPLOAD")"
        mkdir --parents "$ICON_BASE_PATH"
        cp "$ICON_UPLOAD" "$ICON_BASE_PATH"
        ICON=$ICON_BASE_PATH/$ICON_NAME
        update-icon-caches "$ICON_BASE_PATH"
    fi
fi

#----------------------------------------------------------------
# 4. Sudo-regel: admin må køre jobmanager uden adgangskode
#    Reglen valideres med visudo, før den lægges på plads.
#----------------------------------------------------------------
TMP_SUDOERS=$(mktemp)
printf '%s ALL=(root) NOPASSWD: %s\n' "$ADMIN_USER" "$JOBMANAGER" > "$TMP_SUDOERS"

if visudo --check --quiet --file="$TMP_SUDOERS"; then
    install --mode=0440 --owner=root --group=root "$TMP_SUDOERS" "$SUDOERS"
    rm --force "$TMP_SUDOERS"
else
    rm --force "$TMP_SUDOERS"
    echo "FEJL: sudoers-reglen kunne ikke valideres. Afbryder."
    exit 1
fi

#----------------------------------------------------------------
# 5. Selve knappen
#
#    Kalder jobmanager - samme program som cron kalder, blot uden spredningen
#    på 44 sekunder. Klienten låser selv, så to kørsler kan ikke overlappe.
#----------------------------------------------------------------
cat > "$WRAPPER" <<'WRAPEOF'
#! /usr/bin/env sh

# Genereret af OS2borgerPC-scriptet fetch_jobs_icon.sh.
# Rediger ikke denne fil manuelt - kør scriptet igen i stedet.

JOBMANAGER=/usr/local/bin/jobmanager
TAG=os2borgerpc-fetch-jobs

say() {
    notify-send --app-name="OS2borgerPC" --hint="string:x-canonical-private-synchronous:$TAG" \
        "$1" "$2" 2>/dev/null
}

say "Henter nye jobs" "Kontakter admin-sitet …"

OUTPUT=$(sudo --non-interactive "$JOBMANAGER" 2>&1)
STATUS=$?

if [ "$STATUS" -ne 0 ]; then
    say "Kunne ikke hente jobs" "Kørslen fejlede. Se joblog på admin-sitet."
    exit "$STATUS"
fi

if echo "$OUTPUT" | grep --quiet "Couldn't get lock"; then
    say "Allerede i gang" "Den planlagte kontrol kører lige nu. Prøv igen om lidt."
    exit 0
fi

say "Jobs hentet" "Eventuelle nye jobs er kørt."
WRAPEOF

chown root:root "$WRAPPER"
chmod 0755 "$WRAPPER"

#----------------------------------------------------------------
# 6. Genvejen på skrivebordet
#    Lægges hos admin-brugeren, ikke hos borgeren.
#----------------------------------------------------------------
mkdir --parents "$DESKTOP_DIR"
cat > "$DESKTOP_FILE" <<DESKTOPEOF
[Desktop Entry]
Version=1.0
Type=Application
Name=$SHORTCUT_NAME
Comment=Hent og kør ventende jobs fra admin-sitet med det samme
Icon=$ICON
Exec=$WRAPPER
Terminal=false
Categories=System;
DESKTOPEOF

chown "$ADMIN_USER":"$ADMIN_USER" "$DESKTOP_FILE"
chmod 0755 "$DESKTOP_FILE"

#----------------------------------------------------------------
# 7. Marker genvejen som betroet ved login
#----------------------------------------------------------------
cat > "$TRUST_HELPER" <<'TRUSTEOF'
#! /usr/bin/env sh

# Genereret af et OS2borgerPC-adminscript. Flere scripts skriver den ens.
# Rediger ikke denne fil manuelt - kør scriptet igen i stedet.

DESKTOP_DIR=$(xdg-user-dir DESKTOP 2> /dev/null)
[ -n "$DESKTOP_DIR" ] || DESKTOP_DIR="$HOME/Skrivebord"

for FILE in "$DESKTOP_DIR"/os2borgerpc-*.desktop; do
  [ -f "$FILE" ] || continue
  chmod u+x "$FILE" 2> /dev/null
  gio set -t string "$FILE" metadata::trusted true 2> /dev/null
  gio set -t string "$FILE" metadata::nautilus-trusted true 2> /dev/null
done
TRUSTEOF

chown root:root "$TRUST_HELPER"
chmod 0755 "$TRUST_HELPER"

mkdir --parents "$AUTOSTART_DIR"
cat > "$AUTOSTART_FILE" <<AUTOEOF
[Desktop Entry]
Type=Application
Name=OS2borgerPC - marker genveje som betroede
Exec=$TRUST_HELPER
NoDisplay=true
X-GNOME-Autostart-enabled=true
X-GNOME-Autostart-Delay=5
AUTOEOF

chown --recursive "$ADMIN_USER":"$ADMIN_USER" "$AUTOSTART_DIR"
chmod 0644 "$AUTOSTART_FILE"

ADMIN_BUS=/run/user/$(id --user "$ADMIN_USER")/bus
if [ -S "$ADMIN_BUS" ]; then
    runuser --user "$ADMIN_USER" -- env DBUS_SESSION_BUS_ADDRESS="unix:path=$ADMIN_BUS" \
        "$TRUST_HELPER" 2>/dev/null
    echo "Genvejen er markeret som betroet i den kørende session."
else
    echo "Genvejen markeres som betroet, næste gang $ADMIN_USER logger ind."
fi

#----------------------------------------------------------------
# 8. Genvejen i programmenuen
#    En vej uden om skrivebordet, hvis markeringen ikke slår igennem.
#----------------------------------------------------------------
cp "$DESKTOP_FILE" /usr/share/applications/"$DESKTOP_FILE_NAME"
chown root:root /usr/share/applications/"$DESKTOP_FILE_NAME"
chmod 0644 /usr/share/applications/"$DESKTOP_FILE_NAME"
update-desktop-database /usr/share/applications 2>/dev/null

echo "Genvejen \"$SHORTCUT_NAME\" ligger på skrivebordet hos $ADMIN_USER."
