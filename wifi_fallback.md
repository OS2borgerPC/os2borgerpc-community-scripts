---
title: "System: Wifi som reserve når kablet net ikke er tilsluttet"
parent: "System"
source: scripts/wifi_fallback.sh
parameters:
  - name: "SSID (tom = slå fra)"
    type: "string"
    default: null
    mandatory: false
  - name: "Adgangskode (tom = åbent netværk)"
    type: "password"
    default: null
    mandatory: false
compatibility:
  - "22.04"
  - "BorgerPC"
  - "Kiosk"
---

## Beskrivelse
Dette script forbinder maskinen til et trådløst netværk, når der ikke er en aktiv kablet forbindelse. Kabel foretrækkes altid, når det er tilsluttet.

Der modtages 2 parametre:

  1. SSID: Navn på det trådløse netværk. Tomt slår funktionen fra igen.
  2. Adgangskode: Tom betyder et åbent netværk.

Maskinen skal have NetworkManager og et trådløst netkort. Scriptet kan også bruges på kiosk-maskiner.
