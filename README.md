# SMB office infrastructure: MikroTik, Proxmox VDI, Tailscale

Freelance / consulting project for a small company: I designed and built the
infrastructure, ran it as the only infrastructure engineer for a while, and then
handed it over to the client's IT specialist. Two offices, about 30 remote
Windows desktops, a self-hosted chat and file storage.

This repository is a sanitized case study. Real names, domains, public IPs,
keys and tokens are removed; public addresses use `203.0.113.0/24` (RFC 5737).

## Highlights

- **Office network on MikroTik RB5009:** VLAN-based policy routing. Some
  VLANs always go through a VPN, others go out directly, with a two-layer
  kill switch so VPN traffic never leaks to the ISP.
- **Failover on two levels:** dual ISP and dual VPN tunnels with recursive
  routes, health checks through a dedicated canary host per uplink, and
  anti-flap blackholes. ISP state changes go to Telegram.
- **VDI on Proxmox VE:** 30 Windows 10 VMs cloned from a template,
  encrypted ZFS unlocked at boot by Tang/Clevis (network-bound disk
  encryption), and a watchdog that restarts VMs stuck in Tailscale.
- **Zero-trust access with Tailscale:** Proxmox UI reachable only from the
  tailnet, passkey login for users, GitHub + TOTP for the admin, exit nodes
  on separate VPSes.
- **Encrypted backups with a tested restore:** app server on LUKS, backups as
  age-encrypted archives pulled to the admin machine over rsync.
- **Full handover:** documentation, a secrets inventory in Bitwarden,
  payment tracking and a credential-rotation checklist.

## How it evolved

There was no big-bang design. The infrastructure grew with the company, in
iterations, mostly during on-site visits to connect hardware:

- **Start:** one office, about 10 remote desktops, a single VPN tunnel.
- **Growth:** a second office; VDI scaled to about 30 desktops through a golden
  image and a template.
- **Hardening:** a backup tunnel with failover, a two-layer kill switch,
  encrypted storage, monitoring and alerts.
- **Handover:** documentation, a secrets inventory and a credential-rotation
  checklist for the client's IT specialist.

Each visit also brought improvements based on what I had learned since the
last one.

### Incident: a switching loop takes the office down

After an emergency near the office I came on site, checked all the hardware and
reconnected it. The next morning the client called: nothing worked.

- **Diagnosis:** I connected to the MikroTik over SSH and found a layer-2 loop.
  A person on site had re-plugged the Wi-Fi equipment and connected the network
  to itself.
- **Fix:** I drove to the office and pulled the cable that closed the loop.
- **Follow-up:** I redesigned the office network into VLANs with clear port
  roles (AP trunks vs access ports), which is the layout in this repository.

Lesson: in a small office, people on site will touch the cables. The network
has to be designed so that the obvious mistake is hard to make and easy to
diagnose remotely.

## Architecture

```mermaid
flowchart TB
    subgraph office["Office (x2), MikroTik RB5009"]
        ap["Wi-Fi APs behind PoE switches<br/>VLAN 1 untagged, VLAN 10/20 tagged"]
        rtr["MikroTik RB5009<br/>policy routing, kill switch"]
        ap --> rtr
    end

    rtr -- "VLAN 1, 10 (via-vpn table)" --> wg1["WireGuard primary<br/>commercial VPN"]
    rtr -. "failover" .-> wg2["WireGuard secondary<br/>self-hosted hub VPS"]
    rtr -- "VLAN 20 (main table)" --> isp["ISP1 / ISP2<br/>recursive failover"]

    subgraph tailnet["Tailscale tailnet"]
        pve["Proxmox VE<br/>30 Windows VDI, template, golden image<br/>Nextcloud + Collabora<br/>ZFS encrypted"]
        app["App VPS (Docker, LUKS)<br/>Rocket.Chat, RustDesk relay,<br/>Telegram bridge, Nginx Proxy Manager"]
        exit["2 exit-node VPSes"]
        admin["Admin workstation"]
    end

    tang["Tang VPS"] -- "unlocks ZFS at boot (Clevis)" --> pve
    pve -- "VDI egress" --> exit
    admin -- "backup script, rsync of .tar.gz.age" --> app
```

## Repository layout

```
configs/mikrotik/main-office.rsc   RouterOS 7 export of the main office router, commented
scripts/vm_watchdog.sh             Proxmox VM watchdog over Tailscale
systemd/vm_watchdog.service        oneshot unit for the watchdog
systemd/vm_watchdog.timer          runs it every 5 minutes
```

## Key design decisions

### 1. Policy routing by VLAN

| VLAN | Purpose | Route |
| --- | --- | --- |
| 1 (untagged) | AP management | VPN |
| 10 | Wi-Fi, "through VPN" | VPN |
| 20 | Wi-Fi and wired, "direct" | ISP |

Every AP broadcasts both networks, so users pick VPN or direct per device.
VLAN 1 goes through the VPN because the APs live there: by default they take
DHCP/DNS in VLAN 1 and reach the vendor's cloud controller from it.

Routing rules send VLAN 1 and 10 to a separate table `via-vpn`. Traffic to local
subnets always uses the main table, so devices in different VLANs still reach
each other without going through the tunnel.

### 2. Kill switch in two layers

1. **Routing:** the `via-vpn` table ends with a blackhole default route
   (distance 10). If both tunnels are down, VPN traffic is dropped instead of
   falling back to the ISP.
