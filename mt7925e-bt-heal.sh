#!/usr/bin/env bash
# mt7925e-bt-heal.sh - Script to fix MT7925e Bluetooth by reloading kernel modules.

set -e

CONFIG_FILE="/etc/mt7925e-bt-heal.conf"
FAILED_MARK="/run/mt7925e-bt-heal.failed" # /run is emptied at every boot
MIN_RELOAD_WAIT=15                        # the card needs time to load its firmware after a reload

say() {
    echo "MT7925e-BT-Heal: $*"
}

usage() {
    echo "Usage: ${0##*/} [--install|--uninstall|--logs]"
    echo "  No arguments: Perform Bluetooth fix now (reload modules if needed)."
    echo "  --install   : Install and enable mt7925e-bt-heal service (runs fix at boot and after resume)."
    echo "  --uninstall : Disable service and remove installed files."
    echo "  --logs      : Show recent journal logs from mt7925e-bt-heal service."
}

# Read settings line by line instead of running the file as a script,
# so a typo costs one setting and not the whole tool.
load_config() {
    local line key value
    if [[ -f "$CONFIG_FILE" ]]; then
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="${line%%#*}"
            line="${line//[[:space:]\"\']/}"
            [[ -n "$line" ]] || continue
            key="${line%%=*}"
            value="${line#*=}"
            case "$line" in
                REMOVE_WIFI=*)  REMOVE_WIFI="$value" ;;
                WAIT_SECONDS=*) WAIT_SECONDS="$value" ;;
                *) say "Ignoring unknown setting '$key' in $CONFIG_FILE." ;;
            esac
        done < "$CONFIG_FILE"
    fi

    : "${REMOVE_WIFI:=1}"   # 1 (default): reload the mt7925e Wi-Fi module as well; 0: only reload btusb
    : "${WAIT_SECONDS:=10}" # seconds to wait for a working adapter before reloading modules

    case "${REMOVE_WIFI,,}" in
        1|yes|true|on)  REMOVE_WIFI=1 ;;
        0|no|false|off) REMOVE_WIFI=0 ;;
        *)
            say "Invalid REMOVE_WIFI='$REMOVE_WIFI' in $CONFIG_FILE, using 1."
            REMOVE_WIFI=1
            ;;
    esac
    if [[ "$WAIT_SECONDS" =~ ^[0-9]{1,4}$ ]]; then
        WAIT_SECONDS=$((10#$WAIT_SECONDS)) # 08 means 8, not a broken octal number
    else
        say "Invalid WAIT_SECONDS='$WAIT_SECONDS' in $CONFIG_FILE, using 10."
        WAIT_SECONDS=10
    fi
}

# Is there a PCI card in this machine that the mt7925e driver handles?
card_present() {
    local dev
    for dev in /sys/bus/pci/devices/*; do
        [[ "$(cat "$dev/vendor" 2>/dev/null)" == 0x14c3 ]] || continue
        case "$(cat "$dev/device" 2>/dev/null)" in
            0x7925|0x0717) return 0 ;;
        esac
        # Covers newer cards that share the driver
        if modprobe -R "$(cat "$dev/modalias" 2>/dev/null)" 2>/dev/null | grep -qx mt7925e; then
            return 0
        fi
    done
    return 1
}

# A plugged-in dongle says nothing about the built-in card. Only skip an adapter
# when it sits in an external port and isn't from a vendor that makes these cards.
is_dongle() {
    local usb
    usb="$(readlink -f "/sys/class/bluetooth/$1/device")/.."
    [[ "$(cat "$usb/removable" 2>/dev/null)" == removable ]] || return 1
    case "$(cat "$usb/idVendor" 2>/dev/null)" in
        0e8d|0489|13d3|2c7c) return 1 ;;
    esac
    return 0
}

# Sets BT_STATE:
#   missing - the kernel doesn't list the card's adapter
#   dead    - it's listed, but never finished starting up
#   unknown - it's listed, but the Bluetooth service isn't there to ask
#   ok      - it's listed and the Bluetooth service can use it
# The kernel lists an adapter before starting it and keeps it listed if that
# fails. BlueZ only picks it up once startup has succeeded.
check_bt() {
    local path name objects="" asked=0
    BT_STATE=missing
    for path in /sys/class/bluetooth/hci*; do
        name="${path##*/}"
        [[ -e "$path" && "$name" =~ ^hci[0-9]+$ ]] || continue
        is_dongle "$name" && continue
        if [[ $asked -eq 0 ]]; then
            asked=1
            if systemctl is-active --quiet bluetooth.service; then
                objects="$(busctl --system --timeout=5 call org.bluez / \
                    org.freedesktop.DBus.ObjectManager GetManagedObjects 2>/dev/null)" || objects=""
            fi
        fi
        if [[ -z "$objects" ]]; then
            BT_STATE=unknown
        elif [[ "$objects" == *"\"/org/bluez/$name\" "* ]]; then
            BT_STATE=ok
            return
        else
            BT_STATE=dead
        fi
    done
}

