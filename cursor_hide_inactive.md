---
title: "System - Skjul musemarkør ved muse-inaktivitet"
parent: "System"
source: scripts/cursor_hide_inactive.sh
parameters:
  - name: "Aktiver?"
    type: "boolean"
    default: null
    mandatory: false
compatibility: 
  - "22.04"
  - "Kiosk"
---

## Beskrivelse
Skjuler musemarkøren når den ikke bevæger sig.

Specifikt for Kiosk:
  Dette script forudsætter at følgendes scripts allerede er kørt:
  - Chromium Autostart
    
Bemærk at dette script skal køres igen,
hvis Chromium Autostart bliver kørt senere.

Dette script er blevet testet og virker på Ubuntu 22.04.
