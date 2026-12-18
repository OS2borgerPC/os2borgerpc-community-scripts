#! /usr/bin/env sh

# SYNOPSIS
#    usb_lockdown.sh [ACTIVATE] [ADMIN_USER] [SHORTCUT_NAME] [ICON]
#
# DESCRIPTION
#    Låser borgerkontoen, når der tilsluttes en USB-enhed, der ikke står på
#    listen over godkendte enheder. Listen fyldes ved installationen med det
#    udstyr, der sidder i maskinen, og vedligeholdes fra et ikon på
#    administratorens skrivebord.
#
#    Erstatter OS2borgerPC's "Bloker for login ved USB-event" (lockdown_usb.sh).
#    Kør denne i stedet for originalen, ikke sammen med den.
#
#    Inputparametre:
#    1: ACTIVATE       Aktivér. Alt andet end True fjerner USB-beskyttelsen.
#    2: ADMIN_USER     Admin-bruger. Tom betyder superuser.
#    3: SHORTCUT_NAME  Navn på genvejen. Tomt betyder "Godkendte USB-enheder".
#    4: ICON           Ikon. Helst SVG, men PNG og JPG virker også.
#
# Author: lsp@billund.dk

set -x

if get_os2borgerpc_config os2_product | grep --quiet kiosk; then
  echo "Dette script er ikke designet til at blive anvendt på en kiosk-maskine."
  exit 1
fi

ACTIVATE=$1
ADMIN_USER="${2:-superuser}"
SHORTCUT_NAME="${3:-Godkendte USB-enheder}"
ICON_UPLOAD="$4"

#----------------------------------------------------------------
# 1. Stier og navne
#    Filnavne og tjenestenavn er med vilje originalens, så der aldrig kan køre
#    to overvågninger samtidig. Listen ligger uden for /etc/os2borgerpc, som er
#    lukket for almindelige brugere - ellers kunne vinduet ikke læse den.
#----------------------------------------------------------------
SERVICE_FILE="/etc/systemd/system/os2borgerpc-usb-monitor.service"
USB_MONITOR="/usr/share/os2borgerpc/lib/usb-monitor.py"
ON_USB_EVENT="/usr/share/os2borgerpc/lib/on-usb-event.sh"
USB_RULES="/etc/udev/rules.d/99-os2borgerpc-usb-event.rules"
PIPE="/var/lib/os2borgerpc/usb-event"

ALLOWLIST="/etc/os2borgerpc-usb-allowlist"
OLD_ALLOWLIST="/etc/os2borgerpc/usb-allowlist"
GUI="/usr/local/bin/os2borgerpc-usb-allowlist"
SAVE_HELPER="/usr/local/bin/os2borgerpc-usb-allowlist-save"
SUDOERS_FILE="/etc/sudoers.d/os2borgerpc-usb-allowlist"
DESKTOP_FILE_NAME="os2borgerpc-usb-allowlist.desktop"

TRUST_HELPER="/usr/local/bin/os2borgerpc-trust-desktop-icons"

if ! id "$ADMIN_USER" > /dev/null 2>&1; then
  echo "Brugeren $ADMIN_USER findes ikke på maskinen."
  exit 1
fi

#----------------------------------------------------------------
# 2. Skrivebordsmappen
#    Navnet følger sproget og slås op hos brugeren selv. LANG er tom i
#    lightdm, så den sættes først fra /etc/default/locale.
#----------------------------------------------------------------
export "$(grep LANG= /etc/default/locale | tr --delete '"')"
runuser --user "$ADMIN_USER" xdg-user-dirs-update
DESKTOP_DIR=$(runuser --user "$ADMIN_USER" xdg-user-dir DESKTOP)
DESKTOP_FILE="$DESKTOP_DIR/$DESKTOP_FILE_NAME"

