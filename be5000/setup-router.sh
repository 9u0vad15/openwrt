#!/bin/sh
# Xiaomi BE5000 (OpenWrt) initial setup: hardening + AdGuard Home + WireGuard server
#   scp -O setup-router.sh root@192.168.1.1:/tmp/
#   ssh root@192.168.1.1 "WG_ENDPOINT=myhome.duckdns.org WG_PEERS='phone laptop' sh /tmp/setup-router.sh"
# Environment variables:
#   WG_ENDPOINT  address clients use to reach this router (DDNS name or public IP). Required for WireGuard; empty skips it.
#   WG_PEERS     client names (space separated, default "phone laptop")
#   WG_PORT      default 51820,  WG_NET  default 10.9.0 (/24)
#   SKIP_AGH=1   skip AdGuard Home
set -e

WG_PEERS="${WG_PEERS:-phone laptop}"
WG_PORT="${WG_PORT:-51820}"
WG_NET="${WG_NET:-10.9.0}"
LAN_IP=$(uci get network.lan.ipaddr | cut -d/ -f1)

say() { printf '\n>>> %s\n' "$*"; }

say "Basics: time zone"
uci set system.@system[0].zonename='Asia/Seoul'
uci set system.@system[0].timezone='KST-9'
uci commit system

say "Hardening"
grep -q '^root:[^:!*]' /etc/shadow || echo "  WARNING: root password not set -> set it with passwd"
uci set dropbear.@dropbear[0].Interface='lan'
if [ -s /etc/dropbear/authorized_keys ]; then
	uci set dropbear.@dropbear[0].PasswordAuth='off'
	uci set dropbear.@dropbear[0].RootPasswordAuth='off'
	echo "  SSH key found -> password login turned off"
fi
uci commit dropbear
apk update
# Install every package now: once dnsmasq moves, the router itself cannot resolve names until the AGH wizard is done
PKGS="luci-ssl"
[ -z "$SKIP_AGH" ] && PKGS="$PKGS adguardhome luci-app-adguardhome"
[ -n "$WG_ENDPOINT" ] && PKGS="$PKGS wireguard-tools luci-proto-wireguard qrencode"
apk add $PKGS
uci set uhttpd.main.redirect_https='1'
uci commit uhttpd
# Keep UPnP off (a common way for malware inside the network to open ports)
[ -x /etc/init.d/miniupnpd ] && { /etc/init.d/miniupnpd stop; /etc/init.d/miniupnpd disable; } || true

if [ -z "$SKIP_AGH" ]; then
	say "AdGuard Home (dnsmasq moves to port 54 and keeps only DHCP and local names)"
	uci set dhcp.@dnsmasq[0].port='54'
	# Tell DHCP clients to use the router (AdGuard Home on :53) as their DNS server
	uci -q delete dhcp.lan.dhcp_option || true
	uci add_list dhcp.lan.dhcp_option="6,$LAN_IP"
	uci commit dhcp
	/etc/init.d/dnsmasq restart
	/etc/init.d/adguardhome enable
	/etc/init.d/adguardhome restart
	echo "  -> Open http://$LAN_IP:3000 now and finish the setup wizard (DNS port 53, web port 3000 or 8080)."
	echo "     DNS stops answering until the wizard is done."
fi

if [ -n "$WG_ENDPOINT" ]; then
	say "WireGuard server (wg0, $WG_NET.1/24, UDP $WG_PORT)"
	mkdir -p /etc/wireguard/clients && chmod 700 /etc/wireguard
	umask 077
	[ -s /etc/wireguard/server.key ] || wg genkey > /etc/wireguard/server.key
	wg pubkey < /etc/wireguard/server.key > /etc/wireguard/server.pub

	uci -q delete network.wg0 || true
	uci set network.wg0=interface
	uci set network.wg0.proto='wireguard'
	uci set network.wg0.private_key="$(cat /etc/wireguard/server.key)"
	uci set network.wg0.listen_port="$WG_PORT"
	uci add_list network.wg0.addresses="$WG_NET.1/24"
	while uci -q delete network.@wireguard_wg0[0]; do :; done

	i=2
	for P in $WG_PEERS; do
		K=/etc/wireguard/clients/$P
		[ -s "$K.key" ] || wg genkey > "$K.key"
		[ -s "$K.psk" ] || wg genpsk > "$K.psk"
		wg pubkey < "$K.key" > "$K.pub"
		S=$(uci add network wireguard_wg0)
		uci set network."$S".description="$P"
		uci set network."$S".public_key="$(cat "$K.pub")"
		uci set network."$S".preshared_key="$(cat "$K.psk")"
		uci add_list network."$S".allowed_ips="$WG_NET.$i/32"
		cat > "$K.conf" <<EOF
[Interface]
PrivateKey = $(cat "$K.key")
Address = $WG_NET.$i/32
DNS = $WG_NET.1

[Peer]
PublicKey = $(cat /etc/wireguard/server.pub)
PresharedKey = $(cat "$K.psk")
Endpoint = $WG_ENDPOINT:$WG_PORT
AllowedIPs = 0.0.0.0/0, ::/0
PersistentKeepalive = 25
EOF
		i=$((i + 1))
	done
	uci commit network

	# Separate vpn zone: may reach the LAN and the Internet, and the router (DNS/AdGuard)
	uci -q delete firewall.vpn || true
	uci set firewall.vpn=zone
	uci set firewall.vpn.name='vpn'
	uci set firewall.vpn.input='ACCEPT'
	uci set firewall.vpn.output='ACCEPT'
	uci set firewall.vpn.forward='REJECT'
	uci add_list firewall.vpn.network='wg0'
	for D in lan wan; do
		uci -q delete firewall.vpn_$D || true
		uci set firewall.vpn_$D=forwarding
		uci set firewall.vpn_$D.src='vpn'
		uci set firewall.vpn_$D.dest="$D"
	done
	uci -q delete firewall.wg_in || true
	uci set firewall.wg_in=rule
	uci set firewall.wg_in.name='Allow-WireGuard'
	uci set firewall.wg_in.src='wan'
	uci set firewall.wg_in.proto='udp'
	uci set firewall.wg_in.dest_port="$WG_PORT"
	uci set firewall.wg_in.target='ACCEPT'
	uci commit firewall
	/etc/init.d/network reload
	/etc/init.d/firewall restart

	echo "  Client configs: /etc/wireguard/clients/*.conf"
	echo "  QR for the phone app:  qrencode -t ansiutf8 < /etc/wireguard/clients/phone.conf"
else
	echo
	echo "(WG_ENDPOINT not set -> WireGuard setup skipped)"
fi

/etc/init.d/dropbear restart
/etc/init.d/uhttpd restart
say "Done. LuCI: https://$LAN_IP"
