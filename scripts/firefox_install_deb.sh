#! /usr/bin/env sh

# SYNOPSIS
#    firefox_install_deb.sh [INSTALL] [HOMEPAGE]
#
# DESCRIPTION
#    Installerer Firefox som deb-pakke fra Mozillas eget APT-arkiv, fjerner
#    snap-udgaven, låser browseren ned med politikker og sætter den som
#    standardbrowser for maskinen og for borgerbrugeren.
#
#    Inputparametre:
#    1: INSTALL   Aktivér. Alt andet end True afinstallerer Firefox igen.
#    2: HOMEPAGE  Startside. Flere adskilles med komma - den første bliver
#                 forsiden, resten åbnes som faner ved opstart.
#                 Tom betyder https://borger.dk
#
# Author: lsp@billund.dk

set -ex

if get_os2borgerpc_config os2_product | grep --quiet kiosk; then
  echo "Dette script er ikke designet til at blive anvendt på en kiosk-maskine."
  exit 1
fi

INSTALL="$1"
HOMEPAGE_INPUT="$2"

export DEBIAN_FRONTEND=noninteractive

PACKAGE="firefox"
DEFAULT_HOMEPAGE="https://borger.dk"
LANGUAGE_PACKAGE="firefox-l10n-da"
KEYRING="/etc/apt/keyrings/packages.mozilla.org.asc"
SOURCES="/etc/apt/sources.list.d/mozilla.list"
PREFERENCES="/etc/apt/preferences.d/mozilla"
POLICY="/etc/firefox/policies/policies.json"
KEY_FINGERPRINT="35BAA0B33E9EB396F59CA838C0BA5CE6DC6315A3"
CITIZEN_USER="user"
EXTENSION_DIR="/usr/local/share/os2borgerpc/firefox"
BROWSER_DESKTOP_FILE="firefox.desktop"
SNAP_DESKTOP_FILE="firefox_firefox.desktop"
SHORTCUT_NAME="Web browser"
DOCK_OVERRIDE="/usr/share/glib-2.0/schemas/99_os2borgerpc-firefox.gschema.override"
MIME_TYPES="text/html application/xhtml+xml x-scheme-handler/http x-scheme-handler/https x-scheme-handler/about x-scheme-handler/unknown"

#----------------------------------------------------------------
# 1. Skrivebordsmappen
#    Navnet følger sproget og slås op hos brugeren selv. LANG er tom i
#    lightdm, så den sættes først fra /etc/default/locale.
#----------------------------------------------------------------
export "$(grep LANG= /etc/default/locale | tr --delete '"')"
runuser --user user xdg-user-dirs-update || true
DESKTOP=$(basename "$(runuser --user user xdg-user-dir DESKTOP 2> /dev/null || echo Skrivebord)")
CITIZEN_DESKTOP_FILE="/home/.skjult/$DESKTOP/firefox.desktop"

#----------------------------------------------------------------
# 2. Vent på netværket
#    Et kortvarigt udfald på trådløst net ville ellers vælte installationen.
#----------------------------------------------------------------
NETWORK_ATTEMPTS=12
NETWORK_WAIT=5

wait_for_network() {
  ATTEMPT=1
  while [ "$ATTEMPT" -le "$NETWORK_ATTEMPTS" ]; do
    if wget --quiet --spider --timeout=10 --tries=1 \
      https://packages.mozilla.org/apt/repo-signing-key.gpg 2> /dev/null; then
      return 0
    fi
    echo "Afventer netværksforbindelse ($ATTEMPT af $NETWORK_ATTEMPTS) ..."
    sleep "$NETWORK_WAIT"
    ATTEMPT=$((ATTEMPT + 1))
  done
  return 1
}