# Wait up to $1 seconds for a working adapter. An adapter we can't ask about
# counts once the time is up.
wait_for_bt() {
    local end=$((SECONDS + $1))
    while true; do
        check_bt
        [[ "$BT_STATE" == ok ]] && return 0
        ((SECONDS < end)) || break
        sleep 1
    done
    [[ "$BT_STATE" == unknown ]]
}

# After resume the old adapter can still be listed for a moment before it drops
# off, so look a second time before believing it.
bt_works() {
    wait_for_bt "$1" || return 1
    sleep 3
    wait_for_bt "$1"
}

bluetooth_turned_off() {
    systemctl is-active --quiet bluetooth.service && return 1
    case "$(systemctl is-enabled bluetooth.service 2>/dev/null)" in
        disabled|masked*) return 0 ;;
    esac
    return 1
}

do_install() {
    local target=/usr/bin/mt7925e-bt-heal.sh
    say "Installing service and enabling automatic fix..."
    # Image-based distros (Silverblue, Bazzite...) have a read-only /usr but a writable /usr/local
    [[ -w /usr/bin ]] || target=/usr/local/bin/mt7925e-bt-heal.sh
    if ! [[ "$0" -ef "$target" ]]; then
        install -D -m 755 "$0" "$target"
    fi
    # Install systemd service unit
    sed "s|^ExecStart=.*|ExecStart=$target|" > /etc/systemd/system/mt7925e-bt-heal.service << 'EOF'
[Unit]
Description=MT7925e Bluetooth Heal Service
Documentation=https://github.com/moolooite/mt7925e-bt-heal
After=bluetooth.service

[Service]
Type=oneshot
Environment=MT7925E_BT_HEAL_AUTO=1
ExecStart=/usr/bin/mt7925e-bt-heal.sh

[Install]
WantedBy=multi-user.target
EOF
    # Run the fix after resume: a systemd sleep hook, or a small service where /usr is read-only
    if [[ -w /usr/lib/systemd ]]; then
        install -D -m 755 /dev/null "/usr/lib/systemd/system-sleep/mt7925e-bt-heal"
        cat > "/usr/lib/systemd/system-sleep/mt7925e-bt-heal" << 'EOF'
#!/bin/bash
# /usr/lib/systemd/system-sleep/mt7925e-bt-heal
# Called by systemd-sleep on suspend/resume. We only act on "post" (after resume).
# Runs the fix through the service so it shows up in the service's logs.
if [ "$1" = "post" ]; then
    systemctl start --no-block mt7925e-bt-heal.service
fi
EOF
    else
        cat > /etc/systemd/system/mt7925e-bt-heal-resume.service << 'EOF'
[Unit]
Description=Run MT7925e Bluetooth Heal after resume
Documentation=https://github.com/moolooite/mt7925e-bt-heal
After=suspend.target hibernate.target hybrid-sleep.target suspend-then-hibernate.target

[Service]
Type=oneshot
ExecStart=systemctl start --no-block mt7925e-bt-heal.service

[Install]
WantedBy=suspend.target hibernate.target hybrid-sleep.target suspend-then-hibernate.target
EOF
    fi
    # Create config file, but keep an existing one so settings survive a reinstall
    if [[ -f "$CONFIG_FILE" ]]; then
        say "Keeping existing $CONFIG_FILE."
    else
        cat > "$CONFIG_FILE" << 'EOF'
# Configuration for MT7925e-BT-Heal
# Set REMOVE_WIFI=0 to avoid reloading Wi-Fi module (mt7925e) if you prefer
REMOVE_WIFI=1
# Seconds to wait for a working Bluetooth adapter before reloading modules
WAIT_SECONDS=10
EOF
    fi
    systemctl daemon-reload
    systemctl enable mt7925e-bt-heal.service
    if [[ -f /etc/systemd/system/mt7925e-bt-heal-resume.service ]]; then
        systemctl enable mt7925e-bt-heal-resume.service
    fi
    say "Installation complete. Service enabled at boot and on resume."

    if ! card_present; then
        say "Warning: no MT7925e card found in this machine, so the service won't do anything."
        return
    fi
    say "Checking Bluetooth now. This can take a minute, and Wi-Fi may drop briefly."
    rm -f /run/mt7925e-bt-heal.failed
    if systemctl start mt7925e-bt-heal.service; then
        say "Check finished. See the result with: sudo $target --logs"
    else
        say "Installed, but Bluetooth isn't working yet. See why with: sudo $target --logs"
        say "Shutting down fully and starting again may help."
    fi
}