ADMIN_HOME=$(getent passwd "$ADMIN_USER" | cut --delimiter=: --fields=6)
AUTOSTART_DIR="$ADMIN_HOME/.config/autostart"
AUTOSTART_FILE="$AUTOSTART_DIR/os2borgerpc-trust-icons.desktop"

if [ -f "$SERVICE_FILE" ]; then
  systemctl disable --now os2borgerpc-usb-monitor.service
fi

#----------------------------------------------------------------
# 3. Oprydning før installation
#    Gamle stier fra tidligere udgaver fjernes, og vedligeholdelsesværktøjet
#    ryddes væk, så scriptet kan køres igen. En efterladt FIFO ville ellers se
#    ud, som om tjenesten stadig kørte.
#----------------------------------------------------------------
rm --force /usr/local/lib/os2borgerpc/usb-monitor /usr/local/lib/os2borgerpc/on-usb-event
if [ -f /etc/systemd/system/os2borgerpc-usb-monitor-improved.service ]; then
  systemctl disable --now os2borgerpc-usb-monitor-improved.service
fi
rm --force \
  /usr/local/lib/os2borgerpc/usb-monitor-improved.py \
  /usr/local/lib/os2borgerpc/on-usb-event-improved.sh \
  /etc/udev/rules.d/98-os2borgerpc-usb-event-improved.rules \
  /etc/systemd/system/os2borgerpc-usb-monitor-improved.service \
  /var/lib/os2borgerpc/usb-event-improved

rm --force "$GUI" "$SAVE_HELPER" "$SUDOERS_FILE" "$DESKTOP_FILE" \
  /usr/share/applications/"$DESKTOP_FILE_NAME"

if [ "$ACTIVATE" != "True" ]; then
  rm --force "$ON_USB_EVENT" "$USB_RULES" "$USB_MONITOR" "$SERVICE_FILE" "$PIPE"
  systemctl daemon-reload
  udevadm control --reload
  echo "USB-overvågningen og vedligeholdelsesværktøjet er fjernet."
  echo "Maskinen har ikke længere USB-beskyttelse."
  echo "Listen over godkendte enheder er bevaret i $ALLOWLIST."
  exit 0
fi

mkdir --parents "$(dirname "$USB_MONITOR")" /var/lib/os2borgerpc

#----------------------------------------------------------------
# 4. Listen over godkendte enheder
#    Fyldes kun første gang, ud fra det udstyr der sidder i maskinen. Ved en
#    genkørsel bevares den, så godkendelser fra vinduet ikke går tabt.
#----------------------------------------------------------------
if [ -f "$OLD_ALLOWLIST" ] && [ ! -f "$ALLOWLIST" ]; then
  mv "$OLD_ALLOWLIST" "$ALLOWLIST"
  echo "Listen er flyttet til $ALLOWLIST, hvor vinduet kan læse den."
fi

if [ ! -f "$ALLOWLIST" ]; then
  {
    echo "# Godkendte USB-enheder. En pr. linje: producent:produkt, derefter navn."
    echo "# Enheder herpå kan tilsluttes og afbrydes uden at borgerkontoen låses."
    echo "# Rediger via ikonet \"$SHORTCUT_NAME\" på administratorens skrivebord."
    echo "# Oprettet $(date '+%Y-%m-%d %H:%M') ud fra det udstyr, der sad i maskinen."
    lsusb | sed --quiet 's/^Bus [0-9]* Device [0-9]*: ID \([0-9a-f]*:[0-9a-f]*\) \(.*\)$/\1 \2/p' \
      | grep --invert-match '^1d6b:'
  } > "$ALLOWLIST"
  echo "Listen over godkendte enheder er oprettet ud fra det tilsluttede udstyr."
fi

chown root:root "$ALLOWLIST"
chmod 0644 "$ALLOWLIST"

