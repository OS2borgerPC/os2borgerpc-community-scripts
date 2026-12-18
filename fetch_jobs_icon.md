---
title: "System: Genvej til at hente nye jobs nu"
parent: "System"
source: scripts/fetch_jobs_icon.sh
parameters:
  - name: "Aktivér?"
    type: "boolean"
    default: null
    mandatory: false
  - name: "Admin-bruger (tom = superuser)"
    type: "string"
    default: null
    mandatory: false
  - name: "Navn på genvejen (tom = Hent nye jobs)"
    type: "string"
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
Dette script lægger en genvej på administratorens skrivebord, der henter og kører ventende jobs fra admin-sitet med det samme, i stedet for at vente på den planlagte kontrol hvert femte minut.

Der modtages 4 parametre:

  1. Aktivér: Sæt hak for at oprette genvejen. Uden hak fjernes genvejen igen.
  2. Admin-bruger: Brugeren hvis skrivebord får genvejen. Tom betyder `superuser`.
  3. Navn på genvejen: Tom betyder "Hent nye jobs".
  4. Ikon: Valgfrit. Helst SVG, men PNG og JPG virker også. Uden ikon bruges systemikonet `view-refresh`.

Et eksempelikon kan findes i `script_icons/fetch_jobs_icon/`.

Scriptet er ikke designet til kiosk-maskiner.
