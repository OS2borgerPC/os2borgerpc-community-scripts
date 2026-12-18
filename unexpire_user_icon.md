---
title: "Sikkerhed: Genvej til at låse Borger-konto op (med valgfrit ikon)"
parent: "Sikkerhed"
source: scripts/unexpire_user_icon.sh
parameters:
  - name: "Aktivér?"
    type: "boolean"
    default: null
    mandatory: false
  - name: "Admin-bruger (tom = superuser)"
    type: "string"
    default: null
    mandatory: false
  - name: "Navn på genvejen (tom = Lås borgerbruger op)"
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
Dette script lægger et skrivebordsikon hos admin-brugeren, der låser borgerbrugeren "user" op igen, efter at kontoen er sat til udløbet, fx af USB-overvågningen.

Scriptet minder om "Genvej til at låse Borger-konto op fra superusers skrivebord", men kan bruges med en anden admin-bruger, et selvvalgt navn og et selvvalgt ikon.

Der modtages 4 parametre:

  1. Aktivér: Sæt hak for at oprette genvejen. Uden hak fjernes genvejen, oplåsningsprogrammet og sudoers-reglen igen.
  2. Admin-bruger: Tom betyder `superuser`.
  3. Navn på genvejen: Tom betyder "Lås borgerbruger op".
  4. Ikon: Valgfrit. Helst SVG, men PNG og JPG virker også. Uden ikon bruges systemikonet `changes-allow`.

Et eksempelikon kan findes i `script_icons/unexpire_user_icon/`.

Scriptet er ikke designet til kiosk-maskiner.
