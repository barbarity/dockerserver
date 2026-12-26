# Architecture and rebuild guide

How the home server fits together, why it is built this way, and how to set it up again. The compose files are the source of truth for containers. This file covers what they can't show: the settings made by hand in Cloudflare, Portainer, Immich and Bazarr.

This repo is public. Never commit tokens, passwords or share links.

## Overview

```mermaid
flowchart LR
  visitor([Visitor with a share link]) --> cf[Cloudflare<br/>share.jomafamily.com]
  home([Home LAN]) --> traefik

  subgraph vm[Docker VM 10.185.0.202]
    subgraph edge[edge network]
      cloudflared
      ipp[immich-public-proxy]
      upload[immich-public-upload]
    end
    traefik["Traefik<br/>*.lab.jomafamily.com"]
    immich[immich-server]
    apps[Radarr, Sonarr, Bazarr, ...]
  end

  subgraph nas[NAS 10.185.0.33]
    plex[Plex, Deluge, NZBGet]
    data[("/volume1/data")]
  end

  cloudflared -- outbound tunnel --> cf
  cloudflared --> ipp --> immich
  cloudflared -- "/upload" --> upload --> immich
  traefik --> immich
  traefik --> apps
  traefik --> plex
  immich -- NFS --> data
  apps -- NFS --> data
```

| Host | Address | Runs |
| --- | --- | --- |
| Synology DS920+ | 10.185.0.33 | Files, Plex and downloads (`nas` stack) |
| Docker VM (Proxmox VM 101) | 10.185.0.202 | Everything else (`vm` stack) and Portainer |
| Home Assistant OS VM | 10.185.0.201 | Home Assistant and Matter |

| Address | Reachable from | Goes through |
| --- | --- | --- |
| `*.lab.jomafamily.com` | Home network only | Traefik |
| `share.jomafamily.com` | Internet | Cloudflare Tunnel, only to the two Immich proxies |

## What is not in this repo

Keep these somewhere safe. Without them a rebuild means starting that part again.

| What | Where it lives |
| --- | --- |
| Values for each `.env.sample` | Portainer stack variables. Keep a copy in a password manager. |
| App settings and databases | `/opt/docker` on the VM and `/volume1/docker` on the NAS |
| Photos and Immich database dumps | `/volume1/data/photos` on the NAS |
| Tunnel, routes and cache rule | Cloudflare (steps below) |
| Bazarr languages and translation | Bazarr's web UI, saved in `/opt/docker/bazarr/config` (steps below) |

## Rebuild order

1. **NAS:** restore `/volume1/data` if needed, then deploy the `nas` stack in Portainer.
2. **VM:** install Docker and Portainer. Mount `10.185.0.33:/volume1/data` at `/mnt/data` over NFS, as a single mount.
3. **App data:** restore `/opt/docker` on the VM. Copy `vm/traefik/dynamic/host-services.yml` to `/opt/docker/traefik/dynamic/`.
4. **DNS:** make sure `*.lab.jomafamily.com` resolves to 10.185.0.202 at home.
5. **`vm` stack:** create it in Portainer from this repo, with compose path `vm/docker-compose.yaml` and the variables from `vm/.env.sample`.
6. **Immich:** if `/opt/docker/immich/postgres` is lost, Immich starts with an empty database and shows its welcome screen. Choose **Restore from backup** there and pick the latest dump. By default Immich writes one every night to `/volume1/data/photos/backups` and keeps 14.
7. **Public sharing and Bazarr:** follow the sections below.

## Public photo sharing

People with a link can view Immich albums, and upload to them if the link allows it, at `https://share.jomafamily.com`.

### Why it works this way

- **Cloudflare Tunnel:** `cloudflared` connects outwards, so no router ports are open.
- **Immich Public Proxy:** the internet reaches two small proxies, never Immich's login or API. They hold no API key and only serve what a share link allows.
- **Separate upload container:** the gallery stays read-only. Stopping `immich-public-upload` turns off all visitor uploads.
- **Hostname outside `lab`:** Cloudflare's free certificate covers one subdomain level, so `share.lab.jomafamily.com` would not work.
- **No firewall rules on the VM:** considered and left out as too much upkeep for a home setup. If more services become public, move them to their own VM or VLAN instead.

### What protects the rest of the network

Anyone who controls the Cloudflare account could add a route to other services on the LAN, so:

