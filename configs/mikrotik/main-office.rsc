# RouterOS 7.x export, MikroTik RB5009UG+S+ — main office (2 ISPs)
# Sanitized: public IPs are from 203.0.113.0/24 (RFC 5737),
# keys, tokens, MACs and serials are replaced with placeholders.
#
# Layout:
#   ether1        WAN, ISP1 (DHCP)
#   ether2        WAN, ISP2 (static)
#   ether3-6      trunk to PoE switches with Wi-Fi APs:
#                 untagged = VLAN 1 (AP management), tagged = VLAN 10, 20
#   ether7-8      access ports, untagged VLAN 20
#   VLAN 1, 10    -> routed through the VPN tunnels (table via-vpn)
#   VLAN 20       -> routed directly through the ISPs

# --- Bridge with VLAN filtering ------------------------------------------
/interface bridge
add admin-mac=XX:XX:XX:XX:XX:XX auto-mac=no comment=MAIN-Enable_VLAN_Filtering_Global name=bridge vlan-filtering=yes
/interface ethernet
set [ find default-name=ether1 ] l2mtu=1514
set [ find default-name=ether2 ] l2mtu=1514
set [ find default-name=ether3 ] l2mtu=1514
set [ find default-name=ether4 ] l2mtu=1514
set [ find default-name=ether5 ] l2mtu=1514
set [ find default-name=ether6 ] l2mtu=1514
set [ find default-name=ether7 ] l2mtu=1514
set [ find default-name=ether8 ] l2mtu=1514
set [ find default-name=sfp-sfpplus1 ] l2mtu=1514

# --- WireGuard: primary (commercial VPN) and secondary (self-hosted hub) ---
/interface wireguard
add comment=MAIN-WG_Interface_Primary listen-port=52820 mtu=1420 name=main-office
add comment=MAIN-WG_Interface_Secondary listen-port=51821 mtu=1420 name=slave-office

# --- VLANs -----------------------------------------------------------------
/interface vlan
add comment=MAIN-VLAN10_VPN interface=bridge name=vlan10 vlan-id=10
add comment=MAIN-VLAN20_Direct_ISP interface=bridge name=vlan20 vlan-id=20
/interface list
add comment=defconf name=WAN
add comment=defconf name=LAN

# --- DHCP --------------------------------------------------------------------
/ip pool
add comment=MAIN-Pool_VLAN1_AP name=pool-vlan1 ranges=192.168.88.10-192.168.88.254
add comment=MAIN-Pool_VLAN10_VPN name=pool-vlan10 ranges=192.168.110.10-192.168.110.250
add comment=MAIN-Pool_VLAN20_ISP name=pool-vlan20 ranges=192.168.120.10-192.168.120.250
/ip dhcp-server
add address-pool=pool-vlan10 comment=MAIN-DHCP_Server_VLAN10 interface=vlan10 name=dhcp-vlan10
add address-pool=pool-vlan20 comment=MAIN-DHCP_Server_VLAN20 interface=vlan20 name=dhcp-vlan20
add address-pool=pool-vlan1 comment=MAIN-DHCP_Server_VLAN1 interface=bridge name=dhcp-vlan1

# --- Separate routing table for VPN-bound traffic ----------------------------
/routing table
add comment=MAIN-RoutingTable_VPN fib name=via-vpn

# --- Stale connection flusher ------------------------------------------------
# When a tunnel dies, existing connections stay pinned to it in conntrack.
# If a peer has had no handshake for 3+ minutes, remove its connections
# so clients reconnect through the backup tunnel right away.
/system script
add comment=MAIN-Script_WG_Connection_Flusher dont-require-permissions=no name=MAIN-WG_Watchdog owner=admin policy=ftp,reboot,read,write,policy,test,password,sniff,sensitive,romon source="\
    \n  :local checkPeer do={\
    \n    :local wgIP \$1\
    \n    :local peerName \$2\
    \n    :local isDead false\
    \n\
    \n    :do {\
    \n      :local hs [/interface wireguard peers get [find name=\$peerName] last-handshake]\
    \n      :if ([:typeof \$hs] = \"time\") do={\
    \n        :if (\$hs > 00:03:00) do={ :set isDead true }\
    \n      } else={\
    \n        :set isDead true\
    \n      }\
    \n    } on-error={\
    \n      :set isDead true\
    \n    }\
    \n\
    \n    :if (\$isDead) do={\
    \n      :local staleConns [/ip firewall connection find reply-dst-address~\$wgIP]\
    \n      :if ([:len \$staleConns] > 0) do={\
    \n        /log warning \"MAIN-WG_Watchdog: (\$peerName) dead > 3m. Flushing \$[:len \$staleConns] stale connections!\"\
    \n        /ip firewall connection remove \$staleConns\
    \n      }\
    \n    }\
    \n  }\
    \n  \$checkPeer \"10.8.1.2\" \"peer-main\"\
    \n  \$checkPeer \"10.8.2.2\" \"peer-slave\"\
    \n"

