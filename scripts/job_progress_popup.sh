#! /usr/bin/env sh

# SYNOPSIS
#    job_progress_popup.sh [ENFORCE] [ADMIN_USER] [TITLE] [CONFIRM]
#
# DESCRIPTION
#    Viser en lille fremdriftsboks nederst til højre på skærmen, når
#    OS2borgerPC-klienten kører jobs fra admin-sitet. Boksen dukker op af sig
#    selv, når der kommer jobs, og lukker selv kort efter det sidste.
#
#    Inputparametre:
#    1: ENFORCE     Aktivér. Tomt afinstallerer det hele igen.
#    2: ADMIN_USER  Admin-bruger. Tom betyder superuser.
#    3: TITLE       Overskrift i boksen. Tomt betyder "Kører opsætning".
#    4: CONFIRM     Vis boksen kort efter installationen som bekræftelse.
#
# Author: lsp@billund.dk

set -x

if get_os2borgerpc_config os2_product | grep --quiet kiosk; then
    echo "Dette script er ikke designet til at blive anvendt på en kiosk-maskine."
    exit 1
fi

ENFORCE=$1
ADMIN_USER=${2:-superuser}
TITLE=${3:-Kører opsætning}
CONFIRM=$4

HELPER=/usr/local/bin/os2borgerpc-job-status
GUI=/usr/local/bin/os2borgerpc-job-progress
SUDOERS=/etc/sudoers.d/os2borgerpc-job-status

ADMIN_HOME=$(getent passwd "$ADMIN_USER" | cut --delimiter=: --fields=6)
if [ -z "$ADMIN_HOME" ]; then
    echo "FEJL: brugeren '$ADMIN_USER' findes ikke."
    exit 1
fi
AUTOSTART_DIR="$ADMIN_HOME/.config/autostart"
AUTOSTART_FILE="$AUTOSTART_DIR/os2borgerpc-job-progress.desktop"

stop_running() {
    pkill --full "$GUI" 2>/dev/null || true
}

uninstall() {
    stop_running
    rm --force "$GUI" "$HELPER" "$SUDOERS" "$AUTOSTART_FILE"
    echo "Fremdriftsvisningen er fjernet."
}

case "$ENFORCE" in
    True|true|1|yes|Yes) : ;;
    *) uninstall; exit 0 ;;
esac

#----------------------------------------------------------------
# 1. Skrivebeskyttet hjælper, der læser jobmapperne som root
#
# Data står i /var/lib/os2borgerpc/jobs/<id>/, hvor klienten skriver status for
# hvert job. Mappen tilhører root, så hjælperen køres via sudo uden adgangskode.
#----------------------------------------------------------------
cat > "$HELPER" <<'HELPEREOF'
#!/bin/sh

# Genereret af OS2borgerPC-scriptet job_progress_popup.sh.
# Rediger ikke denne fil manuelt - kør scriptet igen i stedet.

JOBS_DIR=/var/lib/os2borgerpc/jobs

[ -d "$JOBS_DIR" ] || exit 0

if [ "$1" = "log" ]; then
    case "$2" in
        ''|*[!0-9]*) echo "Ugyldigt job-id." ; exit 1 ;;
    esac
    LOG="$JOBS_DIR/$2/output.log"
    if [ ! -f "$LOG" ]; then
        echo "Der er ingen log for job $2."
        exit 0
    fi
    tail --bytes=65536 "$LOG"
    exit 0
fi

for dir in "$JOBS_DIR"/*; do
    [ -d "$dir" ] || continue
    id=${dir##*/}
    case "$id" in
        ''|*[!0-9]*) continue ;;
    esac

    status=UNKNOWN
    if [ -f "$dir/status" ]; then
        status=$(tr --delete '\r\n\t' < "$dir/status" | cut --characters=1-16)
        [ -n "$status" ] || status=UNKNOWN
    fi

    started=0
    if [ -f "$dir/started" ]; then
        started=$(stat --format=%Y "$dir/started" 2>/dev/null) || started=0
    fi

    finished=0
    if [ -f "$dir/finished" ]; then
        finished=$(stat --format=%Y "$dir/finished" 2>/dev/null) || finished=0
    fi

    name=""
    if [ -f "$dir/executable" ]; then
        name=$(awk '/^#[[:space:]]*SYNOPSIS/ { getline; sub(/^#[[:space:]]*/, ""); gsub(/\t/, " "); print $1; exit }' "$dir/executable" 2>/dev/null)
    fi
    [ -n "$name" ] || name="Job ID: $id"

    printf '%s\t%s\t%s\t%s\t%s\n' "$id" "$status" "$started" "$finished" "$name"
done | sort --numeric-sort
HELPEREOF

chmod 0755 "$HELPER"

#----------------------------------------------------------------
# 2. Sudo-regel: admin må køre hjælperen uden adgangskode
#    Reglen valideres med visudo, før den lægges på plads.
#----------------------------------------------------------------
TMP_SUDOERS=$(mktemp)
printf '%s ALL=(root) NOPASSWD: %s\n' "$ADMIN_USER" "$HELPER" > "$TMP_SUDOERS"

if visudo --check --quiet --file="$TMP_SUDOERS"; then
    install --mode=0440 --owner=root --group=root "$TMP_SUDOERS" "$SUDOERS"
    rm --force "$TMP_SUDOERS"
else
    rm --force "$TMP_SUDOERS"
    echo "FEJL: sudoers-reglen kunne ikke valideres. Afbryder."
    rm --force "$HELPER"
    exit 1
