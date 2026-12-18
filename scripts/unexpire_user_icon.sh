#! /usr/bin/env sh

# SYNOPSIS
#    unexpire_user_icon.sh [ACTIVATE] [ADMIN_USER] [SHORTCUT_NAME] [ICON]
#
# DESCRIPTION
#    Lægger et skrivebordsikon hos admin-brugeren, der låser borgerbrugeren
#    "user" op igen, efter at kontoen er sat til udløbet.
#
#    Inputparametre:
#    1: ACTIVATE       Aktivér. Alt andet end True fjerner genvejen igen.
#    2: ADMIN_USER     Admin-bruger. Tom betyder superuser.
#    3: SHORTCUT_NAME  Navn på genvejen. Tomt betyder "Lås borgerbruger op".
#    4: ICON           Ikon. Helst SVG, men PNG og JPG virker også.
#
# Author: lsp@billund.dk

set -x

if get_os2borgerpc_config os2_product | grep --quiet kiosk; then
  echo "Dette script er ikke designet til at blive anvendt på en kiosk-maskine."
  exit 1
fi

ACTIVATE=$1
ADMIN_USER="${2:-superuser}"
SHORTCUT_NAME="${3:-Lås borgerbruger op}"
ICON_UPLOAD="$4"

CITIZEN_USER="user"
WORKER=/usr/local/bin/os2borgerpc-unexpire-user
LAUNCHER=/usr/local/bin/os2borgerpc-unexpire-user-gui
DESKTOP_FILE_NAME=os2borgerpc-unexpire-user.desktop
SUDOERS_FILE=/etc/sudoers.d/os2borgerpc-unexpire-user

if ! id "$ADMIN_USER" > /dev/null 2>&1; then
  echo "Brugeren $ADMIN_USER findes ikke på maskinen."
  exit 1
fi

#----------------------------------------------------------------
# 1. Skrivebordsmappen
#    Navnet følger sproget og slås op hos brugeren selv.
#----------------------------------------------------------------
export "$(grep LANG= /etc/default/locale | tr --delete '"')"
runuser --user "$ADMIN_USER" xdg-user-dirs-update
DESKTOP_DIR=$(runuser --user "$ADMIN_USER" xdg-user-dir DESKTOP)
DESKTOP_FILE="$DESKTOP_DIR/$DESKTOP_FILE_NAME"

#----------------------------------------------------------------
# 2. Oprydning
#    Alt fjernes først, så scriptet kan køres igen uden at efterlade dubletter.
#----------------------------------------------------------------
rm --force "$WORKER" "$LAUNCHER" "$DESKTOP_FILE" "$SUDOERS_FILE" \
  /usr/share/applications/"$DESKTOP_FILE_NAME"

if [ "$ACTIVATE" != 'True' ]; then
  echo "Skrivebordsikonet, oplåsningsprogrammet og sudoers-reglen er fjernet."
  exit 0
fi

#----------------------------------------------------------------
# 3. Ikon
#    Uden et uploadet ikon bruges temaets changes-allow. Et uploadet ikon
#    flyttes derhen, hvor skrivebordet leder efter det, og med fuld sti,
#    så JPG også virker.
#----------------------------------------------------------------
if [ -z "$ICON_UPLOAD" ]; then
  ICON="changes-allow"
else
  if ! echo "$ICON_UPLOAD" | grep --quiet '.png\|.svg\|.jpg\|.jpeg'; then
    printf "Error: Only .svg, .png, .jpg and .jpeg are supported as icon-formats."
    exit 1
  else
    ICON_BASE_PATH=/usr/local/share/icons
    ICON_NAME="$(basename "$ICON_UPLOAD")"
    mkdir --parents "$ICON_BASE_PATH"
    cp "$ICON_UPLOAD" "$ICON_BASE_PATH"
    ICON=$ICON_BASE_PATH/$ICON_NAME

    update-icon-caches "$ICON_BASE_PATH"
  fi
fi

#----------------------------------------------------------------
# 4. Oplåsningsprogrammet
#    Svarer til adminsystemets unexpire_user.sh, men kan køres lokalt i stedet
#    for at afvente næste kørsel fra serveren. Filen ejes af root og kan ikke
#    skrives af andre - ellers ville sudo-reglen svare til fuld root uden kode.
#----------------------------------------------------------------
cat > "$WORKER" << EOF
#! /usr/bin/env sh

# Genereret af OS2borgerPC-scriptet unexpire_user_icon.sh.
# Rediger ikke denne fil manuelt - kør scriptet igen i stedet.

if [ "\$(id --user)" -ne 0 ]; then
  echo "Dette program skal køres som root."
  exit 1
fi

EXPIRED=\$(chage --list $CITIZEN_USER | grep 1970)

usermod --expiredate '' $CITIZEN_USER

if [ -n "\$EXPIRED" ]; then
  /usr/share/os2borgerpc/bin/user-cleanup.bash
  echo "Borgerbrugeren var låst og er nu låst op."
else
  echo "Borgerbrugeren var ikke låst. Der er ikke ændret noget."
fi
EOF

chown root:root "$WORKER"
chmod 0755 "$WORKER"

