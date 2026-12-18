#! /usr/bin/env sh

# SYNOPSIS
#    wifi_fallback.sh [SSID] [PSK]
#
# DESCRIPTION
#    Forbinder maskinen til et trådløst netværk, når der ikke er en aktiv
#    kablet forbindelse. Kabel foretrækkes altid, når det er tilsluttet.
#
#    Inputparametre:
#    1: SSID  Navn på det trådløse netværk. Tomt slår funktionen fra igen.
#    2: PSK   Adgangskode. Tom betyder et åbent netværk.
#
# Author: lsp@billund.dk

set -x

SSID="$1"
PSK="$2"

CONNECTION="os2borgerpc-wifi-fallback"
DISPATCHER_FILE="/etc/NetworkManager/dispatcher.d/90-$CONNECTION"

if ! command -v nmcli > /dev/null; then
  echo "NetworkManager (nmcli) blev ikke fundet. Scriptet kan ikke køre på denne maskine."
  exit 1
fi

#----------------------------------------------------------------
# 1. Oprydning
#    Profil og dispatcher-script fjernes, så scriptet kan køres igen med nye
#    værdier. Ingen kiosk-vagt med vilje: en kioskmaskine skal også på nettet.
#----------------------------------------------------------------
remove_configuration() {
  if nmcli --terse --fields NAME connection show | grep --quiet --line-regexp "$CONNECTION"; then
    nmcli connection delete "$CONNECTION"
  fi
  rm --force "$DISPATCHER_FILE"
}

remove_configuration

if [ -z "$SSID" ]; then
  echo "Intet SSID angivet. Automatisk wifi-forbindelse er slået fra."
  exit 0
fi

WIFI_DEVICE=$(nmcli --terse --fields DEVICE,TYPE device | grep ":wifi$" | cut --delimiter=: --fields=1 | head --lines=1)
if [ -z "$WIFI_DEVICE" ]; then
  echo "Der blev ikke fundet et trådløst netkort på maskinen."
  exit 1
fi

nmcli radio wifi on

#----------------------------------------------------------------
# 2. Profilen
#    autoconnect er slået til, så en maskine der booter helt uden kabel også
#    kommer på nettet. Prioriteten er lavest mulig, så kabel altid vinder.
#----------------------------------------------------------------
nmcli connection add type wifi \
  con-name "$CONNECTION" \
  ifname "$WIFI_DEVICE" \
  ssid "$SSID" \
  autoconnect yes

nmcli connection modify "$CONNECTION" connection.autoconnect-priority -999

if [ -n "$PSK" ]; then
  set +x
  nmcli connection modify "$CONNECTION" \
    wifi-sec.key-mgmt wpa-psk \
    wifi-sec.psk "$PSK"
  set -x
else
  nmcli connection modify "$CONNECTION" wifi-sec.key-mgmt ""
fi

#----------------------------------------------------------------
# 3. Dispatcher-scriptet
#    Tænder for profilen når kablet forsvinder, og slukker igen når det
#    sættes i. Køres én gang med det samme, så maskinen ikke venter på
#    næste netværkshændelse.
#----------------------------------------------------------------
cat > "$DISPATCHER_FILE" << EOF
#! /usr/bin/env sh

# Genereret af OS2borgerPC-scriptet wifi_fallback.sh.
# Rediger ikke denne fil manuelt - kør scriptet igen i stedet.

ACTION="\$2"
CONNECTION="$CONNECTION"

ethernet_is_up() {
  nmcli --terse --fields TYPE,STATE device | grep --quiet --line-regexp "ethernet:connected"
}

connection_is_up() {
  nmcli --terse --fields NAME connection show --active | grep --quiet --line-regexp "\$CONNECTION"
}

case "\$ACTION" in
  up | down | connectivity-change) ;;
  *) exit 0 ;;
esac

if ethernet_is_up; then
  if connection_is_up; then
    nmcli --wait 0 connection down "\$CONNECTION"
  fi
else
  if ! connection_is_up; then
    nmcli --wait 0 connection up "\$CONNECTION"
  fi
fi
EOF

chown root:root "$DISPATCHER_FILE"
chmod 0755 "$DISPATCHER_FILE"

systemctl enable --now NetworkManager-dispatcher.service

sh "$DISPATCHER_FILE" "" up

echo "Automatisk wifi-forbindelse er sat op mod netværket \"$SSID\"."
echo "Maskinen bruger kabel når det er tilsluttet, og skifter selv til wifi når kablet fjernes."
