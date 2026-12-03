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
/etc/init.d/system reload   # apply the hostname now (ksmbd and wsdd2 read it when they restart below)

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

say "Fan control: level 0/1/2 from HDD and CPU temperature (thresholds in /etc/config/fancontrol)"
[ -f /etc/config/fancontrol ] || cat > /etc/config/fancontrol <<'EOF'
config fancontrol 'main'
	option interval '30'
	option hdd_l1 '40'
	option hdd_l2 '45'
	option cpu_l1 '60'
	option cpu_l2 '70'
	option hysteresis '3'
EOF
cat > /usr/sbin/fancontrol <<'EOF'
#!/bin/sh
# Sets the gpio-fan level (0/1/2) from the CPU and HDD temperatures.
# Thresholds: /etc/config/fancontrol. After a change: /etc/init.d/fancontrol restart
. /lib/functions.sh
config_load fancontrol
config_get IV main interval 30
config_get H1 main hdd_l1 40
config_get H2 main hdd_l2 45
config_get C1 main cpu_l1 60
config_get C2 main cpu_l2 70
config_get HY main hysteresis 3

FAN= CPU=
for h in /sys/class/hwmon/hwmon*; do
	case "$(cat $h/name)" in
	gpio_fan) FAN=$h/fan1_target ;;
	*.thermal) CPU=$h/temp1_input ;;
	esac
done
[ -n "$FAN" ] || { logger -t fancontrol "no gpio_fan found"; exit 1; }

# Hottest HDD in C. SSDs and spun-down disks are skipped (reading their temperature would wake them).
hdd_temp() {
	t=0
	for h in /sys/class/hwmon/hwmon*; do
		[ "$(cat $h/name)" = drivetemp ] || continue
		for b in $h/device/block/*; do
			[ "$(cat $b/queue/rotational)" = 1 ] || continue
			smartctl -n standby -i /dev/${b##*/} >/dev/null 2>&1 || continue
			v=$(($(cat $h/temp1_input) / 1000))
			[ $v -gt $t ] && t=$v
		done
	done
	echo $t
}

# Level for HDD $1 and CPU $2, with every threshold lowered by $3
level() {
	if [ $1 -ge $((H2 - $3)) ] || [ $2 -ge $((C2 - $3)) ]; then echo 2
	elif [ $1 -ge $((H1 - $3)) ] || [ $2 -ge $((C1 - $3)) ]; then echo 1
	else echo 0; fi
}

cur=2
echo $cur > $FAN
while :; do
	hdd=$(hdd_temp)
	cpu=$(($(cat $CPU 2>/dev/null || echo 99000) / 1000))   # no CPU sensor -> full speed
	up=$(level $hdd $cpu 0)
	down=$(level $hdd $cpu $HY)   # slow down only once below threshold - hysteresis
	new=$cur
	[ $up -gt $cur ] && new=$up
	[ $down -lt $cur ] && new=$down
	if [ $new != $cur ]; then
		echo $new > $FAN
		logger -t fancontrol "level $cur -> $new (hdd ${hdd}C, cpu ${cpu}C)"
		cur=$new
	fi
	sleep $IV
done
EOF
chmod +x /usr/sbin/fancontrol
cat > /etc/init.d/fancontrol <<'EOF'
#!/bin/sh /etc/rc.common
START=99
USE_PROCD=1
start_service() {
	procd_open_instance
	procd_set_param command /usr/sbin/fancontrol
	procd_set_param respawn
	procd_close_instance
}
EOF
chmod +x /etc/init.d/fancontrol
# sysupgrade keeps /etc/config by itself; keep the script and init file too
for f in /usr/sbin/fancontrol /etc/init.d/fancontrol; do
	grep -qx "$f" /etc/sysupgrade.conf || echo "$f" >> /etc/sysupgrade.conf
done

say "Restarting services"
for s in dropbear uhttpd ksmbd wsdd2 hd-idle fancontrol; do
	/etc/init.d/$s enable 2>/dev/null || true
	/etc/init.d/$s restart 2>/dev/null || true
done

cat <<EOF

== Done ==
- Set the SMB password:  ksmbd.adduser -a $SMB_USER
- File shares:  \\\\$HOSTNAME_NEW\\disk1 , \\\\$HOSTNAME_NEW\\disk2
- If you have not set a root password yet:  passwd
- Fan thresholds:  vi /etc/config/fancontrol && /etc/init.d/fancontrol restart  (log: logread -e fancontrol)
EOF