#----------------------------------------------------------------
# 5. Overvågningen
#    Tjenesten lytter på en FIFO, som en udev-regel skriver til. Reglen er
#    afgrænset til add og remove på hele enheder - originalen lyttede på alle
#    USB-hændelser, også dem driverindlæsninger og pakkeinstallationer udløser.
#----------------------------------------------------------------
cat << 'END' > "$USB_MONITOR"
#!/usr/bin/env python3

# Genereret af OS2borgerPC-scriptet usb_lockdown.sh.
# Rediger ikke denne fil manuelt - kør scriptet igen i stedet.

from os import mkfifo, unlink
import re
import subprocess
import datetime
import threading
import time

PIPE = "/var/lib/os2borgerpc/usb-event"
USB_EVENT_LOG = "/var/log/usb-events.log"
ALLOWLIST = "/etc/os2borgerpc-usb-allowlist"

SETTLE_ATTEMPTS = 4
SETTLE_DELAY = 0.5

SWEEP_SECONDS = 30

LOCKDOWN_LOCK = threading.Lock()

VIRTUAL_PREFIXES = ("1d6b:",)

DISPLAY_MANAGER_USERS = ("gdm", "gdm3", "Debian-gdm", "lightdm", "sddm")

LSUSB_PATTERN = re.compile(
    r"^Bus \d+ Device \d+: ID ([0-9a-fA-F]{4}:[0-9a-fA-F]{4})\s*(.*)$"
)

def lockdown():
    """Lukker borgerkontoen."""
    subprocess.run(["usermod", "--expiredate", "1970-01-05", "user"])
    subprocess.run(["loginctl", "terminate-user", "user"])

def admin_session_active():
    """Sand, hvis en anden end borgerbrugeren sidder ved maskinen."""
    try:
        session = subprocess.check_output(
            ["loginctl", "show-seat", "seat0", "--property=ActiveSession", "--value"]
        ).decode("utf-8").strip()
        if not session:
            return False
        name = subprocess.check_output(
            ["loginctl", "show-session", session, "--property=Name", "--value"]
        ).decode("utf-8").strip()
    except Exception:
        return False
    if not name or name == "user" or name in DISPLAY_MANAGER_USERS:
        return False
    return True

def account_is_locked():
    """Sand, hvis borgerkontoen allerede er låst."""
    try:
        output = subprocess.check_output(["chage", "--list", "user"])
    except Exception:
        return False
    return "1970" in output.decode("utf-8", "replace")

def get_current_devices():
    """De tilsluttede enheder som producent:produkt -> beskrivelse."""
    devices = {}
    try:
        output = subprocess.check_output("lsusb").decode("utf-8", "replace")
    except Exception:
        return devices
    for line in output.splitlines():
        match = LSUSB_PATTERN.match(line.strip())
        if not match:
            continue
        device_id, description = match.group(1).lower(), match.group(2).strip()
        if device_id.startswith(VIRTUAL_PREFIXES):
            continue
        devices[device_id] = description
    return devices

def allowed_ids():
    """De godkendte id'er. Mangler filen, er intet godkendt."""
    approved = set()
    try:
        with open(ALLOWLIST, "rt") as fp:
            for line in fp:
                line = line.strip()
                if not line or line.startswith("#"):
                    continue
                approved.add(line.split()[0].lower())
    except FileNotFoundError:
        pass
    return approved

def write_log(text):
    now = datetime.datetime.now()
    entry = (
        f"{now.day} {now.strftime('%B')} {now.year} "
        f"{now.hour}:{now.minute:02d} - {text}\n"
    )
    with open(USB_EVENT_LOG, "a") as log:
        log.write(entry)

def settle_and_compare(before):
    """Venter på, at udev bliver færdig, og melder hvad der kom og gik."""
    subprocess.run(["udevadm", "settle", "--timeout=5"])
    for attempt in range(SETTLE_ATTEMPTS):
        after = get_current_devices()
        added = {i: d for i, d in after.items() if i not in before}
        removed = {i: d for i, d in before.items() if i not in after}
        if added or removed:
            return added, removed
        if attempt < SETTLE_ATTEMPTS - 1:
            time.sleep(SETTLE_DELAY)
    return {}, {}

