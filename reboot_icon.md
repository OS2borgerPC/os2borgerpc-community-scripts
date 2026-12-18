---
title: "System: Genvej til genstart på Borgers skrivebord"
parent: "System"
source: scripts/reboot_icon.sh
parameters:
  - name: "Aktivér?"
    type: "boolean"
    default: null
    mandatory: false
  - name: "Navn på genvejen"
    type: "string"
    default: null
    mandatory: false
  - name: "Spørg før genstart?"
    type: "boolean"
    default: null
    mandatory: false
  - name: "Ikon (valgfri)"
    type: "file"
    default: null
    mandatory: false
compatibility:
  - "22.04"
  - "BorgerPC"
---

## Beskrivelse
Dette script lægger en genvej på Borgers skrivebord, der genstarter maskinen. Genstarten afvises, hvis en anden bruger også er logget ind.

Der modtages 4 parametre:

  1. Aktivér: Sæt hak for at oprette genvejen. Uden hak fjernes genvejen igen.
  2. Navn på genvejen: Navnet på genvejen på skrivebordet.
  3. Spørg før genstart: Sæt hak for at få en bekræftelse. Uden hak genstarter maskinen med det samme.
  4. Ikon: Valgfrit. Helst SVG, men PNG og JPG virker også. Uden ikon bruges systemikonet `system-reboot`.

Et eksempelikon kan findes i `script_icons/reboot_icon/`.

Der gives ingen tilladelser væk til Borger, så Borger ikke får vist "Sluk" i topmenuen.

Scriptet er ikke designet til kiosk-maskiner.