do_uninstall() {
    local unit
    say "Removing service and associated files..."
    for unit in mt7925e-bt-heal.service mt7925e-bt-heal-resume.service; do
        systemctl stop "$unit" 2>/dev/null || true
        systemctl disable "$unit" 2>/dev/null || true
        systemctl reset-failed "$unit" 2>/dev/null || true
    done
    rm -f /etc/systemd/system/mt7925e-bt-heal.service
    rm -f /etc/systemd/system/mt7925e-bt-heal-resume.service
    rm -f /usr/lib/systemd/system-sleep/mt7925e-bt-heal
    rm -f /usr/bin/mt7925e-bt-heal.sh
    rm -f /usr/local/bin/mt7925e-bt-heal.sh
    rm -f /run/mt7925e-bt-heal.failed
    systemctl daemon-reload
    say "Uninstallation complete. (Note: $CONFIG_FILE not removed.)"
}

do_heal() {
    local reload_wait
    load_config

    if ! card_present; then
        say "No MT7925e card found. Nothing to do."
        return 0
    fi
    if bluetooth_turned_off; then
        say "bluetooth.service is disabled, so Bluetooth looks turned off on purpose. Nothing to do."
        say "To turn it on: sudo systemctl enable --now bluetooth.service"
        return 0
    fi

    if bt_works "$WAIT_SECONDS"; then
        rm -f /run/mt7925e-bt-heal.failed
        if [[ "$BT_STATE" == ok ]]; then
            say "Bluetooth adapter is working. No action needed."
        else
            say "Bluetooth adapter is present, but the Bluetooth service isn't answering, so it can't be checked further. No action taken."
        fi
        return 0
    fi

    # An adapter that's switched off in the BIOS looks the same as one that vanished.
    # If a reload already failed to find it since boot, don't drop Wi-Fi at every resume.
    if [[ "$BT_STATE" == missing && -n "$MT7925E_BT_HEAL_AUTO" && -e "$FAILED_MARK" ]]; then
        say "Bluetooth adapter still missing, and reloading didn't help earlier. Not trying again until the next boot."
        return 0
    fi

    if [[ "$BT_STATE" == dead ]]; then
        say "Bluetooth adapter is listed but didn't start up."
    else
        say "Bluetooth adapter not detected."
    fi
    if [[ "$REMOVE_WIFI" -eq 1 ]]; then
        say "Reloading btusb and mt7925e modules..."
        modprobe -r btusb mt7925e || echo "Warning: Failed to remove modules (btusb/mt7925e). They might not be loaded or are in use."
        modprobe mt7925e || echo "Warning: Failed to load mt7925e module."
    else
        say "Reloading btusb module..."
        modprobe -r btusb || echo "Warning: btusb module could not be removed (maybe not loaded?)."
    fi
    modprobe btusb || echo "Warning: Failed to load btusb module."
    say "Module reload complete."

    # Make sure the adapter actually came back
    reload_wait=$((WAIT_SECONDS > MIN_RELOAD_WAIT ? WAIT_SECONDS : MIN_RELOAD_WAIT))
    if ! wait_for_bt "$reload_wait"; then
        if [[ "$BT_STATE" == missing ]]; then
            : > "$FAILED_MARK"
        fi
        say "Bluetooth adapter still not working after reloading modules."
        [[ "$REMOVE_WIFI" -eq 1 ]] || say "Try REMOVE_WIFI=1 in $CONFIG_FILE, or reboot."
        return 1
    fi
    rm -f /run/mt7925e-bt-heal.failed
    say "Bluetooth adapter is back."

    # Restart the Bluetooth service so it picks up the new adapter, or start it
    # if it was skipped at boot because there was no adapter
    if systemctl is-active --quiet bluetooth.service || systemctl is-enabled --quiet bluetooth.service 2>/dev/null; then
        if systemctl restart bluetooth.service; then
            say "Restarted bluetooth.service."
        else
            say "Warning: Failed to restart bluetooth.service."
        fi
    fi
}

case "$1" in
  --help|-h)
    usage
    exit 0
    ;;
  ""|--install|--uninstall|--logs) ;;
  *)
    echo "Unknown option: $1"
    usage
    exit 1
    ;;
esac

if [[ $EUID -ne 0 ]]; then
    echo "Please run this script as root (using sudo)."
    exit 1
fi

case "$1" in
  --install)   do_install ;;
  --uninstall) do_uninstall ;;
  --logs)      journalctl -u mt7925e-bt-heal.service -n 50 --no-pager ;;
  "")          do_heal ;;
esac
