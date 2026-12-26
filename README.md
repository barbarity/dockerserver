# Docker Compose Configuration for Media and Automation Services

## Layout

The services are split into two Portainer Git stacks:

| Stack | Host | Compose file | Services |
| --- | --- | --- | --- |
| `nas` | Synology DS920+ (10.185.0.33) | `nas/docker-compose.yaml` | Plex (Quick Sync), Deluge, NZBGet, Watchtower |
| `vm` | Proxmox Docker VM (10.185.0.202) | `vm/docker-compose.yaml` | Traefik, Radarr, Sonarr, Bazarr, Prowlarr, Profilarr, Tautulli, Actual Server, Actual MCP, Immich, Immich Public Proxy, cloudflared, Watchtower |

The NAS keeps only what needs the disks or the iGPU. The VM runs the automation and reaches the media over NFS: `10.185.0.33:/volume1/data` is mounted at `/mnt/data` as a single mount, so hardlinks and moves between `/data/torrents` and `/data/media` still happen on the NAS. App configs on the VM stay on local disk (`/opt/docker`), never on NFS.

Home Assistant runs as Home Assistant OS in its own Proxmox VM (10.185.0.201), with Matter as an add-on.

Traefik on the VM routes `*.lab.jomafamily.com`. VM apps are routed by Docker labels; Plex, Deluge, NZBGet (NAS) and Home Assistant are routed by IP in `vm/traefik/dynamic/host-services.yml`. Copy that file to `${DOCKER_ROOT}/traefik/dynamic/` on the VM. Each folder has its own `.env.sample`.

The per-service notes below still apply; paths now come from `DOCKER_ROOT` and `DATA_ROOT` in each stack's `.env`.

---

## **Prerequisites**
1. **Docker and Docker Compose**: Ensure you have Docker and Docker Compose installed on your system.
2. **Environment Variables**: Create a `.env` file in the same directory as this `docker-compose.yml` file and define the following variables:
   ```env
   PUID=1000             # Your user ID
   PGID=1000             # Your group ID
   TIMEZONE=Europe/London # Your time zone
   PLEX_CLAIM=claim-token # Replace with your Plex claim token (optional)
   ```

3. **Volumes**: Ensure the host paths (`/volume1/docker/...` and `/volume1/data/...`) exist and are accessible.

---

## **Services**

### **1. Watchtower**
Automatically updates your Docker containers.
- **Image**: `nickfedor/watchtower` (maintained fork; the original `containrrr/watchtower` no longer works with Docker 29)
- **Volumes**: 
  - `/var/run/docker.sock:/var/run/docker.sock`

---

### **2. Bazarr**
Subtitle management for your movies and TV shows.
- **Image**: `lscr.io/linuxserver/bazarr:latest`
- **Ports**: `6767:6767`
- **Volumes**:
  - `/volume1/docker/bazarr/config:/config`
  - `/volume1/data/media/movies:/movies`
  - `/volume1/data/media/tv:/tv`

---

### **3. Deluge**
A lightweight torrent client.
- **Image**: `lscr.io/linuxserver/deluge:latest`
- **Ports**:
  - `8112:8112` (Web UI)
  - `6881:6881` (Torrent traffic, TCP/UDP)
- **Volumes**:
  - `/volume1/docker/deluge/config:/config`
  - `/volume1/data/torrents:/downloads`

---

### **4. Prowlarr**
Indexer manager for your media automation.
- **Image**: `lscr.io/linuxserver/prowlarr:latest`
- **Ports**: `9696:9696`
- **Volumes**:
  - `/volume1/docker/prowlarr/config:/config`

---

### **5. Jackett**
Bridges various torrent indexers with apps like Radarr and Sonarr.
- **Image**: `lscr.io/linuxserver/jackett:latest`
- **Ports**: `9117:9117`
- **Volumes**:
  - `/volume1/docker/jackett/config:/config`
  - `/volume1/data/torrents/blackhole:/downloads`

---

### **6. Plex**
Media server for streaming your content.
- **Image**: `lscr.io/linuxserver/plex:latest`
- **Network Mode**: `host` (for better performance)
- **Devices**: 
  - `/dev/dri:/dev/dri` (for hardware acceleration)
- **Volumes**:
  - `/volume1/docker/plex/config:/config`
  - `/volume1/data/media/tv:/tv`
  - `/volume1/data/media/movies:/movies`

---

### **7. Tautulli**
Monitor Plex server usage.
- **Image**: `lscr.io/linuxserver/tautulli:latest`
- **Ports**: `8181:8181`
- **Volumes**:
  - `/volume1/docker/tautulli/config:/config`

---

### **9. Radarr**
Movie collection manager for automated downloading.
- **Image**: `lscr.io/linuxserver/radarr:latest`
- **Ports**: `7878:7878`
- **Volumes**:
  - `/volume1/docker/radarr/config:/config`
  - `/volume1/data:/data`

---

### **10. Sonarr**
TV series collection manager for automated downloading.
- **Image**: `lscr.io/linuxserver/sonarr:latest`
- **Ports**: `8989:8989`
- **Volumes**:
  - `/volume1/docker/sonarr/config:/config`
  - `/volume1/data:/data`