# --- Ports ---------------------------------------------------------------------
/interface bridge filter
add action=drop chain=input comment=MAIN-Block_Spam_IoT src-mac-address=XX:XX:XX:XX:XX:XX/FF:FF:FF:FF:FF:FF
/interface bridge port
add bridge=bridge comment=defconf interface=ether3
add bridge=bridge comment=defconf interface=ether4
add bridge=bridge comment=defconf interface=ether5
add bridge=bridge comment=defconf interface=ether6
add bridge=bridge comment=MAIN-BridgePort_Access_VLAN20_Eth7 interface=ether7 pvid=20
add bridge=bridge comment=MAIN-BridgePort_Access_VLAN20_Eth8 interface=ether8 pvid=20
add bridge=bridge comment=defconf interface=sfp-sfpplus1
/ip neighbor discovery-settings
set discover-interface-list=LAN

# VLAN 10 and 20 are tagged on the AP trunks (ether3-6);
# ether7-8 carry VLAN 20 untagged.
/interface bridge vlan
add bridge=bridge comment=MAIN-VLAN_Mapping_VLAN10 tagged=bridge,ether3,ether4,ether5,ether6,sfp-sfpplus1 vlan-ids=10
add bridge=bridge comment=MAIN-VLAN_Mapping_VLAN20 tagged=bridge,ether3,ether4,ether5,ether6,sfp-sfpplus1 untagged=ether7,ether8 vlan-ids=20
/interface list member
add comment=defconf interface=bridge list=LAN
add comment=defconf interface=ether1 list=WAN
add comment=MAIN-ListMem_WAN_ISP2 interface=ether2 list=WAN
add comment=MAIN-ListMem_LAN_VLAN10 interface=vlan10 list=LAN
add comment=MAIN-ListMem_LAN_VLAN20 interface=vlan20 list=LAN

# --- WireGuard peers ---------------------------------------------------------
/interface wireguard peers
add allowed-address=0.0.0.0/0 comment=MAIN-WG_Peer_Primary_Node endpoint-address=203.0.113.3 endpoint-port=52820 interface=main-office name=peer-main persistent-keepalive=25s public-key="{PUBLIC-KEY}"
add allowed-address=0.0.0.0/0 comment=MAIN-WG_Peer_Secondary_Node endpoint-address=203.0.113.4 endpoint-port=51820 interface=slave-office name=peer-slave persistent-keepalive=10s public-key="{PUBLIC-KEY}"

# --- Addresses -----------------------------------------------------------------
/ip address
add address=192.168.88.1/24 comment=defconf interface=bridge network=192.168.88.0
add address=192.168.110.1/24 comment=MAIN-IP_VLAN10 interface=vlan10 network=192.168.110.0
add address=192.168.120.1/24 comment=MAIN-IP_VLAN20 interface=vlan20 network=192.168.120.0
add address=10.8.1.2/32 comment=MAIN-IP_WG_Primary_Tunnel interface=main-office network=10.8.1.0
add address=10.8.2.2/32 comment=MAIN-IP_WG_Secondary_Tunnel interface=slave-office network=10.8.2.0
# ISP2 has no DHCP, so the address is static. The router was originally
# built around DHCP from the ISP, so the DHCP client below is kept (disabled).
add address=203.0.113.6/32 comment=MAIN-IP_ISP2_Static interface=ether2 network=203.0.113.6

