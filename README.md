# RTPtoRTPC — camera RTP → RTSP relay

Makes the existing cameras' raw **RTP multicast** streams available as
**RTSP** URLs that the Android application can play.

> **Terminology, once and for all:** the cameras send **RTP** (raw video
> packets — what VLC plays at `rtp://239.x.x.x:port`). The Android app wants
> **RTSP** (`rtsp://server:8554/cam-01` — a session protocol that *delivers*
> RTP in a way players can negotiate). What's informally called "RTPC" is
> RTSP. This relay bridges the two without touching the video itself: no
> transcoding, no quality loss, near-zero CPU.

```
 cameras ──RTP multicast──> ethernet/fiber ──> [ server A ]──┐
   (unchanged)                             └─> [ server B ]──┤ shared VIP
                                                             ▼
                                            rtsp://10.0.0.50:8554/cam-01
                                                             │
                                              Android app / monitors (RTSP)
```

Built on [MediaMTX](https://github.com/bluenviron/mediamtx) (single-binary
media server) + ffmpeg (per-camera ingest, stream copy only), glued together
by one human-editable camera list. Runs as a systemd service on the two
Ubuntu central servers; keepalived moves a virtual IP between them for
automatic failover.

## Quick start (lab staging, internet available)

```bash
git clone <this repo> && cd RTPtoRTPC
sudo ./scripts/install.sh
```

That installs MediaMTX + dependencies, a starter camera list, and starts the
`rtsp-relay` service. Then:

1. Edit **`/etc/rtsp-relay/cameras.yml`** — one entry per camera:

   ```yaml
   cameras:
     - name: cam-01
       source: rtp://239.10.10.1:5004    # same address that works in VLC
   ```

2. Apply: `sudo rtsp-relay-apply`
3. Verify: `rtsp-relay-check cam-01`
4. Play it: `rtsp://<server-ip>:8554/cam-01` (VLC, ffplay, or the app)

Repeat the install on the second server, then set up the failover VIP:
[docs/FAILOVER.md](docs/FAILOVER.md).

## Day-to-day operations

| Task | How |
|------|-----|
| Add / rename / remove a camera | edit `/etc/rtsp-relay/cameras.yml`, then `sudo rtsp-relay-apply` (running streams for unchanged cameras are not interrupted; mistakes are rejected before anything is touched) |
| Check a camera | `rtsp-relay-check <name>` (add `--source` to test the camera feed itself) |
| See logs | `journalctl -u rtsp-relay -f` |
| Camera that won't play as bare `rtp://` | needs an SDP file — [sdp/README.md](sdp/README.md) |
| Something's broken | [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) |

## Field upgrades (no internet)

On any internet-connected machine:

```bash
./scripts/make-offline-bundle.sh        # -> dist/rtsp-relay-offline-*.tar.gz
```

Copy the bundle to the server, then:

```bash
tar -xzf rtsp-relay-offline-*.tar.gz
cd rtsp-relay && sudo ./scripts/install.sh
```

The installer prefers the bundled MediaMTX tarball and never overwrites the
server's existing camera list. (ffmpeg/python3 come from apt during lab
staging and persist through field upgrades.)

## Capacity notes (32 cameras / 200 viewers)

Nothing here transcodes, so CPU is a non-issue; **network out** is the number
to watch. Each viewer costs one camera-bitrate of unicast upstream from the
serving server:

- 200 viewers × 4 Mbps camera ≈ **800 Mbps** — tight on a 1 GbE uplink,
  trivial on 10 GbE.
- Ingest side: 32 cameras × 4 Mbps = 128 Mbps regardless of viewer count
  (with the default `on_demand: true`, only watched cameras are ingested).

If viewer load ever approaches the uplink: split viewers across both servers
(both are always fully capable — see the end of
[docs/FAILOVER.md](docs/FAILOVER.md)), or have heavy multi-viewer walls use
RTSP's multicast delivery (MediaMTX supports it out of the box; players
request it via transport settings).

## Android app integration

`rtsp://<VIP>:8554/<camera-name>`, RTSP forced over TCP, with auto-reconnect.
Code snippets for ExoPlayer/Media3 and libVLC: [docs/ANDROID.md](docs/ANDROID.md).

## Repository layout

| Path | Purpose |
|------|---------|
| `cameras.yml` | starter camera list (the live copy is `/etc/rtsp-relay/cameras.yml`) |
| `scripts/install.sh` | install/upgrade everything (online or offline) |
| `scripts/apply-config.sh` | installed as `rtsp-relay-apply` |
| `scripts/check-stream.sh` | installed as `rtsp-relay-check` |
| `scripts/generate_config.py` | renders + validates the MediaMTX config from `cameras.yml` |
| `scripts/relay-health.sh` | health probe used by keepalived |
| `scripts/make-offline-bundle.sh` | builds the offline install bundle |
| `systemd/rtsp-relay.service` | the service unit |
| `config/keepalived/` | failover configs for servers A and B |
| `sdp/` | SDP templates for cameras with raw (non-self-describing) RTP |
| `docs/` | Android integration, failover setup, troubleshooting |
| `vendor/` | pinned MediaMTX release tarballs for offline installs |

## Design decisions

- **MediaMTX + ffmpeg, config-file driven, no custom daemon** — both are
  boring, widely deployed tools; everything this repo adds is plain bash,
  ~300 lines of Python, and comments.
- **Stream copy, never transcode** — zero quality loss, negligible CPU,
  works for any codec the viewer can decode.
- **One tiny file (`cameras.yml`) is the entire operator interface** — the
  generator validates it and refuses bad configs before the service is touched.
- **Pinned MediaMTX version** (`v1.19.2`, in `scripts/install.sh`) — every
  install is reproducible; upgrade deliberately by bumping `MEDIAMTX_VERSION`
  and re-testing in the lab.
