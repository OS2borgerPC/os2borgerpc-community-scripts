---
title: "Firefox: Installer som deb-pakke og lås ned"
parent: "Browser"
source: scripts/firefox_install_deb.sh
parameters:
  - name: "Installer?"
    type: "boolean"
    default: null
    mandatory: false
  - name: "Startside(r)"
    type: "string"
    default: https://borger.dk
    mandatory: false
compatibility:
  - "22.04"
  - "BorgerPC"
---

## Beskrivelse
Dette script installerer Firefox som deb-pakke fra Mozillas eget APT-arkiv, fjerner snap-udgaven, låser browseren ned med politikker og sætter den som standardbrowser for maskinen og for Borger.

Der modtages 2 parametre:

  1. Installer: Sæt hak for at installere. Uden hak afinstalleres Firefox igen.
  2. Startside(r): Flere adskilles med komma. Den første bliver forsiden, resten åbnes som faner ved opstart. Tom betyder `https://borger.dk`.

Scriptet er ikke designet til kiosk-maskiner.
