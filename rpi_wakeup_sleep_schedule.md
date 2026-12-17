---
title: "RPi4 skærm tænd/sluk schedule"
parent: "System"
source: "scripts/rpi_wakeup_sleep_schedule.sh"
parameters:
  - name: "Hverdag - Vågn op"
    type: "time"
    default: null
    mandatory: true
  - name: "Hverdag - Sov"
    type: "time"
    default: null
    mandatory: true
  - name: "Weekend - Vågn op"
    type: "time"
    default: null
    mandatory: true
  - name: "Weekend - Sov"
    type: "time"
    default: null
    mandatory: true
compatibility:
  - "22.04"
  - "Kiosk"
---

## Beskrivelse
Raspberry Pi 4 har ikke ikke en Real time clock (RTC). Af den grund kan Tænd/Sluk tidsplan ikke anvendes.

Dette script bruger kommandoen vcgencmd til at afbryde/genoptage HDMI-signalet. De fleste skærme går automatisk i sleep-mode når HDMI-signalet forsvinder og tænder når det kommer tilbage.