def sweep():
    """Låser igen, så længe en ikke-godkendt enhed bliver siddende."""
    approved = allowed_ids()
    unapproved = {
        i: d for i, d in get_current_devices().items() if i not in approved
    }

    if not unapproved:
        return

    if admin_session_active():
        return

    if account_is_locked():
        return

    with LOCKDOWN_LOCK:
        lockdown()
        for device_id, description in unapproved.items():
            write_log(
                f"Gentagen kontrol: ikke-godkendt USB-enhed er stadig "
                f"tilsluttet: {device_id} {description}"
            )

def sweep_loop():
    while True:
        time.sleep(SWEEP_SECONDS)
        try:
            sweep()
        except Exception:
            pass

def startup_check():
    """En enhed sat i mens maskinen var slukket giver ingen udev-hændelse."""
    subprocess.run(["udevadm", "settle", "--timeout=10"])
    time.sleep(2)

    approved = allowed_ids()
    unapproved = {
        i: d for i, d in get_current_devices().items() if i not in approved
    }

    if not unapproved:
        write_log("Opstart: alt tilsluttet udstyr er godkendt.")
        return

    if admin_session_active():
        for device_id, description in unapproved.items():
            write_log(
                f"Opstart: ikke-godkendt USB-enhed tilsluttet mens en "
                f"administrator var logget ind, ingen laasning: "
                f"{device_id} {description}"
            )
        return

    lockdown()
    for device_id, description in unapproved.items():
        write_log(
            f"Opstart: ikke-godkendt USB-enhed var tilsluttet: "
            f"{device_id} {description}"
        )

def main():
    try:
        unlink(PIPE)
    except FileNotFoundError:
        pass

    startup_check()
    threading.Thread(target=sweep_loop, daemon=True).start()
    mkfifo(PIPE)
    try:
        while True:
            before = get_current_devices()
            with open(PIPE, "rt") as fp:
                content = fp.read().strip()

                added, removed = settle_and_compare(before)

                if not added and not removed:
                    write_log(
                        f"USB-signal uden aendring i tilsluttede enheder, "
                        f"ignoreret ({content})"
                    )
                    continue

                for device_id, description in removed.items():
                    write_log(f"USB-enhed fjernet, ingen laasning: {device_id} {description}")

                approved = allowed_ids()
                unapproved = {i: d for i, d in added.items() if i not in approved}

                for device_id, description in added.items():
                    if device_id in approved:
                        write_log(
                            f"Godkendt USB-enhed tilsluttet, ingen laasning: "
                            f"{device_id} {description}"
                        )

                if not unapproved:
                    continue

                if admin_session_active():
                    for device_id, description in unapproved.items():
                        write_log(
                            f"Ikke-godkendt USB-enhed tilsluttet mens en "
                            f"administrator var logget ind, ingen laasning: "
                            f"{device_id} {description}"
                        )
                    continue

                with LOCKDOWN_LOCK:
                    lockdown()
                    for device_id, description in unapproved.items():
                        write_log(f"USB-event caused by {device_id} {description}")
    finally:
        unlink(PIPE)

if __name__ == "__main__":
    main()
END

chmod 700 "$USB_MONITOR"

cat << END > "$SERVICE_FILE"
[Unit]
Description=OS2borgerPC USB monitoring service

[Service]
Type=simple
ExecStart=$USB_MONITOR
KillSignal=SIGINT

[Install]
WantedBy=display-manager.service
END

systemctl daemon-reload
systemctl enable --now os2borgerpc-usb-monitor.service

cat << END > "$ON_USB_EVENT"
#!/bin/sh

if [ -p "$PIPE" ]; then
    echo "\$@" | dd oflag=nonblock of=$PIPE status=none