# DHCP clients do not install default routes; their scripts only update
# the gateway of the per-ISP canary routes (see /ip route).
/ip dhcp-client
add add-default-route=no comment=MAIN-DHCP_Client_ISP2 disabled=yes interface=ether2 name=client1 script=":if (\$bound=1) do={ /ip route set [find comment=\"MAIN-GW_ISP2\"] gateway=\$\"gateway-address\" }" use-peer-dns=no use-peer-ntp=no
add add-default-route=no comment=MAIN-DHCP_Client_ISP1 interface=ether1 name=client2 script=":if (\$bound=1) do={ /ip route set [find comment=\"MAIN-GW_ISP1\"] gateway=\$\"gateway-address\" }"

# --- DNS: no leaks outside the tunnel ------------------------------------------
# VLAN 1/10 clients use the router as DNS, the router forwards to the
# VPN provider's public resolvers. VLAN 20 (direct) gets a public resolver.
/ip dhcp-server network
add address=192.168.88.0/24 comment=defconf dns-server=192.168.88.1 gateway=192.168.88.1
add address=192.168.110.0/24 comment=MAIN-DHCP_Net_VLAN10 dns-server=192.168.88.1 gateway=192.168.110.1
add address=192.168.120.0/24 comment=MAIN-DHCP_Net_VLAN20 dns-server=1.1.1.1 gateway=192.168.120.1
/ip dns
# Mullvad public DNS + Quad9
set allow-remote-requests=yes servers=194.242.2.3,194.242.2.2,9.9.9.9
/ip dns static
add address=192.168.88.1 comment=defconf name=router.lan type=A

# --- Firewall ------------------------------------------------------------------
/ip firewall address-list
# SSH whitelist: management VLAN + fixed admin IPs (e.g. a Tailscale exit node);
# add more entries to this list as needed
add address=192.168.88.0/24 comment=MAIN-WhiteList_SSH_VLAN1 list=SSH_Allowed
add address=203.0.113.254 comment=MAIN-WhiteList_SSH_admin list=SSH_Allowed
/ip firewall filter
# Inter-VLAN traffic is allowed on purpose: Wi-Fi laptops must reach wired
# devices (NAS, Veyon, printers, the inverter) in the neighbouring VLANs.
add action=accept chain=forward comment=MAIN-FW_Forward_Allow_InterVLAN dst-address=192.168.0.0/16 src-address=192.168.0.0/16
add action=accept chain=input comment=MAIN-FW_Input_Accept_Established connection-state=established,related,untracked
add action=drop chain=input comment=MAIN-FW_Input_Drop_Invalid connection-state=invalid
add action=accept chain=input comment=MAIN-FW_Input_Accept_ICMP protocol=icmp
add action=accept chain=input comment=MAIN-FW_Input_Allow_SSH_Whitelist dst-port=2222 protocol=tcp src-address-list=SSH_Allowed
add action=drop chain=input comment=MAIN-FW_Input_Drop_External_to_Router in-interface-list=!LAN
# Kill switch, layer 2: VPN VLANs may never leave through a WAN interface.
# Disabling these two rules (together with the via-vpn routing rules)
# switches the office to "everything direct".
add action=drop chain=forward comment=MAIN-FW_KillSwitch_Block_Leak_VLAN1 out-interface-list=WAN src-address=192.168.88.0/24
add action=drop chain=forward comment=MAIN-FW_KillSwitch_Block_Leak_VLAN10 out-interface-list=WAN src-address=192.168.110.0/24
add action=fasttrack-connection chain=forward comment=MAIN-FW_Forward_Fasttrack_Enabled connection-state=established,related out-interface-list=WAN
add action=accept chain=forward comment=MAIN-FW_Forward_Accept_Established connection-state=established,related,untracked
add action=drop chain=forward comment=MAIN-FW_Forward_Drop_Invalid connection-state=invalid
add action=drop chain=forward comment=MAIN-FW_Forward_Drop_WAN_UnNAT connection-nat-state=!dstnat connection-state=new in-interface-list=WAN

