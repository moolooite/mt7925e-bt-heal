# MT7925e-BT-Heal
A small script that brings Bluetooth back on Linux when the **MediaTek MT7925e** Wi-Fi/Bluetooth card fails to start it. It does this by unloading and reloading the card's kernel modules.

Tested on a **Lenovo Yoga 7 2-in-1 14AKP10 (AMD Strix Point, Fedora 42)**. It should work on other systemd-based distros too.

Once installed, it checks Bluetooth at boot and after waking from sleep. If Bluetooth is working, it leaves everything alone.

## Install
```bash
git clone https://github.com/moolooite/mt7925e-bt-heal.git
cd mt7925e-bt-heal
sudo ./mt7925e-bt-heal.sh --install
```
This installs:
- the script: `/usr/bin/mt7925e-bt-heal.sh`
- a systemd service: `/etc/systemd/system/mt7925e-bt-heal.service`
- a sleep hook: `/usr/lib/systemd/system-sleep/mt7925e-bt-heal`
- a config file: `/etc/mt7925e-bt-heal.conf`

If `/usr` is read-only (Fedora Silverblue, Bazzite), the script goes in `/usr/local/bin` and a second service, `mt7925e-bt-heal-resume.service`, is used instead of the sleep hook.

To update, run `git pull` and then the install command again. Your config is kept.

You can also run the check by hand:
```bash
sudo ./mt7925e-bt-heal.sh
```

## Config
Edit `/etc/mt7925e-bt-heal.conf`:
- `REMOVE_WIFI=1` reloads the Wi-Fi module as well as the Bluetooth one. This is the default. Wi-Fi drops for a moment when it happens.
- `REMOVE_WIFI=0` reloads only the Bluetooth module. Wi-Fi stays up, but the fix is less reliable.
- `WAIT_SECONDS=10` is how long to wait for Bluetooth to come up by itself before reloading. Raise it if your Bluetooth is just slow to start.

## Logs
```bash
sudo ./mt7925e-bt-heal.sh --logs
```
or:
```bash
journalctl -u mt7925e-bt-heal.service -n 50
```

## Good to know
- If you've disabled `bluetooth.service`, the script does nothing.
- If the adapter is missing and a reload doesn't bring it back, it won't try again after sleep until you reboot. Otherwise your Wi-Fi would drop every time you open the lid.
- If you've turned Bluetooth off in the BIOS, uninstall this. The script can't tell that apart from a missing adapter.
- If Bluetooth is on but devices stop connecting, that's a different problem. [bt-zombie-healer](https://github.com/boheastill/bt-zombie-healer) is a separate project for that.

## Uninstall
```bash
sudo ./mt7925e-bt-heal.sh --uninstall
```
Your config file is left in place. Delete `/etc/mt7925e-bt-heal.conf` yourself if you don't want it.

## Credits
The fix comes from this Reddit post: [MT7925 Bluetooth fix – r/Fedora](https://www.reddit.com/r/Fedora/comments/1k20v5j/mt7925_bluetooth_fix). It boils down to:
```bash
sudo modprobe -r btusb mt7925e
sudo modprobe mt7925e
sudo modprobe btusb
```
This script just runs that for you when it's needed.

This is a workaround. The proper fix has to come from kernel and firmware updates, so keep your system up to date.