#----------------------------------------------------------------
# 3. Startsider
#    Flere adskilles med komma. Adresserne ender i en JSON-streng, så en
#    adresse med anførselstegn ville bryde filen og slå alle politikker fra.
#----------------------------------------------------------------
url_is_valid() {
  CANDIDATE="$1"

  case "$CANDIDATE" in
    http://* | https://*) ;;
    *) return 1 ;;
  esac

  case "$CANDIDATE" in
    *'"'* | *'\'* | *[[:space:]]*) return 1 ;;
  esac

  CANDIDATE_HOST=${CANDIDATE#*://}
  CANDIDATE_HOST=${CANDIDATE_HOST%%/*}
  CANDIDATE_HOST=${CANDIDATE_HOST%%\?*}
  CANDIDATE_HOST=${CANDIDATE_HOST%%#*}
  case "$CANDIDATE_HOST" in
    '') return 1 ;;
    localhost | localhost:*) ;;
    *.*) ;;
    *) return 1 ;;
  esac

  return 0
}

build_homepages() {
  HOMEPAGE=""
  ADDITIONAL=""
  REMAINDER="$HOMEPAGE_INPUT"

  while [ -n "$REMAINDER" ]; do
    case "$REMAINDER" in
      *,*)
        ENTRY=${REMAINDER%%,*}
        REMAINDER=${REMAINDER#*,}
        ;;
      *)
        ENTRY=$REMAINDER
        REMAINDER=""
        ;;
    esac

    ENTRY=$(printf '%s' "$ENTRY" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
    [ -n "$ENTRY" ] || continue

    if ! url_is_valid "$ENTRY"; then
      echo "Advarsel: \"$ENTRY\" er sprunget over."
      echo "En startside skal begynde med https:// eller http:// og have et værtsnavn."
      continue
    fi

    if [ -z "$HOMEPAGE" ]; then
      HOMEPAGE="$ENTRY"
      echo "Forside: $ENTRY"
    else
      if [ -n "$ADDITIONAL" ]; then
        ADDITIONAL="$ADDITIONAL, "
      fi
      ADDITIONAL="$ADDITIONAL\"$ENTRY\""
      echo "Ekstra fane: $ENTRY"
    fi
  done

  if [ -z "$HOMEPAGE" ]; then
    HOMEPAGE="$DEFAULT_HOMEPAGE"
    ADDITIONAL=""
    echo "Forside: $HOMEPAGE"
  fi
}

#----------------------------------------------------------------
# 4. Politikker, der låser browseren ned
#    Firefox læser kun én policy-fil, så startsiden er en parameter her.
#    Politikkerne er dokumenteret på https://mozilla.github.io/policy-templates/
#----------------------------------------------------------------
setup_policies() {

  build_homepages

  mkdir --parents "$(dirname "$POLICY")"

  cat > "$POLICY" << END
{
  "policies": {
    "AppAutoUpdate": false,
    "AutofillAddressEnabled": false,
    "AutofillCreditCardEnabled": false,
    "BlockAboutAddons": true,
    "BlockAboutConfig": true,
    "BlockAboutProfiles": true,
    "BlockAboutSupport": true,
    "DisableAppUpdate": true,
    "DisableDeveloperTools": true,
    "DisableFirefoxAccounts": true,
    "DisableFirefoxStudies": true,
    "DisableFormHistory": true,
    "DisablePocket": true,
    "DisableProfileImport": true,
    "DisableProfileRefresh": true,
    "DisableSafeMode": true,
    "DisableSetDesktopBackground": true,
    "DisableTelemetry": true,
    "DontCheckDefaultBrowser": true,
    "ExtensionSettings": {
      "*": {
        "installation_mode": "blocked"
      }
    },
    "FirefoxHome": {
      "Highlights": false,
      "Locked": true,
      "Pocket": false,
      "Search": true,
      "SponsoredPocket": false,
      "SponsoredTopSites": false,
      "TopSites": false
    },
    "Homepage": {
      "Additional": [$ADDITIONAL],
      "Locked": true,
      "StartPage": "homepage",
      "URL": "$HOMEPAGE"
    },
    "NoDefaultBookmarks": true,
    "OfferToSaveLogins": false,
    "OverrideFirstRunPage": "",
    "OverridePostUpdatePage": "",
    "PasswordManagerEnabled": false,
    "Preferences": {
      "browser.aboutwelcome.enabled": {
        "Status": "locked",
        "Value": false
      },
      "browser.translations.automaticallyPopup": {
        "Status": "locked",
        "Value": false
      },
      "pref.advanced.proxies.disable_button.connection_settings": {
        "Status": "locked",
        "Value": true
      },
      "pref.browser.homepage.disable_button.bookmark_page": {
        "Status": "locked",
        "Value": true
      },
      "pref.browser.homepage.disable_button.current_page": {
        "Status": "locked",
        "Value": true
      },
      "pref.browser.homepage.disable_button.restore_default": {
        "Status": "locked",
        "Value": true
      },
      "pref.downloads.disable_button.edit_actions": {
        "Status": "locked",
        "Value": true
      },
      "pref.general.disable_button.default_browser": {
        "Status": "locked",
        "Value": true
      },
      "pref.privacy.disable_button.cookie_exceptions": {
        "Status": "locked",
        "Value": true
      },
      "pref.privacy.disable_button.tracking_protection_exceptions": {
        "Status": "locked",
        "Value": true
      },
      "pref.privacy.disable_button.view_cookies": {
        "Status": "locked",
        "Value": true
      },
      "pref.privacy.disable_button.view_passwords": {
        "Status": "locked",
        "Value": true
      },
      "pref.privacy.disable_button.view_passwords_exceptions": {
        "Status": "locked",
        "Value": true
      }
    },
    "PrimaryPassword": false,
    "SanitizeOnShutdown": true,
    "SkipTermsOfUse": true,
    "ShowHomeButton": true,
    "UserMessaging": {
      "ExtensionRecommendations": false,
      "FeatureRecommendations": false,
      "MoreFromMozilla": false,
      "SkipOnboarding": true,
      "WhatsNew": false
    }
  }
}
END
}

#----------------------------------------------------------------
# 5. Oprydning efter snap-udgaven
#    Genveje i skabelonen peger på /snap/bin/firefox, som ikke findes mere.
#    Deb-pakken lægger selv en ny genvej, så her ryddes der kun op.
#----------------------------------------------------------------
cleanup_stale_shortcuts() {
  rm --force \
    /home/.skjult/.local/share/applications/firefox*.desktop \
    /home/.skjult/"$DESKTOP"/firefox*.desktop \
    /home/.skjult/.config/autostart/firefox*.desktop

  rm --force /usr/local/bin/firefox-log

  rm --force --recursive "$EXTENSION_DIR"

  update-desktop-database /usr/share/applications 2> /dev/null || true
}

#----------------------------------------------------------------
# 6. Genvej på borgerens skrivebord
#    Lægges i skabelonen /home/.skjult, som kopieres ud ved hver session.
#----------------------------------------------------------------
add_citizen_desktop_shortcut() {
  mkdir --parents "$(dirname "$CITIZEN_DESKTOP_FILE")"

  cat > "$CITIZEN_DESKTOP_FILE" << END
[Desktop Entry]
Version=1.0
Type=Application
Name=$SHORTCUT_NAME
Comment=Internet
Icon=firefox
Exec=/usr/bin/firefox %u
Terminal=false
Categories=Network;WebBrowser;
END

  chmod 0755 "$CITIZEN_DESKTOP_FILE"
}

#----------------------------------------------------------------
# 7. Ikonet på proceslinjen
#    Docken peger som standard på snap-genvejen, der ikke findes mere. Både
#    systemets standardværdi og hver brugers egen liste skal rettes, og på
#    BorgerPC er nøglen låst i dconf, så kildefilen til databasen rettes med.
#----------------------------------------------------------------

set_dock_favorites() {
  TARGET_USER="$1"
  TARGET_HOME="$2"
  MODE="$3"

  [ -d "$TARGET_HOME" ] || return 0
  id "$TARGET_USER" > /dev/null 2>&1 || return 0

  TARGET_BUS="/run/user/$(id --user "$TARGET_USER")/bus"

  if [ -S "$TARGET_BUS" ] && [ "$TARGET_HOME" != "/home/.skjult" ]; then
    BUS_ENV="DBUS_SESSION_BUS_ADDRESS=unix:path=$TARGET_BUS"
  else
    BUS_ENV="DBUS_SESSION_BUS_ADDRESS="
  fi

  # shellcheck disable=SC2086
  CURRENT=$(runuser --user "$TARGET_USER" -- env HOME="$TARGET_HOME" $BUS_ENV \
    dconf read /org/gnome/shell/favorite-apps 2> /dev/null)

  [ -n "$CURRENT" ] || return 0

  if [ "$MODE" = "remove" ]; then
    NEW=$(printf '%s' "$CURRENT" \
      | sed "s/'$BROWSER_DESKTOP_FILE', //" \
      | sed "s/, '$BROWSER_DESKTOP_FILE'//" \
      | sed "s/'$BROWSER_DESKTOP_FILE'//")
  else
    NEW=$(printf '%s' "$CURRENT" | sed "s/'firefox_firefox.desktop'/'$BROWSER_DESKTOP_FILE'/")
    if ! printf '%s' "$NEW" | grep --quiet "'$BROWSER_DESKTOP_FILE'"; then
      NEW=$(printf '%s' "$NEW" | sed "s/^\[/['$BROWSER_DESKTOP_FILE', /" | sed "s/, \]$/]/")
    fi
  fi

  [ "$NEW" = "$CURRENT" ] && return 0

  # shellcheck disable=SC2086
  runuser --user "$TARGET_USER" -- env HOME="$TARGET_HOME" $BUS_ENV \
    dconf write /org/gnome/shell/favorite-apps "$NEW" \
    || echo "Proceslinjen for $TARGET_USER kunne ikke ændres direkte - nøglen er låst."
}

update_all_dock_favorites() {
  MODE="$1"

  set_dock_favorites "$CITIZEN_USER" /home/.skjult "$MODE"

  for TARGET_HOME in /home/*; do
    [ -d "$TARGET_HOME" ] || continue
    TARGET_USER=$(stat --format=%U "$TARGET_HOME" 2> /dev/null)
    [ -n "$TARGET_USER" ] || continue
    [ "$TARGET_USER" = "root" ] && continue
    set_dock_favorites "$TARGET_USER" "$TARGET_HOME" "$MODE"
  done
}

fix_dock_in_dconf_db() {
  DB_CHANGED=0

  for DB_SOURCE in /etc/dconf/db/*.d/*; do
    [ -f "$DB_SOURCE" ] || continue
    if grep --quiet "$SNAP_DESKTOP_FILE" "$DB_SOURCE"; then
      sed --in-place "s/$SNAP_DESKTOP_FILE/$BROWSER_DESKTOP_FILE/g" "$DB_SOURCE"
      echo "Rettede proceslinjen i $DB_SOURCE"
      DB_CHANGED=1
    fi
  done

  if [ "$DB_CHANGED" = 1 ]; then
    dconf update
  fi
}

add_to_dock() {
  fix_dock_in_dconf_db

  CURRENT_FAVORITES=$(gsettings get org.gnome.shell favorite-apps 2> /dev/null || echo "[]")
  NEW_FAVORITES=$(printf '%s' "$CURRENT_FAVORITES" | sed "s/'firefox_firefox.desktop'/'$BROWSER_DESKTOP_FILE'/")

  if ! printf '%s' "$NEW_FAVORITES" | grep --quiet "'$BROWSER_DESKTOP_FILE'"; then
    NEW_FAVORITES=$(printf '%s' "$NEW_FAVORITES" | sed "s/^\[/['$BROWSER_DESKTOP_FILE', /" | sed "s/, \]$/]/")
  fi

  cat > "$DOCK_OVERRIDE" << END
[org.gnome.shell]
favorite-apps=$NEW_FAVORITES
END

  glib-compile-schemas /usr/share/glib-2.0/schemas/

  update_all_dock_favorites add
}

#----------------------------------------------------------------
# 8. Maksimeret vindue
#    Firefox husker vinduets tilstand i profilen. En profil i skabelonen med
#    "maximized" giver derfor et maksimeret vindue hver session.
#----------------------------------------------------------------
setup_maximized_profile() {
  SKEL_FIREFOX_DIR=/home/.skjult/.mozilla/firefox
  PROFILE_NAME=borgerpc.default

  mkdir --parents "$SKEL_FIREFOX_DIR/$PROFILE_NAME"

  cat > "$SKEL_FIREFOX_DIR/profiles.ini" << END
[Profile0]
Name=default
IsRelative=1
Path=$PROFILE_NAME
Default=1

[General]
StartWithLastProfile=1
Version=2
END

  cat > "$SKEL_FIREFOX_DIR/$PROFILE_NAME/xulstore.json" << END
{"chrome://browser/content/browser.xhtml":{"main-window":{"screenX":"0","screenY":"0","width":"1600","height":"900","sizemode":"maximized"}}}
END

  chown --recursive user:user /home/.skjult/.mozilla
}

#----------------------------------------------------------------
# 9. Standardbrowser
#    xdg-mime fletter ind i en eksisterende mimeapps.list, så andre
#    standardprogrammer bevares. Sættes både for maskinen og i skabelonen.
#----------------------------------------------------------------
set_as_default_browser() {
  # shellcheck disable=SC2086
  XDG_CONFIG_HOME=/etc/xdg xdg-mime default "$BROWSER_DESKTOP_FILE" $MIME_TYPES

  mkdir --parents /home/.skjult/.config
  # shellcheck disable=SC2086
  XDG_CONFIG_HOME=/home/.skjult/.config xdg-mime default "$BROWSER_DESKTOP_FILE" $MIME_TYPES
  chown user:user /home/.skjult/.config/mimeapps.list || true

  if [ -x /usr/bin/firefox ]; then
    update-alternatives --install /usr/bin/x-www-browser x-www-browser /usr/bin/firefox 200
    update-alternatives --set x-www-browser /usr/bin/firefox
    update-alternatives --install /usr/bin/gnome-www-browser gnome-www-browser /usr/bin/firefox 200
    update-alternatives --set gnome-www-browser /usr/bin/firefox
  fi
}

#----------------------------------------------------------------
# 10. Installationen
#    Nøglens fingeraftryk kontrolleres. Mozillas arkiv får prioritet 1000 og
#    Ubuntus firefox-pakker -1, så en opdatering ikke kan trække snap tilbage.
#----------------------------------------------------------------
if [ "$INSTALL" = "True" ]; then

  if ! wait_for_network; then
    echo "Fejl: packages.mozilla.org kunne ikke nås inden for et minut."
    echo "Tjek maskinens netværksforbindelse og kør scriptet igen."
    exit 1
  fi

  install --directory --mode=0755 /etc/apt/keyrings
  wget --quiet --tries=5 --timeout=20 --waitretry=5 --retry-connrefused \
    https://packages.mozilla.org/apt/repo-signing-key.gpg \
    --output-document=- > "$KEYRING"

  FOUND_FINGERPRINT=$(gpg --dry-run --quiet --import --import-options import-show "$KEYRING" \
    | awk '/pub/{getline; gsub(/^ +| +$/, ""); print}')

  if [ "$FOUND_FINGERPRINT" != "$KEY_FINGERPRINT" ]; then
    rm --force "$KEYRING"
    echo "Fejl: Fingeraftrykket på Mozillas arkivnøgle stemmer ikke."
    echo "Forventet $KEY_FINGERPRINT, fandt $FOUND_FINGERPRINT. Installationen er afbrudt."
    exit 1
  fi

  echo "deb [signed-by=$KEYRING] https://packages.mozilla.org/apt mozilla main" > "$SOURCES"

  cat > "$PREFERENCES" << END
Package: *
Pin: origin packages.mozilla.org
Pin-Priority: 1000

Package: firefox*
Pin: release o=Ubuntu
Pin-Priority: -1
END

  apt-get -o Acquire::Retries=3 update --assume-yes
  apt-get -o Acquire::Retries=3 install --assume-yes --fix-broken

  if dpkg-query --show --showformat='${Version}' firefox 2> /dev/null | grep --quiet 'snap'; then
    apt-get remove --assume-yes firefox
  fi

  if command -v snap > /dev/null && snap list firefox > /dev/null 2>&1; then
    snap remove --purge firefox
  fi

  apt-get -o Acquire::Retries=3 install --assume-yes $PACKAGE

  apt-get -o Acquire::Retries=3 install --assume-yes $LANGUAGE_PACKAGE \
    || echo "Advarsel: Sprogpakken $LANGUAGE_PACKAGE kunne ikke installeres. Firefox kører på engelsk."

  cleanup_stale_shortcuts
  add_citizen_desktop_shortcut
  add_to_dock
  set_as_default_browser
  setup_maximized_profile
  setup_policies

else

#----------------------------------------------------------------
# 11. Afinstallation
#    Arkiv, spærring og politikker ryddes med, så maskinen kan få Ubuntus egen
#    firefox-pakke igen. Standardbrowseren gives tilbage til Chrome.
#----------------------------------------------------------------

  apt-get remove --assume-yes $PACKAGE

  rm --force --recursive "$CITIZEN_DESKTOP_FILE" "$DOCK_OVERRIDE" \
    /home/.skjult/.mozilla/firefox "$EXTENSION_DIR"
  glib-compile-schemas /usr/share/glib-2.0/schemas/
  update_all_dock_favorites remove

  update-alternatives --remove x-www-browser /usr/bin/firefox || true
  update-alternatives --remove gnome-www-browser /usr/bin/firefox || true

  if [ -f /usr/share/applications/google-chrome.desktop ]; then
    # shellcheck disable=SC2086
    XDG_CONFIG_HOME=/etc/xdg xdg-mime default google-chrome.desktop $MIME_TYPES
    # shellcheck disable=SC2086
    XDG_CONFIG_HOME=/home/.skjult/.config xdg-mime default google-chrome.desktop $MIME_TYPES
  fi

  rm --force "$SOURCES" "$PREFERENCES" "$KEYRING" "$POLICY"
  apt-get update --assume-yes

fi