fi
END

chmod 700 "$ON_USB_EVENT"

cat << END > "$USB_RULES"
ACTION=="add|remove", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", TEST=="$PIPE", RUN{program}="$ON_USB_EVENT '%E{ACTION}' '\$sys\$devpath'"
END

udevadm control --reload

#----------------------------------------------------------------
# 6. Gem-hjælperen og sudo-reglen
#    Hjælperen kører som root og kontrollerer hver linje. Uden den kontrol ville
#    sudo-reglen svare til at lade admin skrive vilkårligt indhold i /etc som
#    root. En syntaksfejl i reglen ville sætte sudo ud af drift på hele maskinen.
#----------------------------------------------------------------
cat << END > "$SAVE_HELPER"
#!/usr/bin/env python3

# Genereret af OS2borgerPC-scriptet usb_lockdown.sh.
# Rediger ikke denne fil manuelt - kør scriptet igen i stedet.

import os
import re
import sys

ALLOWLIST = "$ALLOWLIST"
LINE = re.compile(r"^[0-9a-fA-F]{4}:[0-9a-fA-F]{4}(\s.*)?\$")

if os.geteuid() != 0:
    sys.exit("Dette program skal koeres som root.")

lines = []
for raw in sys.stdin:
    candidate = raw.strip()
    if not candidate or candidate.startswith("#"):
        continue
    if not LINE.match(candidate):
        sys.exit(f"Ugyldig linje afvist: {candidate}")
    lines.append(candidate)

with open(ALLOWLIST + ".tmp", "wt") as fp:
    fp.write("# Godkendte USB-enheder. En pr. linje: producent:produkt, derefter navn.\\n")
    fp.write("# Enheder herpaa kan tilsluttes og afbrydes uden at borgerkontoen laases.\\n")
    for line in lines:
        fp.write(line + "\\n")

os.chmod(ALLOWLIST + ".tmp", 0o644)
os.replace(ALLOWLIST + ".tmp", ALLOWLIST)
print(f"Gemte {len(lines)} godkendte enheder.")
END

chown root:root "$SAVE_HELPER"
chmod 0755 "$SAVE_HELPER"

cat << END > "$SUDOERS_FILE"
# Genereret af OS2borgerPC-scriptet usb_lockdown.sh.
# Rediger ikke denne fil manuelt - kør scriptet igen i stedet.
$ADMIN_USER ALL=(root) NOPASSWD: $SAVE_HELPER
END

chown root:root "$SUDOERS_FILE"
chmod 0440 "$SUDOERS_FILE"

if ! visudo --check --quiet --file="$SUDOERS_FILE"; then
  rm --force "$SUDOERS_FILE"
  echo "Fejl: Den genererede sudoers-regel var ugyldig og er fjernet igen."
  echo "Vinduet vil bede om adgangskode, men overvågningen virker."
fi

#----------------------------------------------------------------
# 7. Vinduet til vedligeholdelse
#    Køres som den almindelige bruger. Kun skrivningen af listen sker som root,
#    gennem hjælperen ovenfor.
#----------------------------------------------------------------
cat << 'END' > "$GUI"
#!/usr/bin/env python3

# Genereret af OS2borgerPC-scriptet usb_lockdown.sh.
# Rediger ikke denne fil manuelt - kør scriptet igen i stedet.

import re
import subprocess
import sys

import gi

gi.require_version("Gtk", "3.0")
from gi.repository import Gtk, GLib  # noqa: E402

ALLOWLIST = "/etc/os2borgerpc-usb-allowlist"
SAVE_HELPER = "/usr/local/bin/os2borgerpc-usb-allowlist-save"
VIRTUAL_PREFIXES = ("1d6b:",)

LSUSB_PATTERN = re.compile(
    r"^Bus \d+ Device \d+: ID ([0-9a-fA-F]{4}:[0-9a-fA-F]{4})\s*(.*)$"
)