fi

#----------------------------------------------------------------
# 3. Selve fremdriftsboksen (GTK3)
#
# Kan prøvekøres uden rigtige jobs med:
#   /usr/local/bin/os2borgerpc-job-progress --demo
# Den spiller to omgange igennem - en der går godt og lukker sig selv, og en
# med en fejl, der bliver stående. Alle data er opdigtede; maskinen røres ikke.
#----------------------------------------------------------------
cat > "$GUI" <<'GUIEOF'
#!/usr/bin/env python3
"""Lille fremdriftsboks for OS2borgerPC-jobs.

Ligger nederst til højre, uden ramme, øverst, uden fokus. Dukker op når
der er jobs i gang og lukker selv kort efter - med mindre noget fejlede,
eller boksen er foldet ud.

Genereret af OS2borgerPC-scriptet job_progress_popup.sh.
Rediger ikke denne fil manuelt - kør scriptet igen i stedet.
"""

import fcntl
import math
import os
import subprocess
import sys
import time

import gi

gi.require_version("Gtk", "3.0")
gi.require_version("Gdk", "3.0")
gi.require_version("GLib", "2.0")
gi.require_version("Pango", "1.0")

try:
    import cairo  # noqa: E402  (kun for runde linjeender)
except Exception:
    cairo = None

try:
    from gi.repository import Gdk, GLib, Gtk, Pango  # noqa: E402
except (ImportError, ValueError) as error:
    sys.stderr.write(
        "Kunne ikke indlæse GTK 3: %s\n"
        "Mangler pakken python3-gi eller gir1.2-gtk-3.0?\n" % error
    )
    sys.exit(1)

HELPER = "/usr/local/bin/os2borgerpc-job-status"
POLL_SECONDS = 2
LINGER_SECONDS = 10
SELFTEST_SECONDS = 12
RECENT_SECONDS = 600
COUNTDOWN_MS = 33
TIMER_HEIGHT = 6
FADE_MS = 220
FADE_STEP_MS = 16
MARGIN = 20
WIDTH = 460
RADIUS = 14
LIST_HEIGHT = 186
LOG_HEIGHT = 230
ACTIVE = ("SUBMITTED", "RUNNING")

OK_COLOUR = "#26A269"
FAIL_COLOUR = "#E01B24"
BUSY_COLOUR = "#E95420"
BUSY_RGB = (0xE9 / 255.0, 0x54 / 255.0, 0x20 / 255.0)
OK_RGB = (0x26 / 255.0, 0xA2 / 255.0, 0x69 / 255.0)
FAIL_RGB = (0xE0 / 255.0, 0x1B / 255.0, 0x24 / 255.0)
SPIN_MS = 33
SPIN_STEP = 2.0 * math.pi * SPIN_MS / 1500.0
STATUS_SIZE = 30
TIMER_COLOUR = "#8FD14F"
TIMER_RGB = (0x8F / 255.0, 0xD1 / 255.0, 0x4F / 255.0)

TITLE = os.environ.get("OS2BORGERPC_PROGRESS_TITLE") or "Kører opsætning"

CSS = ("""
#popup-window {
  background-color: transparent;
}
#popup-frame {
  background-color: @theme_bg_color;
  border: 1px solid @borders;
  border-radius: RADIUSpx;
}
#popup-title {
  font-weight: bold;
  font-size: 112pct;
}
#popup-bar, #popup-bar trough, #popup-bar progress {
  min-height: 7px;
  border-radius: 4px;
}
.popup-round {
  border-radius: 999px;
  min-width: 28px;
  min-height: 28px;
  padding: 0;
  border: none;
  box-shadow: none;
  background-image: none;
  background-color: alpha(@theme_fg_color, 0.08);
  transition: background-color 120ms ease-out;
}
.popup-round:hover {
  background-color: alpha(@theme_fg_color, 0.18);
}
.popup-round:active {
  background-color: alpha(@theme_fg_color, 0.26);
}
#popup-section {
  font-size: 80pct;
  font-weight: bold;
}
#popup-list {
  background-color: transparent;
}
#popup-list row {
  padding: 3px 6px;
  border-radius: 6px;
}
#popup-list row .mark-ok { color: OK_COLOUR; }
#popup-list row .mark-fail { color: FAIL_COLOUR; }
#popup-list row .mark-wait { color: alpha(@theme_fg_color, 0.45); }
#popup-list row.failed .job-name { color: FAIL_COLOUR; }
/* En markeret række skal altid kunne læses, uanset hvilken farve
   indholdet ellers har. Vælgerne herunder er med vilje mindst lige så
   specifikke som reglerne ovenfor - ellers vinder den røde farve, fordi
   den har flere klasser, og rækkefølgen alene hjælper ikke. */
#popup-list row:selected label,
#popup-list row:selected .job-name,
#popup-list row:selected .mark-ok,
#popup-list row:selected .mark-fail,
#popup-list row:selected .mark-wait,
#popup-list row.failed:selected .job-name,
#popup-list row.failed:selected .mark-fail {
  color: @theme_selected_fg_color;
  opacity: 1;
}
#popup-log {
  font-family: monospace;
  font-size: 90pct;
  background-color: @theme_base_color;
}
"""
       .replace("RADIUS", str(RADIUS))
       .replace("pct", "%")
       .replace("OK_COLOUR", OK_COLOUR)
       .replace("FAIL_COLOUR", FAIL_COLOUR)).encode("utf-8")

