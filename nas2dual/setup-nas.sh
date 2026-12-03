#!/bin/sh
# NAS2dual initial setup (run on the NAS after installing the nas2dual image)
#   scp -O setup-nas.sh root@<NAS-IP>:/tmp/ && ssh root@<NAS-IP> sh /tmp/setup-nas.sh
# Prerequisite: format each disk ext4 with labels disk1 and disk2 (see GUIDE.md step 4). This script does not format anything.
set -e

HOSTNAME_NEW="${HOSTNAME_NEW:-nas2dual}"
SMB_USER="${SMB_USER:-nas}"          # SMB login account (a Linux account is created too)

say() { printf '\n>>> %s\n' "$*"; }

say "Basics: hostname, time zone"
uci set system.@system[0].hostname="$HOSTNAME_NEW"
uci set system.@system[0].zonename='Asia/Seoul'
uci set system.@system[0].timezone='KST-9'
uci commit system

say "Hardening: SSH on LAN only, LuCI over HTTPS"
uci set dropbear.@dropbear[0].Interface='lan'
if [ -s /etc/dropbear/authorized_keys ]; then
	uci set dropbear.@dropbear[0].PasswordAuth='off'
	uci set dropbear.@dropbear[0].RootPasswordAuth='off'
	echo "  authorized_keys found -> SSH password login turned off"
else
	echo "  no /etc/dropbear/authorized_keys -> password login kept (turn it off after registering a key)"
fi
uci commit dropbear
uci set uhttpd.main.redirect_https='1'   # luci-ssl is built into the image
uci commit uhttpd

say "Disk mounts (by label disk1/disk2 -> /mnt/disk1, /mnt/disk2)"
for L in disk1 disk2; do
	if ! block info | grep -q "LABEL=\"$L\""; then
		echo "  WARNING: no partition labelled $L - skipped"; continue
	fi
	uci -q delete fstab."$L" || true
	uci set fstab."$L"=mount
	uci set fstab."$L".label="$L"
	uci set fstab."$L".target="/mnt/$L"
	uci set fstab."$L".enabled='1'
	uci set fstab."$L".options='rw,noatime'
done
uci set fstab.@global[0].anon_mount='0'
uci set fstab.@global[0].check_fs='1'
uci commit fstab
block mount
mount | grep /mnt/disk || true

say "SMB shares (ksmbd)"
grep -q "^$SMB_USER:" /etc/passwd || {
	echo "$SMB_USER:x:1000:100:$SMB_USER:/var:/bin/false" >> /etc/passwd
	echo "$SMB_USER:*:0:0:99999:7:::" >> /etc/shadow
	grep -q '^users:' /etc/group || echo 'users:x:100:' >> /etc/group
}
while uci -q delete ksmbd.@share[0]; do :; done
for L in disk1 disk2; do
	mountpoint -q "/mnt/$L" 2>/dev/null || grep -q " /mnt/$L " /proc/mounts || continue
	chown "$SMB_USER" "/mnt/$L"
	S=$(uci add ksmbd share)
	uci set ksmbd."$S".name="$L"
	uci set ksmbd."$S".path="/mnt/$L"
	uci set ksmbd."$S".users="$SMB_USER"
	uci set ksmbd."$S".read_only='no'
	uci set ksmbd."$S".guest_ok='no'
	uci set ksmbd."$S".create_mask='0664'
	uci set ksmbd."$S".dir_mask='0775'
done
uci set ksmbd.@globals[0].interface='lan'
uci commit ksmbd

say "Disk spin-down after 20 minutes idle (hd-idle)"
while uci -q delete hd-idle.@hd-idle[0]; do :; done
for D in sda sdb; do
	[ -b "/dev/$D" ] || continue
	S=$(uci add hd-idle hd-idle)
	uci set hd-idle."$S".disk="$D"
	uci set hd-idle."$S".enabled='1'
	uci set hd-idle."$S".idle_time_unit='minutes'
	uci set hd-idle."$S".idle_time_interval='20'
done
uci commit hd-idle

say "Restarting services"
for s in dropbear uhttpd ksmbd hd-idle; do
	/etc/init.d/$s enable 2>/dev/null || true
	/etc/init.d/$s restart 2>/dev/null || true
done

cat <<EOF

== Done ==
- Set the SMB password:  ksmbd.adduser -a $SMB_USER
- File shares:  \\\\$HOSTNAME_NEW\\disk1 , \\\\$HOSTNAME_NEW\\disk2
- If you have not set a root password yet:  passwd
EOF