# MSS clamping for the tunnels (MTU 1420)
/ip firewall mangle
add action=change-mss chain=forward comment=MAIN-Mangle_MSS_Clamp_Primary new-mss=clamp-to-pmtu out-interface=main-office protocol=tcp tcp-flags=syn
add action=change-mss chain=forward comment=MAIN-Mangle_MSS_Clamp_Secondary new-mss=clamp-to-pmtu out-interface=slave-office protocol=tcp tcp-flags=syn

# NAT for both ISPs and both tunnels
/ip firewall nat
add action=masquerade chain=srcnat comment=MAIN-NAT_Out_ISPs out-interface-list=WAN
add action=masquerade chain=srcnat comment=MAIN-NAT_Out_WG_Primary out-interface=main-office
add action=masquerade chain=srcnat comment=MAIN-NAT_Out_WG_Secondary out-interface=slave-office

# --- Routing: recursive failover -----------------------------------------------
# Every uplink has its own canary host, reachable only through that uplink:
#   ISP1 -> 8.8.8.8, ISP2 -> 8.8.4.4
#   WG primary -> 216.239.35.4 (Google NTP), WG secondary -> 162.159.200.123 (Cloudflare NTP)
# Default routes point at the canary (recursive) with check-gateway=ping,
# so a route is withdrawn when the uplink behind it stops passing traffic,
# not just when the link goes down.
# Blackholes at distance 10 keep a canary from "escaping" through another
# uplink when its own uplink dies (anti-flap).
/ip route
add comment=MAIN-GW_ISP1 dst-address=8.8.8.8/32 gateway=203.0.113.1 scope=10
add comment=MAIN-GW_ISP2 dst-address=8.8.4.4/32 gateway=203.0.113.2 scope=10
add check-gateway=ping comment=MAIN-Recursive_ISP1_Default distance=1 dst-address=0.0.0.0/0 gateway=8.8.8.8 scope=30 target-scope=11
add check-gateway=ping comment=MAIN-Recursive_ISP2_Backup distance=2 dst-address=0.0.0.0/0 gateway=8.8.4.4 scope=30 target-scope=11
add comment=MAIN-Route_NTP_Google_via_WG_Primary dst-address=216.239.35.4/32 gateway=main-office routing-table=main scope=10
add comment=MAIN-Route_NTP_Cloudflare_via_WG_Secondary dst-address=162.159.200.123/32 gateway=slave-office routing-table=main scope=10
add check-gateway=ping comment=MAIN-Recursive_WG_Primary_Default distance=1 dst-address=0.0.0.0/0 gateway=216.239.35.4 routing-table=via-vpn scope=30 target-scope=11
add check-gateway=ping comment=MAIN-Recursive_WG_Secondary_Backup distance=2 dst-address=0.0.0.0/0 gateway=162.159.200.123 routing-table=via-vpn scope=30 target-scope=11
add blackhole comment=MAIN-AntiFlap_ISP2_Blocker distance=10 dst-address=8.8.4.4/32
add blackhole comment=MAIN-AntiFlap_ISP1_Blocker distance=10 dst-address=8.8.8.8/32
add blackhole comment=MAIN-AntiFlap_WG_Primary_Blocker distance=10 dst-address=216.239.35.4/32 routing-table=main
add blackhole comment=MAIN-AntiFlap_WG_Secondary_Blocker distance=10 dst-address=162.159.200.123/32 routing-table=main
# Kill switch, layer 1: if both tunnels are down, via-vpn has only a blackhole.
add blackhole comment=MAIN-KillSwitch_VPN_Leak_Protection distance=10 dst-address=0.0.0.0/0 routing-table=via-vpn

# --- Management hardening ----------------------------------------------------
/ip service
set ftp disabled=yes
set telnet disabled=yes
set www disabled=yes
set api disabled=yes
set api-ssl disabled=yes
set ssh available-from=192.168.88.0/24,203.0.113.254/32 port=2222

