---
title: "Sikkerhed: Lås Borger-konto ved ukendt USB-enhed (med godkendelsesliste)"
parent: "Sikkerhed"
source: scripts/usb_lockdown.sh
parameters:
  - name: "Aktivér?"
    type: "boolean"
    default: null
    mandatory: false
  - name: "Admin-bruger (tom = superuser)"
    type: "string"
    default: null
    mandatory: false
  - name: "Navn på genvejen (tom = Godkendte USB-enheder)"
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
Dette script låser Borger-kontoen, når der tilsluttes en USB-enhed, der ikke står på listen over godkendte enheder. Listen fyldes ved installationen med det udstyr, der sidder i maskinen, og vedligeholdes fra et ikon på administratorens skrivebord.

Scriptet erstatter OS2borgerPC's "Bloker for login ved USB-event" (`lockdown_usb.sh`). Kør dette script i stedet for originalen, ikke sammen med den.

Der modtages 4 parametre:

  1. Aktivér: Sæt hak for at aktivere USB-beskyttelsen. Uden hak fjernes den igen.
  2. Admin-bruger: Brugeren hvis skrivebord får genvejen til listen over godkendte enheder. Tom betyder `superuser`.
  3. Navn på genvejen: Tom betyder "Godkendte USB-enheder".
  4. Ikon: Valgfrit. Helst SVG, men PNG og JPG virker også.

Et eksempelikon kan findes i `script_icons/usb_lockdown/`.

Når Borger-kontoen er låst, kan den låses op med "Genvej til at låse Borger-konto op".

Scriptet er ikke designet til kiosk-maskiner.