#----------------------------------------------------------------
# 5. Sudo-reglen
#    Gælder præcis denne ene kommando, ikke sudo i øvrigt. En syntaksfejl her
#    ville sætte sudo ud af drift på hele maskinen, så filen valideres.
#----------------------------------------------------------------
cat > "$SUDOERS_FILE" << EOF
# Genereret af OS2borgerPC-scriptet unexpire_user_icon.sh.
# Rediger ikke denne fil manuelt - kør scriptet igen i stedet.
$ADMIN_USER ALL=(root) NOPASSWD: $WORKER
EOF

chown root:root "$SUDOERS_FILE"
chmod 0440 "$SUDOERS_FILE"

if ! visudo --check --quiet --file="$SUDOERS_FILE"; then
  rm --force "$SUDOERS_FILE"
  echo "Fejl: Den genererede sudoers-regel var ugyldig og er fjernet igen."
  echo "Genvejen ville alligevel ikke virke uden adgangskode. Kontakt den der vedligeholder scriptet."
  exit 1
fi

#----------------------------------------------------------------
# 6. Mellemlaget
#    Kalder oplåsningen med sudo og holder terminalvinduet åbent bagefter.
#----------------------------------------------------------------
cat > "$LAUNCHER" << EOF
#! /usr/bin/env sh

# Genereret af OS2borgerPC-scriptet unexpire_user_icon.sh.
# Rediger ikke denne fil manuelt - kør scriptet igen i stedet.

echo "Låser borgerbrugeren op. Et øjeblik."
echo

sudo $WORKER

printf '\nTryk Enter for at lukke vinduet. '
read -r IGNORED
EOF

chown root:root "$LAUNCHER"
chmod 0755 "$LAUNCHER"

#----------------------------------------------------------------
# 7. Selve genvejen
#    Terminal=true er bevidst, så admin kan se resultatet.
#----------------------------------------------------------------
mkdir --parents "$DESKTOP_DIR"
cat > "$DESKTOP_FILE" << EOF
[Desktop Entry]
Version=1.0
Type=Application
Name=$SHORTCUT_NAME
Comment=Fjerner udløb på kontoen "$CITIZEN_USER", så borgeren kan logge ind igen
Icon=$ICON
Exec=$LAUNCHER
Terminal=true
Categories=System;
EOF

chown "$ADMIN_USER":"$ADMIN_USER" "$DESKTOP_FILE"
chmod 0755 "$DESKTOP_FILE"

#----------------------------------------------------------------
# 8. Marker genvejen som betroet
#    GNOME viser ellers genvejen som en tekstfil med en advarsel. Flaget gemmes
#    pr. bruger i gvfs-metadata, og skrivningen kan fejle tavst, så resultatet
#    kontrolleres bagefter og den anden metode prøves. Genvejen lægges også i
#    programmenuen, hvor den altid er betroet.
#----------------------------------------------------------------
ADMIN_UID=$(id --user "$ADMIN_USER")
ADMIN_RUNTIME_DIR=/run/user/$ADMIN_UID
ADMIN_BUS=$ADMIN_RUNTIME_DIR/bus

trust_is_set() {
  for ATTRIBUTE in metadata::trusted metadata::nautilus-trusted; do
    if runuser --user "$ADMIN_USER" -- env XDG_RUNTIME_DIR="$ADMIN_RUNTIME_DIR" \
      gio info --attributes="$ATTRIBUTE" "$DESKTOP_FILE" 2> /dev/null \
      | grep --quiet "$ATTRIBUTE: true"; then
      return 0
    fi
  done
  return 1
}

set_trust_via_session() {
  [ -S "$ADMIN_BUS" ] || return 1
  for ATTRIBUTE in metadata::trusted metadata::nautilus-trusted; do
    runuser --user "$ADMIN_USER" -- env XDG_RUNTIME_DIR="$ADMIN_RUNTIME_DIR" \
      DBUS_SESSION_BUS_ADDRESS="unix:path=$ADMIN_BUS" \
      gio set -t string "$DESKTOP_FILE" "$ATTRIBUTE" true 2> /dev/null
  done
}

set_trust_directly() {
  for ATTRIBUTE in metadata::trusted metadata::nautilus-trusted; do
    runuser --user "$ADMIN_USER" -- env XDG_RUNTIME_DIR="$ADMIN_RUNTIME_DIR" \
      DBUS_SESSION_BUS_ADDRESS= \
      gio set -t string "$DESKTOP_FILE" "$ATTRIBUTE" true 2> /dev/null
  done
}

set_trust_via_session
trust_is_set || set_trust_directly

if trust_is_set; then
  echo "Genvejen er markeret som betroet."
else
  echo "Advarsel: Genvejen kunne ikke markeres som betroet på denne maskine."
  echo "Højreklik på ikonet og vælg \"Tillad opstart\" en enkelt gang, eller brug"
  echo "genvejen i programmenuen, som altid er betroet."
fi

cp "$DESKTOP_FILE" /usr/share/applications/"$DESKTOP_FILE_NAME"
chown root:root /usr/share/applications/"$DESKTOP_FILE_NAME"
chmod 0644 /usr/share/applications/"$DESKTOP_FILE_NAME"
update-desktop-database /usr/share/applications 2> /dev/null

echo "Skrivebordsikonet \"$SHORTCUT_NAME\" er lagt på skrivebordet hos $ADMIN_USER."
echo "Er brugeren logget ind lige nu, skal der logges ud og ind igen, før ikonet dukker op."