- Two-factor authentication stays on in Cloudflare.
- The tunnel has exactly two routes. Never add one to `immich-server` or anything else.
- Radarr, Sonarr, Bazarr, Portainer and the NAS ask for a login even on the LAN. In Radarr and Sonarr, **Authentication Required** is **Enabled**, not "Disabled for Local Addresses".

### Set it up in Cloudflare

1. **Create the tunnel.** Go to **Networking > Tunnels > Create Tunnel** and name it `immich-share`. Don't run the install command it shows. Copy the long string at the end: that is the token.
2. **Deploy.** Set `CLOUDFLARE_TUNNEL_TOKEN` in the `vm` stack in Portainer and redeploy. The tunnel should show as **Healthy**.

   If the `cloudflared` log says `"cloudflared tunnel run" requires the ID or name of the tunnel`, the token is empty in the container. Check the variable name in the stack, then remove the `cloudflared` container (it stores nothing) and redeploy the stack so it is created again.
3. **Add the routes.** Open the tunnel, then **Routes > Add route > Published application**. Add both in this order:

   | Subdomain | Domain | Path | Service URL |
   | --- | --- | --- | --- |
   | `share` | `jomafamily.com` | `^/upload` | `http://immich-public-upload:3000` |
   | `share` | `jomafamily.com` | *(empty)* | `http://immich-public-proxy:3000` |

4. **Turn off caching.** Open `jomafamily.com`, then **Caching > Cache Rules > Create rule**. Set **Hostname** equals `share.jomafamily.com` and **Cache eligibility** to **Bypass cache**. Without it, videos and downloads can fail and Cloudflare may keep copies of photos.

### Set it up in Immich

1. In **Administration > Settings > Server Settings**, set **External domain** to `https://share.jomafamily.com`.
2. For each link, set a password and an expiry date. Turn on **Allow public user to upload** only when needed.

Uploaded files belong to the owner of the link and use their storage. For albums that accept uploads, use a separate Immich user with a storage quota.

### Check it

| URL | Expected | If not |
| --- | --- | --- |
| `https://share.jomafamily.com/share/healthcheck` | `ok` | Check the tunnel is healthy and `immich-public-proxy` is running |
| `https://share.jomafamily.com/upload/healthcheck` | `upload-ok` | If blank, the `/upload` route is missing or below the gallery route |

Then open a link on mobile data and upload a photo. It can take a few minutes to appear in the gallery.

### Limits

- Files up to 500 MB each, and 10 GB per hour for each link (the upload service's defaults).
- Uploads go in 50 MB chunks (`chunkSize`) because Cloudflare refuses requests over 100 MB.
- Cloudflare decrypts the traffic, and its terms restrict serving a lot of video.

### Turn it off or replace the token

- **Stop public access now:** stop the `cloudflared` container.
- **Token leaked:** open the tunnel's **Overview** tab in Cloudflare, press **Rotate token** and tick **Also disconnect existing replicas**. Then update `CLOUDFLARE_TUNNEL_TOKEN` in Portainer and redeploy.

## Lithuanian subtitles in Bazarr

Few titles have Lithuanian subtitles. For chosen titles, Bazarr looks for them first, and if there are none it translates the English ones with Gemini.

1. **Languages:** in **Settings > Languages**, add English and Lithuanian to **Languages Filter**.
2. **Profiles:** keep Lithuanian out of the normal profile. Create a second profile with English and Lithuanian, tag `lt`, set to keep searching for all unmet requirements.
3. **Tags:** turn on **Tag-Based Automatic Language Profile Selection** for Series and Movies.
4. **Translator:** in **Settings > Providers > Translating**, choose Gemini, set the model (`gemini-helium` in December 2026) and add the API key.
5. **Fallback:** in the same section, turn on the option to translate a fallback subtitle, with source language `en`.
6. **Upgrades:** in **Settings > Subtitles**, turn off **Upgrade Manually Downloaded or Translated Subtitles**, so the same file isn't translated and paid for again.

To translate a title, add the `lt` tag in Radarr or Sonarr.

**Cost warning:** the fallback applies to every missing language in every profile. Check **Wanted** in Bazarr before turning it on, and set a spending alert for the Gemini API.

Lingarr was considered and left out, because Bazarr translates by itself. It is worth another look if custom prompts or DeepL are needed.
