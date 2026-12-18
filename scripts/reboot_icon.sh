#! /usr/bin/env sh

# SYNOPSIS
#    reboot_icon.sh [ACTIVATE] [SHORTCUT_NAME] [PROMPT] [ICON]
#
# DESCRIPTION
#    Lægger en genvej på borgerens skrivebord, der genstarter maskinen.
#    Genstarten afvises, hvis en anden bruger også er logget ind.
#
#    Inputparametre:
#    1: ACTIVATE       Aktivér. Alt andet end True fjerner genvejen igen.
#    2: SHORTCUT_NAME  Navn på genvejen på skrivebordet.
#    3: PROMPT         Spørg før genstart. Tomt genstarter med det samme.
#    4: ICON           Ikon. Helst SVG, men PNG og JPG virker også.
#
# Author: lsp@billund.dk

set -x

if get_os2borgerpc_config os2_product | grep --quiet kiosk; then
  echo "Dette script er ikke designet til at blive anvendt på en kiosk-maskine."
  exit 1
fi

ACTIVATE=$1
SHORTCUT_NAME="$2"
PROMPT=$3
ICON_UPLOAD="$4"

CITIZEN_USER=user

POLKIT_FILE=/etc/polkit-1/localauthority/90-mandatory.d/50-os2borgerpc-allow-reboot.pkla

WORKER=/usr/local/bin/os2borgerpc-reboot
SHORTCUT=/usr/local/bin/os2borgerpc-reboot-shortcut
SUDOERS=/etc/sudoers.d/os2borgerpc-reboot

#----------------------------------------------------------------
# 1. Skrivebordsmappen
#    Navnet følger sproget og slås op hos brugeren selv.
#----------------------------------------------------------------
export "$(grep LANG= /etc/default/locale | tr --delete '"')"
runuser --user "$CITIZEN_USER" xdg-user-dirs-update
DESKTOP=$(basename "$(runuser --user "$CITIZEN_USER" xdg-user-dir DESKTOP)")

DESKTOP_FILE=/home/.skjult/"$DESKTOP"/reboot.desktop

#----------------------------------------------------------------
# 2. Oprydning
#    En tidligere udgave gav borgeren polkit-lov til at genstarte, og så viste
#    GNOME hele strømafsnittet i topmenuen igen - med "Sluk" ved siden af. Den
#    regel fjernes ved enhver kørsel. Nu gives ingen tilladelser væk.
#----------------------------------------------------------------
rm --force "$DESKTOP_FILE" "$POLKIT_FILE" "$WORKER" "$SHORTCUT" "$SUDOERS"

if [ "$ACTIVATE" = 'True' ]; then

  mkdir --parents "$(dirname "$DESKTOP_FILE")"

  #----------------------------------------------------------------
  # 3. Ikon
  #    Uden et uploadet ikon bruges temaets system-reboot.
  #----------------------------------------------------------------
  if [ -z "$ICON_UPLOAD" ]; then
    ICON="system-reboot"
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
  # 4. Bekræftelsesdialog
  #----------------------------------------------------------------
  ASK=no
  if [ "$PROMPT" = "True" ]; then
    if ! command -v zenity > /dev/null 2>&1; then
      DEBIAN_FRONTEND=noninteractive apt-get install --assume-yes zenity \
        || { apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install --assume-yes zenity ; }
    fi

    if command -v zenity > /dev/null 2>&1; then
      ASK=yes
    else
      echo "ADVARSEL: zenity kunne ikke installeres."
      echo "Genvejen genstarter derfor uden at spørge først."
    fi
  fi

  #----------------------------------------------------------------
  # 5. Hjælpescriptet, der kører som root
  #    Afviser genstarten, hvis en anden bruger også sidder ved maskinen.
  #----------------------------------------------------------------
  cat << 'WORKEREOF' > "$WORKER"
#! /usr/bin/env sh

# Genereret af OS2borgerPC-scriptet reboot_icon.sh.
# Rediger ikke denne fil manuelt - kør scriptet igen i stedet.