def connected_devices():
    devices = {}
    try:
        output = subprocess.check_output("lsusb").decode("utf-8", "replace")
    except Exception:
        return devices
    for line in output.splitlines():
        match = LSUSB_PATTERN.match(line.strip())
        if not match:
            continue
        device_id = match.group(1).lower()
        if device_id.startswith(VIRTUAL_PREFIXES):
            continue
        devices[device_id] = match.group(2).strip() or "Ukendt enhed"
    return devices

def approved_devices():
    devices = {}
    try:
        with open(ALLOWLIST, "rt") as fp:
            for line in fp:
                line = line.strip()
                if not line or line.startswith("#"):
                    continue
                parts = line.split(None, 1)
                devices[parts[0].lower()] = parts[1] if len(parts) > 1 else "Ukendt enhed"
    except FileNotFoundError:
        pass
    return devices

CONNECTED_MARK = "✓"

class Window(Gtk.Window):
    REFRESH_SECONDS = 2

    def __init__(self):
        super().__init__(title="Godkendte USB-enheder")
        self.set_default_size(940, 500)
        self.set_border_width(12)
        self.set_position(Gtk.WindowPosition.CENTER)

        self.approved = approved_devices()
        self.connected = {}

        outer = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        self.add(outer)

        intro = Gtk.Label(xalign=0)
        intro.set_line_wrap(True)
        intro.set_text(
            "Enheder i hoejre side kan tilsluttes og afbrydes frit. "
            "Tilsluttes en enhed, der ikke staar der, laases borgerkontoen - "
            "medmindre en administrator er logget ind ved maskinen. "
            f"Et {CONNECTED_MARK} betyder at enheden sidder i maskinen lige nu. "
            "Listen opdaterer sig selv."
        )
        outer.pack_start(intro, False, False, 0)

        columns = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
        outer.pack_start(columns, True, True, 0)

        self.left_store = Gtk.ListStore(str, str, str)
        self.right_store = Gtk.ListStore(str, str, str)

        columns.pack_start(
            self._pane("Tilsluttede, ikke godkendte", self.left_store), True, True, 0
        )

        buttons = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        buttons.set_valign(Gtk.Align.CENTER)
        approve = Gtk.Button(label="Godkend →")
        approve.connect("clicked", self.on_approve)
        remove = Gtk.Button(label="← Fjern")
        remove.connect("clicked", self.on_remove)
        buttons.pack_start(approve, False, False, 0)
        buttons.pack_start(remove, False, False, 0)
        columns.pack_start(buttons, False, False, 0)

        columns.pack_start(self._pane("Godkendte enheder", self.right_store), True, True, 0)

        self.status = Gtk.Label(xalign=0)
        outer.pack_start(self.status, False, False, 0)

        actions = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        actions.set_halign(Gtk.Align.END)
        refresh = Gtk.Button(label="Opdater listen")
        refresh.connect("clicked", lambda _b: self.reload())
        save = Gtk.Button(label="Gem")
        save.get_style_context().add_class("suggested-action")
        save.connect("clicked", self.on_save)
        close = Gtk.Button(label="Luk")
        close.connect("clicked", lambda _b: Gtk.main_quit())
        actions.pack_start(refresh, False, False, 0)
        actions.pack_start(close, False, False, 0)
        actions.pack_start(save, False, False, 0)
        outer.pack_start(actions, False, False, 0)

        self.reload()
        GLib.timeout_add_seconds(self.REFRESH_SECONDS, self.on_tick)

    def _pane(self, title, store):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        label = Gtk.Label(xalign=0)
        label.set_markup(f"<b>{title}</b>")
        box.pack_start(label, False, False, 0)

        view = Gtk.TreeView(model=store)
        view.append_column(
            Gtk.TreeViewColumn("Tilsluttet", Gtk.CellRendererText(), text=0)
        )
        view.append_column(Gtk.TreeViewColumn("Id", Gtk.CellRendererText(), text=1))
        view.append_column(Gtk.TreeViewColumn("Enhed", Gtk.CellRendererText(), text=2))
        view.get_selection().set_mode(Gtk.SelectionMode.MULTIPLE)

        scroller = Gtk.ScrolledWindow()
        scroller.set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC)
        scroller.add(view)
        box.pack_start(scroller, True, True, 0)

        if store is self.left_store:
            self.left_view = view
        else:
            self.right_view = view
        return box

    def on_tick(self):
        if connected_devices() != self.connected:
            self.reload()
        return True

    def reload(self):
        self.connected = connected_devices()

        self.left_store.clear()
        for device_id, description in sorted(self.connected.items()):
            if device_id not in self.approved:
                self.left_store.append([CONNECTED_MARK, device_id, description])

        self.right_store.clear()
        for device_id, description in sorted(self.approved.items()):
            mark = CONNECTED_MARK if device_id in self.connected else ""
            self.right_store.append([mark, device_id, description])

        waiting = len(self.left_store)
        if waiting:
            self.status.set_text(
                f"{waiting} tilsluttet enhed(er) er ikke godkendt. "
                "De vil laase borgerkontoen."
            )
        else:
            self.status.set_text("Alt tilsluttet udstyr er godkendt.")

    def _selected(self, view, store):
        model, paths = view.get_selection().get_selected_rows()
        return [(model[p][1], model[p][2]) for p in paths]

    def on_approve(self, _button):
        for device_id, description in self._selected(self.left_view, self.left_store):
            self.approved[device_id] = description
        self.reload()

    def on_remove(self, _button):
        for device_id, _description in self._selected(self.right_view, self.right_store):
            self.approved.pop(device_id, None)
        self.reload()

    def on_save(self, _button):
        payload = "".join(
            f"{device_id} {description}\n"
            for device_id, description in sorted(self.approved.items())
        )
        try:
            result = subprocess.run(
                ["sudo", "--non-interactive", SAVE_HELPER],
                input=payload.encode("utf-8"),
                capture_output=True,
            )
        except Exception as error:
            self._message(Gtk.MessageType.ERROR, f"Kunne ikke gemme: {error}")
            return

        if result.returncode == 0:
            self._message(Gtk.MessageType.INFO, "Listen er gemt.")
        else:
            detail = result.stderr.decode("utf-8", "replace").strip()
            self._message(Gtk.MessageType.ERROR, f"Kunne ikke gemme.\n\n{detail}")

    def _message(self, kind, text):
        dialog = Gtk.MessageDialog(
            transient_for=self, modal=True, message_type=kind,
            buttons=Gtk.ButtonsType.OK, text=text,
        )
        dialog.run()
        dialog.destroy()

