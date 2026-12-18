---
title: "System: Vis fremdriftsboks når jobs kører"
parent: "System"
source: scripts/job_progress_popup.sh
parameters:
  - name: "Aktivér?"
    type: "boolean"
    default: null
    mandatory: false
  - name: "Admin-bruger (tom = superuser)"
    type: "string"
    default: null
    mandatory: false
  - name: "Overskrift (tom = Kører opsætning)"
    type: "string"
    default: null
    mandatory: false
  - name: "Vis bekræftelse efter installation"
    type: "boolean"
    default: null
    mandatory: false
compatibility:
  - "22.04"
  - "BorgerPC"
---

## Beskrivelse
Dette script viser en lille fremdriftsboks nederst til højre på skærmen, når OS2borgerPC-klienten kører jobs fra admin-sitet. Boksen dukker op af sig selv, når der kommer jobs, og lukker selv kort efter det sidste.

Der modtages 4 parametre:

  1. Aktivér: Sæt hak for at installere fremdriftsboksen. Uden hak afinstalleres den igen.
  2. Admin-bruger: Brugeren boksen vises hos. Tom betyder `superuser`.
  3. Overskrift: Overskriften i boksen. Tom betyder "Kører opsætning".
  4. Vis bekræftelse: Sæt hak for at vise boksen kort efter installationen som bekræftelse.

Scriptet er ikke designet til kiosk-maskiner.