MARKS = {
    "DONE": ("✓", "mark-ok"),
    "FAILED": ("✗", "mark-fail"),
}
MARK_WAIT = ("···", "mark-wait")

class StatusIcon(Gtk.DrawingArea):
    """Statusfeltet i venstre side.

    Tegnes i hånden frem for at hente ikoner fra temaet: så er hjulet
    sikkert i bevægelse, og fluebenet og krydset får den fyldte cirkel,
    der gør dem til at se på afstand.
    """

    def __init__(self):
        super().__init__()
        self.set_size_request(STATUS_SIZE, STATUS_SIZE)
        self.set_valign(Gtk.Align.START)
        self.kind = None
        self.angle = 0.0
        self.source = None
        self.connect("draw", self.on_draw)

    def set_kind(self, kind):
        if kind == self.kind:
            return
        self.kind = kind
        if kind == "busy":
            if self.source is None:
                self.source = GLib.timeout_add(SPIN_MS, self.advance)
        elif self.source is not None:
            GLib.source_remove(self.source)
            self.source = None
        self.queue_draw()

    def advance(self):
        self.angle = (self.angle + SPIN_STEP) % (2.0 * math.pi)
        self.queue_draw()
        return True

    def on_draw(self, _widget, cr):
        if self.kind is None:
            return False
        size = min(self.get_allocated_width(), self.get_allocated_height())
        if size <= 0:
            return False
        cx = cy = size / 2.0

        if cairo is not None:
            cr.set_line_cap(cairo.LINE_CAP_ROUND)

        if self.kind == "busy":
            radius = cx - 3.0
            cr.set_line_width(3.4)
            cr.set_source_rgba(BUSY_RGB[0], BUSY_RGB[1], BUSY_RGB[2], 0.18)
            cr.arc(cx, cy, radius, 0.0, 2.0 * math.pi)
            cr.stroke()
            segments = 10
            span = 2.4
            for index in range(segments):
                part = float(index) / segments
                start = self.angle - span * (part + 1.0 / segments)
                end = self.angle - span * part
                cr.set_source_rgba(
                    BUSY_RGB[0], BUSY_RGB[1], BUSY_RGB[2], 1.0 - part * 0.9
                )
                cr.arc(cx, cy, radius, start, end)
                cr.stroke()
            return False

        colour = OK_RGB if self.kind == "ok" else FAIL_RGB
        cr.set_source_rgb(*colour)
        cr.arc(cx, cy, cx - 1.0, 0.0, 2.0 * math.pi)
        cr.fill()

        cr.set_source_rgb(1.0, 1.0, 1.0)
        cr.set_line_width(2.6)
        unit = size / 30.0
        if self.kind == "ok":
            cr.move_to(cx - 6.5 * unit, cy + 0.3 * unit)
            cr.line_to(cx - 2.0 * unit, cy + 4.8 * unit)
            cr.line_to(cx + 7.0 * unit, cy - 4.8 * unit)
        else:
            cr.move_to(cx - 5.2 * unit, cy - 5.2 * unit)
            cr.line_to(cx + 5.2 * unit, cy + 5.2 * unit)
            cr.move_to(cx + 5.2 * unit, cy - 5.2 * unit)
            cr.line_to(cx - 5.2 * unit, cy + 5.2 * unit)
        cr.stroke()
        return False

def single_instance():
    """Sikrer at kun én boks kører ad gangen."""
    runtime = os.environ.get("XDG_RUNTIME_DIR") or "/tmp"
    path = os.path.join(runtime, "os2borgerpc-job-progress.lock")
    handle = open(path, "w")
    try:
        fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        sys.exit(0)
    return handle

def helper(*args):
    """Kører den skrivebeskyttede hjælper og returnerer dens uddata."""
    try:
        result = subprocess.run(
            ["sudo", "--non-interactive", HELPER] + list(args),
            capture_output=True,
            text=True,
            timeout=15,
        )
    except Exception:
        return None
    if result.returncode != 0:
        return None
    return result.stdout

DEMO = None