2. **Firewall:** forward rules drop traffic from VPN subnets towards any WAN
   interface.

Switching an office to "everything direct" means disabling the routing rules
and these firewall rules, which takes one command each.

### 3. Failover with recursive routes

Each uplink has its own canary host that is routed only through that uplink:

| Uplink | Canary |
| --- | --- |
| ISP1 | 8.8.8.8 |
| ISP2 | 8.8.4.4 |
| WireGuard primary | 216.239.35.4 (Google NTP) |
| WireGuard secondary | 162.159.200.123 (Cloudflare NTP) |

Default routes point at the canary with `check-gateway=ping`, so a route is
withdrawn when the uplink stops passing traffic, not only when the cable goes
down. Blackhole routes for each canary stop it from escaping through another
uplink (anti-flap). A RouterOS script flushes conntrack entries of a dead tunnel
every 30 seconds, so clients move to the backup tunnel at once.

### 4. No DNS leaks

VPN VLANs use the router as DNS, and the router forwards to the VPN provider's
public resolvers. The direct VLAN gets a public resolver.

### 5. Inter-VLAN traffic is allowed on purpose

Laptops on Wi-Fi need wired devices in other VLANs: NAS, Veyon, printers, the
solar inverter. Splitting VLANs here is about routing to the internet, not about
isolating users from each other.

### 6. Weekly preventive reboot

Small RouterOS boxes in practice start to misbehave after long uptimes: logs
and RAM fill up. One reboot a week at night kept them stable. This is a
pragmatic choice for small office routers, not something I would do on core
network equipment.

### 7. Access: Tailscale first, SSH by key as a fallback

- Proxmox web UI is blocked from everything except the tailnet.
- Rocket.Chat and RustDesk are used only over Tailscale; ports 80/443 on the
  app server are closed. TLS certificates come from Nginx Proxy Manager with a
  Cloudflare DNS challenge (DNS-only records), so no inbound HTTP is needed.
- SSH (port 22, key only) stays open on servers as a second way in that does
  not depend on Tailscale. Tailscale SSH had a security fix shortly before, and
  I did not want access to rest on one product.
- Users log in to Tailscale with a passkey stored in a separate Bitwarden
  account. The admin logs in with GitHub + TOTP.
- The routers accept SSH on a non-standard port, only from the management VLAN
  and from a whitelist of fixed IPs (for example, a Tailscale exit node with a
  stable address). Both offices use the same configuration.

### 8. Encryption at rest and backups

- **Proxmox:** encrypted ZFS pool, unlocked at boot by Clevis with a key from a
  Tang server on a separate VPS (network-bound disk encryption). The host
  reboots unattended, but a stolen disk is useless.
- **App VPS:** LUKS. A restore script unlocks the volume and restarts the
  containers.
- **Backups:** a script on the admin machine connects to the app server, stops
  the containers, packs the data into `tar.gz`, encrypts it with `age` and pulls
  the archive back over `rsync`. The restore procedure was tested in practice.

### 9. VDI lifecycle and watchdog

- VM 100 is the golden image: updated Windows with most of the software.
- VM 252 is the template: the golden image plus a saved login to the users'
  Bitwarden and a connected Tailscale. New user desktops are cloned from it.
- `vm_watchdog.sh` runs every 5 minutes from a systemd timer. For every running
  VM older than 5 minutes it does several `tailscale ping`s, and if all fail it
  force-stops and starts the VM. The uptime check uses the QEMU process age, so
  it never kills a VM that is still booting.

## Trade-offs and what I would improve

Every upgrade here costs money, time, and a learning curve for whoever runs the
system after me. For a small client the bar is simple: it works and no data is
lost. So I judged each idea by cost and by how hard it would be for my successor.

### Considered and left out on purpose

- **Headscale (self-hosted control plane).** More control and no vendor
  dependency, but another server to pay for and a much steeper curve: the next
  admin would manage ACLs, nodes and keys from the command line only.
  Tailscale's admin panel is easier to hand over.
- **NAS for backups and storage.** Extra hardware cost the client was not
  interested in while the current setup worked and kept the data safe.
- **Proxmox cluster for live migration.** Real high availability for the VDI,
  but at least one more server. Not justified for this budget.

### Realistic next steps

- **A lightweight Linux "beacon" VM in the tailnet.** One small VM, joined to
  Tailscale with an exit node, that does not affect anyone's work and constantly
  checks the network from a user's point of view: DNS resolution, each exit
  node, tunnels. Metrics go to Prometheus + Grafana with alerts.

  Why it matters: the tailnet uses DNS override (to avoid DNS leaks), with the
  VPN provider's resolvers. If those resolvers go down, Tailscale still connects,
  but no device in the tailnet can reach the internet, and nothing tells the
  admin why. The beacon would catch this at once. Adding a second resolver is the
  quick fix; the beacon is how you find out.

  An agent on every Windows VM would give more detail, but it means more work,
  more cost and more to learn for the next admin. One beacon VM gives most of the
  value for a fraction of that.
- **More triggers and alerts** on top of the existing Telegram ISP alerts.
- **Tighter access controls:** restrict who can reach the Tang server, and add
  authenticator-app 2FA for more user logins.

### Smaller technical debt

- Keep RouterOS exports in git with a scheduled export and diff.
- Run backups on a schedule with an off-site copy and automatic restore tests.
- Match connections exactly in the RouterOS conntrack flusher: it uses a regex
  on the tunnel IP, and unescaped dots also match neighbouring addresses.
