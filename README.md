# MT7925e-BT-Heal
MT7925e-BT-Heal is a small utility to automatically fix the Bluetooth on systems with the **MediaTek MT7925e** Wi-Fi/Bluetooth card when the Bluetooth interface fails to initialize. It works by unloading and reloading the kernel modules for the device, effectively resetting the Bluetooth hardware.

Tested on **Lenovo Yoga 7 2-in-1 14AKP10 (AMD Strix Point, Fedora 42)**, but should work on any systemd-based Linux distribution with the MT7925e chipset.

## Features
- Checks for Bluetooth at boot and after suspend/resume, and fixes it automatically.
- Provides a systemd service and system-sleep hook.
- Configurable: choose whether to reload Wi-Fi too.
- Includes install/uninstall options with a single command.
- Logs actions to the system journal for easy troubleshooting.

## Installation
Clone the repository and run the setup script:
```bash
git clone https://github.com/moolooite/mt7925e-bt-heal.git
cd mt7925e-bt-heal
sudo ./mt7925e-bt-heal.sh --install
```
This will:
1. Copy the script to `/usr/bin/mt7925e-bt-heal.sh`
2. Install a systemd service (`mt7925e-bt-heal.service`)
3. Add a suspend/resume hook (`/usr/lib/systemd/system-sleep/mt7925e-bt-heal`)
4. Create a config file (`/etc/mt7925e-bt-heal.conf`) if there isn't one
5. Enable the service at boot and check Bluetooth straight away

On distros where `/usr` is read-only, such as Fedora Silverblue and Bazzite, the script goes to `/usr/local/bin/mt7925e-bt-heal.sh` and a second service (`mt7925e-bt-heal-resume.service`) takes the place of the hook.

Reboot once to verify it's working.

To update, run `git pull` in the cloned folder and then `sudo ./mt7925e-bt-heal.sh --install` again. Your config file is kept.

## How it decides
Nothing is reloaded if the built-in adapter is up and the Bluetooth service can use it. Modules are reloaded when the adapter is missing, or when it's listed but never finished starting up. USB Bluetooth dongles are ignored where they can be told apart from the built-in card.

It does nothing if there's no MT7925e card, or if you've disabled `bluetooth.service`. If the adapter is missing and a reload doesn't bring it back, it won't try again on resume until the next boot, so your Wi-Fi isn't interrupted each time. You can still run the script by hand. If Bluetooth is turned off in your BIOS on purpose, uninstall this tool: it can't tell that apart from a missing adapter.

## Uninstall
```bash
sudo ./mt7925e-bt-heal.sh --uninstall
```
This disables the service, removes the files, and cleans up. The config file at `/etc/mt7925e-bt-heal.conf` is not removed by default so you can reuse it later.

## Configuration
Edit `/etc/mt7925e-bt-heal.conf` to adjust behavior:
- `REMOVE_WIFI=1`: reload both mt7925e and btusb modules (default).
- `REMOVE_WIFI=0`: reload only btusb (avoids disrupting Wi-Fi, but less reliable).
- `WAIT_SECONDS=10`: how long to wait for a working Bluetooth adapter before reloading anything (default 10). Raise it if modules get reloaded when Bluetooth would have come up on its own. After a reload it waits at least 15 seconds, or longer if this is set higher.

The file is read as plain settings, not run as a script. Settings it doesn't understand are noted in the logs and skipped.

## Logs
View service logs with:
```bash
sudo ./mt7925e-bt-heal.sh --logs
```
or directly:
```bash
journalctl -u mt7925e-bt-heal.service -n 50
```

## Related projects
If your Bluetooth adapter is still there but devices stop connecting, that's a different problem this tool doesn't cover. [bt-zombie-healer](https://github.com/boheastill/bt-zombie-healer) is a separate project aimed at that case.

## Credits
This project is based on the solution originally posted on Reddit: [MT7925 Bluetooth fix – r/Fedora](https://www.reddit.com/r/Fedora/comments/1k20v5j/mt7925_bluetooth_fix)

That post identified the workaround of reloading the kernel modules:
```bash
sudo modprobe -r btusb mt7925e
sudo modprobe mt7925e
sudo modprobe btusb
```
MT7925e-BT-Heal automates this process and integrates it into systemd so it runs automatically.

## Disclaimer
This is a workaround, not a permanent fix. The real solution will come from upstream Linux kernel and firmware updates. Keep your system updated and check for BIOS/driver patches.