class Demo:
    """Et opdigtet forløb, der spiller hele boksen igennem.

    Første omgang går godt og lukker sig selv, så nedtællingsstriben kan
    ses. Anden omgang har en fejl og bliver derfor stående, så listen og
    loggen kan prøves i ro og mag.
    """

    STEP = 2.0
    PHASES = (
        (900, 0.0, [
            "job_progress_popup.sh",
            "wifi_fallback.sh",
            "firefox-install.sh",
            "reboot-icon-script.sh",
            "fetch_jobs_icon.sh",
            "chrome-kiosk.sh",
        ], None),
        (950, 28.0, [
            "unexpire_user_icon.sh",
            "usb-lockdown-forbedret.sh",
            "mount-shares.sh",
            "set-wallpaper.sh",
        ], 1),
    )

    def __init__(self):
        self.start = time.time()

    def _place(self, job_id):
        """Finder navn og om jobbet fejler, ud fra id'et."""
        for base, _begin, names, fail in self.PHASES:
            index = number(job_id) - base
            if 0 <= index < len(names):
                return names[index], fail == index
        return "Job ID: %s" % job_id, False

    def jobs(self):
        elapsed = time.time() - self.start
        out = {}
        for base, begin, names, fail in self.PHASES:
            if elapsed < begin:
                continue
            local = elapsed - begin
            for index, name in enumerate(names):
                job_id = str(base + index)
                opened = self.start + begin + index * self.STEP
                closed = opened + self.STEP
                if local < index * self.STEP:
                    status, started, finished = "SUBMITTED", 0, 0
                elif local < (index + 1) * self.STEP:
                    status, started, finished = "RUNNING", int(opened), 0
                else:
                    status = "FAILED" if fail == index else "DONE"
                    started, finished = int(opened), int(closed)
                out[job_id] = {
                    "status": status,
                    "name": name,
                    "started": str(started),
                    "finished": str(finished),
                }
        return out

    def log(self, job_id):
        name, failed = self._place(job_id)
        lines = [
            "Dette er en prøvekørsel. Loggen er opdigtet.",
            "",
            ">>> Starting process '/var/lib/os2borgerpc/jobs/%s/executable'"
            % job_id,
            "+ ENFORCE=True",
            "+ ADMIN_USER=superuser",
        ]
        if failed:
            lines += [
                "+ systemctl restart os2borgerpc-usb-monitor.service",
                "Job for os2borgerpc-usb-monitor.service failed because the",
                "control process exited with error code.",
                "See 'systemctl status os2borgerpc-usb-monitor.service'.",
                "",
                ">>> Failed with exit status 1",
            ]
        else:
            lines += [
                "+ echo 'Færdig'",
                "Færdig",
                "",
                ">>> Succeeded",
            ]
        return "\n".join(lines) + "\n"

def read_log(job_id):
    if DEMO is not None:
        return DEMO.log(job_id)
    return helper("log", job_id)

def read_jobs():
    if DEMO is not None:
        return DEMO.jobs()
    out = helper()
    if out is None:
        return None
    jobs = {}
    for line in out.splitlines():
        parts = line.split("\t")
        if len(parts) < 5:
            continue
        job_id, status, started, finished, name = parts[:5]
        jobs[job_id] = {
            "status": status,
            "started": started,
            "finished": finished,
            "name": name,
        }
    return jobs

def number(value):
    try:
        return int(value)
    except (TypeError, ValueError):
        return 0