CITIZEN_USER=user
GREETERS="gdm gdm3 Debian-gdm lightdm sddm"

OTHERS=""
for SESSION in $(loginctl list-sessions --no-legend 2> /dev/null | awk '{print $1}'); do
  NAME=$(loginctl show-session "$SESSION" --property=Name --value 2> /dev/null)
  [ -n "$NAME" ] || continue
  [ "$NAME" = "$CITIZEN_USER" ] && continue
  case " $GREETERS " in
    *" $NAME "*) continue ;;
  esac
  OTHERS="$OTHERS $NAME"
done

if [ -n "$OTHERS" ]; then
  echo "En anden bruger er logget ind:$OTHERS"
  echo "Genstarten er afvist, så arbejdet ikke afbrydes."
  exit 1
fi

exec systemctl reboot
WORKEREOF

  chown root:root "$WORKER"
  chmod 0755 "$WORKER"

  #----------------------------------------------------------------
  # 6. Genvejens eget script, der kører som borgeren
  #----------------------------------------------------------------
  cat << 'SHORTCUTEOF' > "$SHORTCUT"
#! /usr/bin/env sh

# Genereret af OS2borgerPC-scriptet reboot_icon.sh.
# Rediger ikke denne fil manuelt - kør scriptet igen i stedet.

WORKER=/usr/local/bin/os2borgerpc-reboot

if [ "$1" = "--prompt" ]; then
  zenity --question \
    --title="Genstart" \
    --text="Vil du genstarte computeren?" \
    --ok-label="Genstart" \
    --cancel-label="Fortryd" || exit 0
fi

OUTPUT=$(sudo --non-interactive "$WORKER" 2>&1)
STATUS=$?

if [ "$STATUS" -ne 0 ]; then
  if command -v zenity > /dev/null 2>&1; then
    zenity --error --title="Kan ikke genstarte" --text="$OUTPUT"
  fi
  exit "$STATUS"
fi
SHORTCUTEOF

  chown root:root "$SHORTCUT"
  chmod 0755 "$SHORTCUT"

  #----------------------------------------------------------------
  # 7. Sudo-regel: borgeren må køre hjælpescriptet uden adgangskode
  #    Reglen valideres med visudo, før den lægges på plads.
  #----------------------------------------------------------------
  TMP_SUDOERS=$(mktemp)
  printf '%s ALL=(root) NOPASSWD: %s\n' "$CITIZEN_USER" "$WORKER" > "$TMP_SUDOERS"

  if visudo --check --quiet --file="$TMP_SUDOERS"; then
    install --mode=0440 --owner=root --group=root "$TMP_SUDOERS" "$SUDOERS"
    rm --force "$TMP_SUDOERS"
  else
    rm --force "$TMP_SUDOERS" "$WORKER" "$SHORTCUT"
    echo "FEJL: sudoers-reglen kunne ikke valideres. Afbryder."
    exit 1
  fi

  #----------------------------------------------------------------
  # 8. Selve genvejen
  #----------------------------------------------------------------
  EXEC="$SHORTCUT"
  if [ "$ASK" = "yes" ]; then
    EXEC="$SHORTCUT --prompt"
  fi

cat << EOF > "$DESKTOP_FILE"
[Desktop Entry]
Version=1.0
Type=Application
Name=$SHORTCUT_NAME
Comment=Genstart computeren
Icon=$ICON
Exec=$EXEC
Terminal=false
EOF

  echo "Genvejen er lagt."
  echo "Borgerbrugeren har ingen polkit-tilladelser fået - topmenuen er uberørt."
  echo "Den gamle tilladelse til at genstarte er fjernet, hvis den lå på maskinen."
else
  echo "Genvejen, hjælpescriptet og sudoers-reglen er fjernet."
  echo "Den gamle polkit-tilladelse er også fjernet, hvis den lå på maskinen."
fi

systemctl restart polkit
