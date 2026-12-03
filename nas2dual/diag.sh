#!/bin/sh
# Run on the NAS2dual while it runs the NAS1dual OpenWrt image (insert disks in both bays first).
#   scp -O diag.sh root@<NAS-IP>:/tmp/ && ssh root@<NAS-IP> sh /tmp/diag.sh
# Output: /tmp/nas2dual-diag.txt and /tmp/mtd*.bin (bring them to the PC with scp -O)

OUT=/tmp/nas2dual-diag.txt

s() { echo; echo "===== $*"; }

main() {
s board;      cat /tmp/sysinfo/board_name /tmp/sysinfo/model; uname -a
s "ahci/ata dmesg"; dmesg | grep -iE 'ahci|sata|ata[0-9]|port_map|scsi|sd[a-z]'
s ata_ports;  ls -l /sys/class/ata_port/ 2>/dev/null
s scsi_hosts; ls -l /sys/class/scsi_host/
s block;      ls -l /sys/block/
s "DT sata nodes"
for n in /sys/firmware/devicetree/base/soc/internal-regs*/sata@*; do
	[ -d "$n" ] || continue
	echo "$n status=$(cat "$n/status" 2>/dev/null | tr -d '\0') children: $(ls -d "$n"/sata-port@* 2>/dev/null | xargs -n1 basename 2>/dev/null)"
done
s "platform sata devices"; ls /sys/bus/platform/devices | grep -iE 'sata|ahci'
s pci;        for d in /sys/bus/pci/devices/*; do [ -e "$d" ] && echo "$d $(cat $d/vendor) $(cat $d/device) $(cat $d/class)"; done
s usb;        ls /sys/bus/usb/devices/
s gpio;       mount | grep -q debugfs || mount -t debugfs none /sys/kernel/debug; cat /sys/kernel/debug/gpio
s pinmux;     cat /sys/kernel/debug/pinctrl/*/pinmux-pins 2>/dev/null | grep -v UNCLAIMED
s mtd;        cat /proc/mtd

# The stock U-Boot probably holds the original device tree: dump it for analysis on the PC
for m in $(grep -E '"(u-boot|uboot|u-boot-env|config)"' /proc/mtd | cut -d: -f1); do
	dd if=/dev/$m of=/tmp/$m.bin 2>/dev/null && echo "dumped /tmp/$m.bin"
done
}

main > "$OUT" 2>&1
echo "done: $OUT"; ls /tmp/mtd*.bin 2>/dev/null