def duration(entry):
    """Hvor længe jobbet har kørt, som kort tekst."""
    started = number(entry.get("started"))
    if not started:
        return "–"
    finished = number(entry.get("finished"))
    if entry.get("status") == "RUNNING" or not finished:
        finished = int(time.time())
    seconds = max(0, finished - started)
    if seconds < 60:
        return "%d s" % seconds
    if seconds < 3600:
        return "%d min %d s" % (seconds // 60, seconds % 60)
    return "%d t %d min" % (seconds // 3600, (seconds % 3600) // 60)

class Popup(Gtk.Window):
    def __init__(self, selftest=False, demo=False):
        super().__init__(type=Gtk.WindowType.TOPLEVEL)
        self.selftest = selftest
        self.demo = demo
        self.quit_on_close = selftest or demo
        self.batch = {}
        self.jobs = {}
        self.seen = None
        self.dismissed = set()
        self.expanded = False
        self.failed_run = False
        self.selected = None
        self.rows = {}
        self.list_ids = None
        self.rebuilding = False
        self.deadline = None
        self.span = LINGER_SECONDS
        self.timer_fraction = 1.0
        self._opacity = 0.0
        self._fade_target = 0.0
        self._fade_after = None
        self._fade_source = None
        self._position = None
        self._build()

        if selftest:
            self.show_selftest()
        else:
            self.tick()
            GLib.timeout_add_seconds(POLL_SECONDS, self.tick)
        GLib.timeout_add(COUNTDOWN_MS, self.countdown)

    def _build(self):
        self.set_name("popup-window")
        self.set_decorated(False)
        self.set_keep_above(True)
        self.set_skip_taskbar_hint(True)
        self.set_skip_pager_hint(True)
        self.set_accept_focus(False)
        self.set_focus_on_map(False)
        self.set_type_hint(Gdk.WindowTypeHint.UTILITY)
        self.set_resizable(False)
        self.set_app_paintable(True)

        screen = self.get_screen()
        visual = screen.get_rgba_visual()
        if visual is not None:
            self.set_visual(visual)

        provider = Gtk.CssProvider()
        provider.load_from_data(CSS)
        Gtk.StyleContext.add_provider_for_screen(
            screen, provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        )

        overlay = Gtk.Overlay()
        self.add(overlay)

        frame = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)
        frame.set_name("popup-frame")
        frame.set_size_request(WIDTH, -1)
        overlay.add(frame)
        self.frame = frame

        close = Gtk.Button()
        close.get_style_context().add_class("popup-round")
        close.set_halign(Gtk.Align.END)
        close.set_valign(Gtk.Align.START)
        close.set_margin_top(10)
        close.set_margin_end(10)
        close.set_tooltip_text("Luk")
        close.add(
            Gtk.Image.new_from_icon_name(
                "window-close-symbolic", Gtk.IconSize.MENU
            )
        )
        close.connect("clicked", self.on_close)
        overlay.add_overlay(close)

        body = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=16)
        body.set_border_width(24)
        frame.pack_start(body, True, True, 0)

        status_column = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        status_column.set_valign(Gtk.Align.START)
        status_column.set_size_request(STATUS_SIZE, STATUS_SIZE)

        self.spinner = Gtk.Spinner()
        self.spinner.set_size_request(STATUS_SIZE - 2, STATUS_SIZE - 2)
        self.spinner.set_no_show_all(True)
        status_column.pack_start(self.spinner, False, False, 0)

        self.status = StatusIcon()
        self.status.set_no_show_all(True)
        status_column.pack_start(self.status, False, False, 0)

        body.pack_start(status_column, False, False, 0)

        content = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        body.pack_start(content, True, True, 0)

        self.title_label = Gtk.Label(
            label="Prøvekørsel" if self.demo else TITLE, xalign=0
        )
        self.title_label.set_name("popup-title")
        self.title_label.set_ellipsize(Pango.EllipsizeMode.END)
        self.title_label.set_margin_end(30)
        content.pack_start(self.title_label, False, False, 0)

        self.bar = Gtk.ProgressBar()
        self.bar.set_name("popup-bar")
        self.bar.set_show_text(False)
        self.bar.set_valign(Gtk.Align.CENTER)
        self.bar.set_no_show_all(True)
        content.pack_start(self.bar, False, False, 0)

        self.current = Gtk.Label(label="", xalign=0)
        self.current.set_ellipsize(Pango.EllipsizeMode.MIDDLE)
        content.pack_start(self.current, False, False, 0)

        footer = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        self.counts = Gtk.Label(label="", xalign=0)
        self.counts.get_style_context().add_class("dim-label")
        self.counts.set_ellipsize(Pango.EllipsizeMode.END)
        footer.pack_start(self.counts, True, True, 0)

        self.toggle = Gtk.Button(label="Vis alle ▾")
        self.toggle.set_relief(Gtk.ReliefStyle.NONE)
        self.toggle.get_style_context().add_class("flat")
        self.toggle.connect("clicked", self.on_toggle)
        self.toggle.set_no_show_all(True)
        footer.pack_end(self.toggle, False, False, 0)
        content.pack_start(footer, False, False, 0)

        self.revealer = Gtk.Revealer()
        self.revealer.set_transition_type(Gtk.RevealerTransitionType.SLIDE_DOWN)
        self.revealer.set_transition_duration(220)
        self.revealer.set_reveal_child(False)
        content.pack_start(self.revealer, True, True, 0)

        self.detail = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)
        self.revealer.add(self.detail)

        separator = Gtk.Separator(orientation=Gtk.Orientation.HORIZONTAL)
        separator.set_margin_top(6)
        self.detail.pack_start(separator, False, False, 0)

        self.stack = Gtk.Stack()
        self.stack.set_transition_type(Gtk.StackTransitionType.SLIDE_LEFT_RIGHT)
        self.stack.set_transition_duration(160)
        self.detail.pack_start(self.stack, True, True, 0)

        self.stack.add_named(self._build_list_page(), "list")
        self.stack.add_named(self._build_log_page(), "log")

        self.timer = Gtk.DrawingArea()
        self.timer.set_size_request(-1, TIMER_HEIGHT)
        self.timer.set_no_show_all(True)
        self.timer.connect("draw", self.on_timer_draw)
        frame.pack_end(self.timer, False, False, 0)

        self.connect("size-allocate", self.on_size_allocate)

    def _build_list_page(self):
        page = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        page.set_margin_top(8)

        self.section = Gtk.Label(label="", xalign=0)
        self.section.set_name("popup-section")
        self.section.get_style_context().add_class("dim-label")
        page.pack_start(self.section, False, False, 0)

        scroller = Gtk.ScrolledWindow()
        scroller.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        scroller.set_min_content_height(LIST_HEIGHT)
        scroller.set_max_content_height(LIST_HEIGHT)
        self.listbox = Gtk.ListBox()
        self.listbox.set_name("popup-list")
        self.listbox.set_selection_mode(Gtk.SelectionMode.SINGLE)
        self.listbox.connect("row-selected", self.on_row_selected)
        scroller.add(self.listbox)
        page.pack_start(scroller, True, True, 0)

        self.log_button = Gtk.Button(label="Vis log")
        self.log_button.set_halign(Gtk.Align.START)
        self.log_button.set_sensitive(False)
        self.log_button.connect("clicked", self.on_show_log)
        page.pack_start(self.log_button, False, False, 0)
        return page

    def _build_log_page(self):
        page = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        page.set_margin_top(8)

        head = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
        back = Gtk.Button()
        back.get_style_context().add_class("popup-round")
        back.set_valign(Gtk.Align.CENTER)
        back.set_tooltip_text("Tilbage til listen")
        back.add(
            Gtk.Image.new_from_icon_name(
                "go-previous-symbolic", Gtk.IconSize.MENU
            )
        )
        back.connect("clicked", self.on_back)
        head.pack_start(back, False, False, 0)
        self.log_title = Gtk.Label(label="", xalign=0)
        self.log_title.get_style_context().add_class("dim-label")
        self.log_title.set_ellipsize(Pango.EllipsizeMode.MIDDLE)
        head.pack_start(self.log_title, True, True, 0)
        page.pack_start(head, False, False, 0)

        scroller = Gtk.ScrolledWindow()
        scroller.set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC)
        scroller.set_min_content_height(LOG_HEIGHT)
        scroller.set_max_content_height(LOG_HEIGHT)
        scroller.set_shadow_type(Gtk.ShadowType.IN)
        self.log_view = Gtk.TextView()
        self.log_view.set_name("popup-log")
        self.log_view.set_editable(False)
        self.log_view.set_cursor_visible(False)
        self.log_view.set_left_margin(8)
        self.log_view.set_right_margin(8)
        self.log_view.set_top_margin(6)
        self.log_view.set_bottom_margin(6)
        self.log_view.set_wrap_mode(Gtk.WrapMode.WORD_CHAR)
        scroller.add(self.log_view)
        page.pack_start(scroller, True, True, 0)
        return page

    def list_source(self):
        """Hvad listen skal vise: omgangen hvis der er en, ellers historikken."""
        if self.batch:
            items = []
            for job_id, entry in self.batch.items():
                row = dict(entry)
                row["id"] = job_id
                items.append(row)
            label = "DENNE OMGANG · %d JOBS" % len(items)
        else:
            items = []
            for job_id, entry in (self.jobs or {}).items():
                row = dict(entry)
                row["id"] = job_id
                items.append(row)
            label = "SENESTE · %d GEMTE JOBS" % len(items)
        items.sort(key=lambda r: number(r["id"]), reverse=True)
        return label, items

    def refresh_list(self):
        label, items = self.list_source()
        self.section.set_text(label)
        ids = tuple(item["id"] for item in items)

        if ids == self.list_ids:
            for item in items:
                row = self.rows.get(item["id"])
                if row is not None:
                    row.entry = item
                    self.apply_row(row, item)
            return

        self.list_ids = ids
        wanted = self.selected

        self.rebuilding = True
        for row in self.listbox.get_children():
            self.listbox.remove(row)
            row.destroy()
        self.rows = {}
        for item in items:
            row = self.make_row(item)
            self.rows[item["id"]] = row
            self.listbox.add(row)
        self.listbox.show_all()
        self.rebuilding = False

        if wanted in self.rows:
            self.listbox.select_row(self.rows[wanted])
        else:
            self.on_row_selected(None, None)

    def make_row(self, entry):
        row = Gtk.ListBoxRow()
        row.entry = entry
        row.marker_status = None

        box = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)

        row.marker = Gtk.Box()
        row.marker.set_size_request(18, 16)
        row.marker.set_valign(Gtk.Align.CENTER)
        box.pack_start(row.marker, False, False, 0)

        row.name_label = Gtk.Label(label="", xalign=0)
        row.name_label.get_style_context().add_class("job-name")
        row.name_label.set_ellipsize(Pango.EllipsizeMode.MIDDLE)
        box.pack_start(row.name_label, True, True, 0)

        row.duration_label = Gtk.Label(label="", xalign=1)
        row.duration_label.get_style_context().add_class("dim-label")
        box.pack_end(row.duration_label, False, False, 0)

        row.add(box)
        self.apply_row(row, entry)
        return row

    def apply_row(self, row, entry):
        """Opdaterer en række uden at bygge den om."""
        status = entry.get("status")

        if row.marker_status != status:
            row.marker_status = status
            for child in row.marker.get_children():
                row.marker.remove(child)
                child.destroy()
            if status == "RUNNING":
                marker = Gtk.Spinner()
                marker.set_size_request(16, 16)
                marker.start()
            else:
                glyph, style = MARKS.get(status, MARK_WAIT)
                marker = Gtk.Label(label=glyph)
                marker.get_style_context().add_class(style)
            marker.set_valign(Gtk.Align.CENTER)
            row.marker.pack_start(marker, False, False, 0)
            row.marker.show_all()

        row.name_label.set_text(entry.get("name") or "")

        context = row.get_style_context()
        if status == "FAILED":
            context.add_class("failed")
        else:
            context.remove_class("failed")

        row.duration_label.set_text(duration(entry))

    def on_row_selected(self, _listbox, row):
        if self.rebuilding:
            return
        if row is None:
            self.selected = None
            self.log_button.set_sensitive(False)
            self.log_button.set_label("Vis log")
            return
        self.selected = row.entry["id"]
        self.log_button.set_sensitive(True)
        self.log_button.set_label("Vis log for %s" % self.selected)

    def on_toggle(self, *_args):
        self.expanded = not self.expanded
        if self.expanded:
            self.stop_countdown()
            self.toggle.set_label("Skjul ▴")
            self.refresh_list()
            self.stack.set_visible_child_name("list")
            self.detail.show_all()
            self.revealer.set_reveal_child(True)
        else:
            self.toggle.set_label("Vis alle ▾")
            self.revealer.set_reveal_child(False)
            self.maybe_start_countdown()

    def on_show_log(self, *_args):
        if self.selected is None:
            return
        entry = None
        for row in self.listbox.get_children():
            if row.entry["id"] == self.selected:
                entry = row.entry
                break
        name = (entry or {}).get("name", "")
        self.log_title.set_text("Job %s · %s" % (self.selected, name))
        text = read_log(self.selected)
        if text is None:
            text = "Loggen kunne ikke hentes."
        self.log_view.get_buffer().set_text(text)
        self.stack.set_visible_child_name("log")

    def on_back(self, *_args):
        self.stack.set_visible_child_name("list")

    def set_status(self, kind):
        """kind: 'busy', 'ok', 'fail' eller None."""
        if kind == "busy":
            self.set_status(None)
            self.status.hide()
            self.spinner.show()
            self.spinner.start()
            return

        self.spinner.stop()
        self.spinner.hide()
        self.status.set_kind(kind)
        if kind is None:
            self.status.hide()
        else:
            self.status.show()

    def fade(self, target, after=None):
        self._fade_target = target
        self._fade_after = after
        if self._fade_source is not None:
            GLib.source_remove(self._fade_source)
        self._fade_source = GLib.timeout_add(FADE_STEP_MS, self.fade_tick)

    def fade_tick(self):
        step = float(FADE_STEP_MS) / float(FADE_MS)
        if self._fade_target > self._opacity:
            self._opacity = min(self._fade_target, self._opacity + step)
        else:
            self._opacity = max(self._fade_target, self._opacity - step)
        self.set_opacity(self._opacity)

        if abs(self._opacity - self._fade_target) > 0.001:
            return True

        self._fade_source = None
        after, self._fade_after = self._fade_after, None
        if after is not None:
            after()
        return False

    def show_box(self):
        if self.get_visible():
            if self._fade_target < 1.0:
                self.fade(1.0)
            return
        self._opacity = 0.0
        self.set_opacity(0.0)
        self.show_all()
        self.revealer.set_reveal_child(self.expanded)
        self.fade(1.0)

    def hide_box(self, after=None):
        if not self.get_visible():
            if after is not None:
                after()
            return

        def done():
            self.hide()
            if after is not None:
                after()

        self.fade(0.0, done)

    def on_timer_draw(self, area, cr):
        """Tegner striben, klippet efter boksens nederste hjørner."""
        width = area.get_allocated_width()
        height = area.get_allocated_height()
        if width <= 0 or height <= 0:
            return False

        total = self.frame.get_allocated_height() or height
        radius = max(0.0, min(float(RADIUS - 1), total / 2.0, width / 2.0))
        top = float(height - total)
        bottom = float(height)
        right = float(width)

        cr.new_path()
        cr.move_to(0.0, top)
        cr.line_to(right, top)
        cr.arc(right - radius, bottom - radius, radius, 0.0, math.pi / 2.0)
        cr.arc(radius, bottom - radius, radius, math.pi / 2.0, math.pi)
        cr.close_path()
        cr.clip()

        found, colour = self.get_style_context().lookup_color("theme_fg_color")
        if found:
            cr.set_source_rgba(colour.red, colour.green, colour.blue, 0.12)
        else:
            cr.set_source_rgba(0.5, 0.5, 0.5, 0.25)
        cr.rectangle(0.0, top, right, bottom - top)
        cr.fill()

        cr.set_source_rgb(*TIMER_RGB)
        cr.rectangle(0.0, top, right * self.timer_fraction, bottom - top)
        cr.fill()
        return False

    def start_countdown(self, span):
        self.span = span
        self.deadline = time.monotonic() + span
        self.timer_fraction = 1.0
        self.timer.show()
        self.timer.queue_draw()

    def maybe_start_countdown(self):
        """Lukker kun af sig selv, hvis intet fejlede og boksen er foldet ind."""
        if self.expanded or self.failed_run or self.deadline is not None:
            return
        self.start_countdown(SELFTEST_SECONDS if self.selftest else LINGER_SECONDS)

    def stop_countdown(self):
        self.deadline = None
        self.timer.hide()

    def countdown(self):
        if self.deadline is None:
            return True
        left = self.deadline - time.monotonic()
        if left <= 0:
            self.stop_countdown()
            if self.selftest:
                self.hide_box(Gtk.main_quit)
                return False
            self.set_status(None)
            self.hide_box()
            self.batch = {}
            self.dismissed = set()
            self.list_ids = None
            return True
        self.timer_fraction = max(0.0, min(1.0, left / self.span))
        self.timer.queue_draw()
        return True

    def on_size_allocate(self, *_args):
        display = Gdk.Display.get_default()
        if display is None:
            return
        monitor = None
        if hasattr(display, "get_primary_monitor"):
            monitor = display.get_primary_monitor()
        if monitor is None and display.get_n_monitors() > 0:
            monitor = display.get_monitor(0)
        if monitor is None:
            return

        area = monitor.get_workarea()
        width, height = self.get_size()
        x = area.x + area.width - width - MARGIN
        y = area.y + area.height - height - MARGIN
        if self._position != (x, y):
            self._position = (x, y)
            self.move(x, y)

    def on_close(self, *_args):
        if self.quit_on_close:
            self.hide_box(Gtk.main_quit)
            return
        self.dismissed = set(self.batch.keys())
        self.stop_countdown()
        self.set_status(None)
        self.hide_box()

    def show_selftest(self):
        """Viser boksen én gang og melder om jobadgangen virker."""
        jobs = read_jobs()
        self.jobs = jobs or {}
        self.title_label.set_text("Fremdriftsboks installeret")
        self.show_box()
        self.bar.hide()

        if jobs is None:
            self.current.set_text("Jobadgang: fejlede")
            self.counts.set_text("Tjek sudo-reglen")
            self.set_status("fail")
        else:
            count = len(jobs)
            word = "jobmappe" if count == 1 else "jobmapper"
            self.current.set_text("Jobadgang: OK · %d %s læst" % (count, word))
            self.counts.set_text("")
            self.set_status("ok")
            self.toggle.show()

        self.maybe_start_countdown()

    def tick(self):
        jobs = read_jobs()
        if jobs is None:
            return True
        self.jobs = jobs

        ids = set(jobs)

        if self.seen is None:
            self.seen = set(ids)
            if any(i["status"] in ACTIVE for i in jobs.values()):
                cutoff = time.time() - RECENT_SECONDS
                for job_id, info in jobs.items():
                    if info["status"] in ACTIVE:
                        self.batch.setdefault(job_id, {})
                        continue
                    if number(info["finished"]) >= cutoff:
                        self.batch.setdefault(job_id, {})
        else:
            for job_id in ids - self.seen:
                self.batch.setdefault(job_id, {})
            self.seen |= ids

        for job_id, info in jobs.items():
            if info["status"] in ACTIVE:
                self.batch.setdefault(job_id, {})

        for job_id, entry in self.batch.items():
            info = jobs.get(job_id)
            if info is not None:
                entry.update(info)
            else:
                entry.setdefault("name", "Job ID: %s" % job_id)
                if entry.get("status") in ACTIVE or "status" not in entry:
                    entry["status"] = "DONE"

        if not self.batch:
            self.dismissed = set()
            return True

        total = len(self.batch)
        done = sum(1 for e in self.batch.values() if e["status"] == "DONE")
        failed = sum(1 for e in self.batch.values() if e["status"] == "FAILED")
        settled = done + failed
        running = [e for e in self.batch.values() if e["status"] == "RUNNING"]

        self.bar.set_fraction(settled / total)

        if running:
            self.current.set_text(
                "%d af %d · %s" % (settled + 1, total, running[0]["name"])
            )
        elif settled >= total:
            if total == 1:
                only = list(self.batch.values())[0]
                word = "fejlet" if only["status"] == "FAILED" else "gennemført"
                self.current.set_text("%s · %s" % (only["name"], word))
            else:
                self.current.set_text("Alle %d jobs er kørt" % total)
        else:
            self.current.set_text("%d af %d · Venter …" % (settled, total))

        summary = "✓ %d gennemført" % done
        if failed:
            summary += "   ✗ %d fejlet" % failed
        self.counts.set_text(summary)

        if not self.get_visible() and not set(self.batch) <= self.dismissed:
            self.show_box()
        self.bar.show()
        self.toggle.show()
        if self.expanded:
            self.refresh_list()

        if settled < total:
            self.failed_run = False
            self.stop_countdown()
            self.set_status("busy")
        else:
            self.set_status("fail" if failed else "ok")
            self.failed_run = bool(failed)
            if self.failed_run:
                self.stop_countdown()
            else:
                self.maybe_start_countdown()
        return True