---

### **11. Home Assistant**
Home automation platform.
- **Image**: `lscr.io/linuxserver/homeassistant:latest`
- **Network Mode**: `host`
- **Volumes**:
  - `/volume1/docker/homeassistant/config:/config`

---

### **12. Actual Server**
Self-hosted budgeting server ([Actual Budget](https://actualbudget.com/)).
- **Image**: `docker.io/actualbudget/actual-server:latest`
- **Ports**: `5006:5006`
- **Volumes**:
  - `/volume1/docker/actualserver:/data`

---

### **13. Actual MCP**
Exposes your Actual Budget data over the [Model Context Protocol](https://github.com/s-stefanov/actual-mcp), so Claude Code (or any MCP-compatible client) can read and update accounts, transactions, categories, payees, and rules.
- **Image**: `sstefanov/actual-mcp:latest`
- **Connects to**: `actualserver` over the internal docker network (no separate Actual credentials needed beyond the sync password)
- **Ports**: `3031:3000`
- **Volumes**:
  - `/volume1/docker/actual-mcp:/data` (local sync cache)
- **Environment**: `ACTUAL_PASSWORD`, `ACTUAL_BUDGET_SYNC_ID`, `BEARER_TOKEN` (see `.env.sample`)
- **Write access** is enabled (`--enable-write`), and requests must carry a bearer token (`--enable-bearer`) since the port is reachable on the LAN.

To connect Claude Code to it from your machine:
```bash
claude mcp add --transport http actual-budget http://<home-server-ip>:3031/mcp \
  --header "Authorization: Bearer <ACTUAL_MCP_BEARER_TOKEN>"
```

⚠️ Only forward port `3031` beyond your LAN if you understand the risk — it grants read/write access to your family's financial data.

---

### **14. Immich**
Self-hosted photo and video library ([Immich](https://immich.app/)), on the Docker VM at `https://photos.${DOMAIN}` (LAN port `2283`).
- **Containers**: `immich-server`, `immich-machine-learning` (search/faces), `immich-redis` (Valkey), `immich-db` (Postgres with VectorChord)
- **Library**: `${IMMICH_UPLOAD_LOCATION}` (default `/mnt/data/photos`, i.e. `/volume1/data/photos` on the NAS over NFS). Create that folder on the NAS first; the server runs as `PUID:PGID` so NFS does not squash writes.
- **Database and model cache**: `${DOCKER_ROOT}/immich/postgres` and `${DOCKER_ROOT}/immich/model-cache` on the VM's local disk. Immich does not support network shares for the database.
- **Environment**: `IMMICH_VERSION`, `IMMICH_UPLOAD_LOCATION`, `IMMICH_DB_PASSWORD` (see `vm/.env.sample`)
- **Upgrades are manual**: Watchtower is disabled on these containers. Read the release notes, bump `IMMICH_VERSION`, redeploy the stack.
- **Backups**: the library is on the NAS (cover `/volume1/data/photos` in your NAS backup); the database is regenerable-but-slow, so also back up `${DOCKER_ROOT}/immich/postgres` or use Immich's built-in DB dumps (written into the library).
- First user to register becomes admin. Set the external domain in Administration > Settings > Server Settings to `https://share.jomafamily.com` so share links use the public proxy (see below).

---

### **15. Immich public sharing**
Lets people outside the LAN open Immich share links, and optionally upload to them, at `https://share.jomafamily.com`. Immich itself stays private.
- **Containers**: `cloudflared` (outbound tunnel, no router ports), `immich-public-proxy` (read-only gallery), `immich-public-upload` (visitor uploads)
- **Environment**: `CLOUDFLARE_TUNNEL_TOKEN` (see `vm/.env.sample`)
- **Tunnel routes**, in this order, both on `share.jomafamily.com`:
  1. Path `^/upload` → `http://immich-public-upload:3000`
  2. No path → `http://immich-public-proxy:3000`
- **Cache rule**: bypass the cache for the whole hostname, so videos and downloads work and Cloudflare keeps no copies.
- **Check**: `/share/healthcheck` answers `ok` and `/upload/healthcheck` answers `upload-ok`.
- **Firewall**: `vm/firewall/` limits the `edge` network to the internet. Copy `edge-firewall.sh` to `/usr/local/sbin/` and `edge-firewall.service` to `/etc/systemd/system/` on the VM, then run `systemctl enable --now edge-firewall`.
- **Uploads** need "Allow public user to upload" on the share link. Files go to the link owner's library, so use a separate Immich user with a quota for upload albums.

⚠️ Never add a tunnel route to `immich-server` or any other service.

---

## **Usage**
1. Start the containers with:
   ```bash
   docker-compose up -d
   ```
2. Access the services through their respective ports (e.g., Plex at `http://<host-ip>:32400`).

## **Notes**
- Adjust file permissions to ensure the `PUID` and `PGID` match your system's user/group.
- Update services automatically with Watchtower or manually as needed.