if __name__ == "__main__":
    window = Window()
    window.connect("destroy", Gtk.main_quit)
    window.show_all()
    Gtk.main()
END

chown root:root "$GUI"
chmod 0755 "$GUI"

if ! python3 -c "import gi; gi.require_version('Gtk', '3.0')" 2> /dev/null; then
  echo "Advarsel: python3-gi mangler, så vinduet kan ikke åbne."
  echo "Installer det med: apt-get install --assume-yes python3-gi gir1.2-gtk-3.0"
fi

#----------------------------------------------------------------
# 8. Ikon og genvej
#----------------------------------------------------------------
if [ -z "$ICON_UPLOAD" ]; then
  ICON="drive-removable-media-usb"
else
  if ! echo "$ICON_UPLOAD" | grep --quiet '.png\|.svg\|.jpg\|.jpeg'; then
    printf "Error: Only .svg, .png, .jpg and .jpeg are supported as icon-formats."
    exit 1
  else
    ICON_BASE_PATH=/usr/local/share/icons
    ICON_NAME="$(basename "$ICON_UPLOAD")"
    mkdir --parents "$ICON_BASE_PATH"
    cp "$ICON_UPLOAD" "$ICON_BASE_PATH"
    ICON=$ICON_BASE_PATH/$ICON_NAME
    update-icon-caches "$ICON_BASE_PATH"
  fi