# --- IPv6: RouterOS defconf firewall -----------------------------------------
/ipv6 firewall address-list
add address=::/128 comment="defconf: unspecified address" list=bad_ipv6
add address=::1/128 comment="defconf: lo" list=bad_ipv6
add address=fec0::/10 comment="defconf: site-local" list=bad_ipv6
add address=::ffff:0.0.0.0/96 comment="defconf: ipv4-mapped" list=bad_ipv6
add address=::/96 comment="defconf: ipv4 compat" list=bad_ipv6
add address=100::/64 comment="defconf: discard only " list=bad_ipv6
add address=2001:db8::/32 comment="defconf: documentation" list=bad_ipv6
add address=2001:10::/28 comment="defconf: ORCHID" list=bad_ipv6
add address=3ffe::/16 comment="defconf: 6bone" list=bad_ipv6
/ipv6 firewall filter
add action=accept chain=input comment="defconf: accept established,related,untracked" connection-state=established,related,untracked
add action=drop chain=input comment="defconf: drop invalid" connection-state=invalid
add action=accept chain=input comment="defconf: accept ICMPv6" protocol=icmpv6
add action=accept chain=input comment="defconf: accept UDP traceroute" dst-port=33434-33534 protocol=udp
add action=accept chain=input comment="defconf: accept DHCPv6-Client prefix delegation." dst-port=546 protocol=udp src-address=fe80::/10
add action=accept chain=input comment="defconf: accept IKE" dst-port=500,4500 protocol=udp
add action=accept chain=input comment="defconf: accept ipsec AH" protocol=ipsec-ah
add action=accept chain=input comment="defconf: accept ipsec ESP" protocol=ipsec-esp
add action=accept chain=input comment="defconf: accept all that matches ipsec policy" ipsec-policy=in,ipsec
add action=drop chain=input comment="defconf: drop everything else not coming from LAN" in-interface-list=!LAN
add action=accept chain=forward comment="defconf: accept established,related,untracked" connection-state=established,related,untracked
add action=drop chain=forward comment="defconf: drop invalid" connection-state=invalid
add action=drop chain=forward comment="defconf: drop packets with bad src ipv6" src-address-list=bad_ipv6
add action=drop chain=forward comment="defconf: drop packets with bad dst ipv6" dst-address-list=bad_ipv6
add action=drop chain=forward comment="defconf: rfc4890 drop hop-limit=1" hop-limit=equal:1 protocol=icmpv6
add action=accept chain=forward comment="defconf: accept ICMPv6" protocol=icmpv6
add action=accept chain=forward comment="defconf: accept HIP" protocol=139
add action=accept chain=forward comment="defconf: accept IKE" dst-port=500,4500 protocol=udp
add action=accept chain=forward comment="defconf: accept ipsec AH" protocol=ipsec-ah
add action=accept chain=forward comment="defconf: accept ipsec ESP" protocol=ipsec-esp
add action=accept chain=forward comment="defconf: accept all that matches ipsec policy" ipsec-policy=in,ipsec
add action=drop chain=forward comment="defconf: drop everything else not coming from LAN" in-interface-list=!LAN

# --- Policy-based routing ----------------------------------------------------
# Local subnets always use the main table (inter-VLAN traffic stays local).
# VLAN 1 and VLAN 10 are forced into via-vpn; VLAN 20 uses main (direct ISP).
# VLAN 1 goes through the VPN because the APs live there: by default they
# take DHCP/DNS in VLAN 1 and talk to the vendor cloud controller from it.
/routing rule
add action=lookup-only-in-table comment=MAIN-PBR_Local_VLAN1_Bypass dst-address=192.168.88.0/24 table=main
add action=lookup-only-in-table comment=MAIN-PBR_Local_VLAN10_Bypass dst-address=192.168.110.0/24 table=main
add action=lookup-only-in-table comment=MAIN-PBR_Local_VLAN20_Bypass dst-address=192.168.120.0/24 table=main
add action=lookup-only-in-table comment=MAIN-PBR_Force_VLAN1_to_VPN disabled=no src-address=192.168.88.0/24 table=via-vpn
add action=lookup-only-in-table comment=MAIN-PBR_Force_VLAN10_to_VPN disabled=no src-address=192.168.110.0/24 table=via-vpn

/system clock
set time-zone-name=Europe/Kiev
/system note
set show-at-login=no