def main():
    global DEMO
    selftest = "--selftest" in sys.argv[1:]
    demo = "--demo" in sys.argv[1:]
    if demo:
        DEMO = Demo()

    lock = None
    if not selftest and not demo:
        lock = single_instance()
    Popup(selftest=selftest, demo=demo)
    Gtk.main()
    if lock is not None:
        lock.close()

if __name__ == "__main__":
    main()
GUIEOF

chmod 0755 "$GUI"

#----------------------------------------------------------------
# 4. Start automatisk, når administratoren logger ind
#    Autostart-posten lægges hos admin-brugeren selv.
#----------------------------------------------------------------
SAFE_TITLE=$(printf '%s' "$TITLE" | tr --delete '"')

mkdir --parents "$AUTOSTART_DIR"
cat > "$AUTOSTART_FILE" <<AUTOEOF
[Desktop Entry]
Type=Application
Name=OS2borgerPC jobfremdrift
Comment=Viser fremdrift for jobs fra admin-sitet
Exec=env "OS2BORGERPC_PROGRESS_TITLE=$SAFE_TITLE" $GUI
Terminal=false
NoDisplay=true
X-GNOME-Autostart-enabled=true
X-GNOME-Autostart-Delay=5
AUTOEOF

chown "$ADMIN_USER": "$ADMIN_HOME/.config" "$AUTOSTART_DIR" "$AUTOSTART_FILE" 2>/dev/null || true
chmod 0644 "$AUTOSTART_FILE"