fi

mkdir --parents "$DESKTOP_DIR"
cat << END > "$DESKTOP_FILE"
[Desktop Entry]
Version=1.0
Type=Application
Name=$SHORTCUT_NAME
Comment=Vedligehold listen over USB-enheder, der ikke låser borgerkontoen
Icon=$ICON
Exec=$GUI
Terminal=false
Categories=System;
END

chown "$ADMIN_USER":"$ADMIN_USER" "$DESKTOP_FILE"
chmod 0755 "$DESKTOP_FILE"

#----------------------------------------------------------------
# 9. Marker genvejen som betroet ved login
#    GNOME viser ellers genvejen som en tekstfil med en advarsel. Flaget gemmes
#    i brugerens egen database, som først findes ved et grafisk login, så det
#    sættes af brugeren selv. Hjælperen deles med fetch_jobs_icon.sh og skal
#    ændres samme sted dér.
#----------------------------------------------------------------
install_trust_at_login() {
  cat << 'TRUSTEND' > "$TRUST_HELPER"
#! /usr/bin/env sh

# Genereret af et OS2borgerPC-adminscript. Flere scripts skriver den ens.
# Rediger ikke denne fil manuelt - kør scriptet igen i stedet.

DESKTOP_DIR=$(xdg-user-dir DESKTOP 2> /dev/null)
[ -n "$DESKTOP_DIR" ] || DESKTOP_DIR="$HOME/Skrivebord"

for FILE in "$DESKTOP_DIR"/os2borgerpc-*.desktop; do
  [ -f "$FILE" ] || continue
  chmod u+x "$FILE" 2> /dev/null
  gio set -t string "$FILE" metadata::trusted true 2> /dev/null
  gio set -t string "$FILE" metadata::nautilus-trusted true 2> /dev/null
done
TRUSTEND

  chown root:root "$TRUST_HELPER"
  chmod 0755 "$TRUST_HELPER"

  mkdir --parents "$AUTOSTART_DIR"
  cat << AUTOEND > "$AUTOSTART_FILE"
[Desktop Entry]
Type=Application
Name=OS2borgerPC - marker genveje som betroede
Exec=$TRUST_HELPER
NoDisplay=true
X-GNOME-Autostart-enabled=true
X-GNOME-Autostart-Delay=5
AUTOEND

  chown --recursive "$ADMIN_USER":"$ADMIN_USER" "$AUTOSTART_DIR"
  chmod 0644 "$AUTOSTART_FILE"
}

install_trust_at_login

ADMIN_BUS=/run/user/$(id --user "$ADMIN_USER")/bus
if [ -S "$ADMIN_BUS" ]; then
  runuser --user "$ADMIN_USER" -- env DBUS_SESSION_BUS_ADDRESS="unix:path=$ADMIN_BUS" \
    "$TRUST_HELPER" 2> /dev/null
  echo "Genvejen er markeret som betroet i den kørende session."
else
  echo "Genvejen markeres som betroet, næste gang $ADMIN_USER logger ind."
fi

cp "$DESKTOP_FILE" /usr/share/applications/"$DESKTOP_FILE_NAME"
chown root:root /usr/share/applications/"$DESKTOP_FILE_NAME"
chmod 0644 /usr/share/applications/"$DESKTOP_FILE_NAME"
update-desktop-database /usr/share/applications 2> /dev/null

echo "USB-overvågningen er aktiv og bruger listen over godkendte enheder."
echo "Vinduet \"$SHORTCUT_NAME\" ligger på skrivebordet hos $ADMIN_USER."
echo "Hændelser skrives til /var/log/usb-events.log, også dem der ignoreres."