# --- Schedulers --------------------------------------------------------------
/system scheduler
# Stale connection flusher every 30 s
add comment=MAIN-Scheduler_WG_Watchdog !days interval=30s name=MAIN-Sched_WG_Watchdog on-event=MAIN-WG_Watchdog policy=ftp,reboot,read,write,policy,test,password,sniff,sensitive,romon start-date=2026-01-01 start-time=00:00:00
# Weekly preventive reboot. Small RouterOS boxes in practice start to
# misbehave after long uptimes (logs and RAM fill up); one reboot a week
# at night keeps them stable.
add comment=MAIN-Weekly_Preventive_Reboot !days interval=1w name=MAIN-Weekly_Reboot on-event="/system reboot" policy=ftp,reboot,read,write,policy,test,password,sniff,sensitive,romon start-date=2026-01-04 start-time=22:00:00
/tool mac-server
set allowed-interface-list=LAN
/tool mac-server mac-winbox
set allowed-interface-list=LAN

# --- ISP monitoring: Telegram alerts -------------------------------------------
# Netwatch pings each ISP's canary and sends a message to a Telegram bot
# when an ISP goes down or comes back.
/tool netwatch
add comment=MAIN-Monitor_ISP1 down-script=":local botToken \"{TG-token}\"; :local chatID \"{chat-ID}\"; :local text \"%E2%9D%8C%20%3Cb%3EISP1%20(MAIN)%20DOWN!%3C/b%3E%0A%D0%9F%D0%B5%D1%80%D0%B5%D0%B9%D1%88%D0%BB%D0%B8%20%D0%BD%D0%B0%20%D1%80\
    %D0%B5%D0%B7%D0%B5%D1%80%D0%B2.\"; /tool fetch url=\"https://api.telegram.org/bot\$botToken/sendMessage\?chat_id=\$chatID&parse_mode=HTML&text=\$text\" keep-result=no" host=8.8.8.8 interval=10s timeout=2s type=simple up-script=":local botToken \"{TG-token}\"; :local chatID \"{chat-ID}\"; :local text \"%E2%9C%85%20%3Cb%3EISP1%20(MAIN)%20UP!%3C/b%3E%0A%D0%9F%D0%BE%D0%B2%D0%B5%D1%80%D0%BD%D1%83%D0%BB%D0%B8%D1%81%D1%8F%20%D0%BD%D0%B0%20%D0%BE%D1%81%D0%BD%D0%BE%D0%B2%D0%BD%D0%B8%D0%B9.\"; /tool fetch url=\"https://\
    api.telegram.org/bot\$botToken/sendMessage\?chat_id=\$chatID&parse_mode=HTML&text=\$text\" keep-result=no"
add comment=MAIN-Monitor_ISP2 down-script=":local botToken \"{TG-token}\"; :local chatID \"{chat-ID}\"; :local text \"%E2%9D%8C%20%3Cb%3EISP2%20(BACKUP)%20DOWN!%3C/b%3E%0A%D0%A0%D0%B5%D0%B7%D0%B5%D1%80%D0%B2%D0%BD%D0%B8%D0%B9%20%D0%BA%D0%B0%\
    D0%BD%D0%B0%D0%BB%20%D0%B2%D0%BF%D0%B0%D0%B2.\"; /tool fetch url=\"https://api.telegram.org/bot\$botToken/sendMessage\?chat_id=\$chatID&parse_mode=HTML&text=\$text\" keep-result=no" host=8.8.4.4 interval=10s timeout=2s type=simple up-script=":local botToken \"{TG-token}\"; :local chatID \"{chat-ID}\"; :local text \"%E2%9C%85%20%3Cb%3EISP2%20(BACKUP)%20UP!%3C/b%3E%0A%D0%A0%D0%B5%D0%B7%D0%B5%D1%80%D0%B2%D0%BD%D0%B8%D0%B9%20%D0%BA%D0%B0%D0%BD%D0%B0%D0%BB%20%D0%B2%20%D0%BD%D0%BE%D1%80%D0%BC%D1%96.\"; /tool fetch u\
    rl=\"https://api.telegram.org/bot\$botToken/sendMessage\?chat_id=\$chatID&parse_mode=HTML&text=\$text\" keep-result=no"