#----------------------------------------------------------------
# 5. Start med det samme, hvis administratoren allerede er logget ind
#    Med flueben i CONFIRM vises boksen først én gang som bekræftelse, og
#    der ventes, til den har lukket sig selv, så de to ikke overlapper.
#----------------------------------------------------------------
stop_running

ADMIN_UID=$(id --user "$ADMIN_USER")
FOUND_SESSION=
for session in $(loginctl list-sessions --no-legend 2>/dev/null | awk '{print $1}'); do
    session_user=$(loginctl show-session "$session" --property=Name --value 2>/dev/null)
    session_display=$(loginctl show-session "$session" --property=Display --value 2>/dev/null)
    if [ "$session_user" = "$ADMIN_USER" ] && [ -n "$session_display" ]; then
        FOUND_SESSION=1

        case "$CONFIRM" in
            False|false|0|no|No|"") : ;;
            *)
                runuser --user "$ADMIN_USER" -- \
                    env DISPLAY="$session_display" \
                        XDG_RUNTIME_DIR="/run/user/$ADMIN_UID" \
                        "$GUI" --selftest >/dev/null 2>&1 &
                sleep 15
                ;;
        esac

        runuser --user "$ADMIN_USER" -- \
            env DISPLAY="$session_display" \
                XDG_RUNTIME_DIR="/run/user/$ADMIN_UID" \
                OS2BORGERPC_PROGRESS_TITLE="$SAFE_TITLE" \
                "$GUI" >/dev/null 2>&1 &
        break
    fi
done

if [ -z "$FOUND_SESSION" ]; then
    echo "Ingen aktiv skrivebordssession for '$ADMIN_USER'."
    echo "Boksen starter, næste gang brugeren logger ind."
fi

echo "Fremdriftsvisningen er installeret."
echo "Den starter automatisk ved login som '$ADMIN_USER'."
