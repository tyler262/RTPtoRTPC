# Troubleshooting

Work top to bottom — each step isolates one link in the chain
**camera → network → relay → viewer**.

## First: the three commands that answer most questions

```bash
# Is the relay running?
systemctl status rtsp-relay

# What is it complaining about? (ffmpeg ingest errors show up here too)
journalctl -u rtsp-relay -n 50 --no-pager

# Is a specific camera working end to end?
rtsp-relay-check cam-01              # what viewers see (relay output)
rtsp-relay-check cam-01 --source     # is the camera's RTP reaching this server?
```

Interpreting `rtsp-relay-check`:

| `--source` | output (no flag) | Meaning |
|------------|------------------|---------|
| OK | OK | Everything works; problem is on the viewer/app side |
| OK | fails | Relay/ffmpeg problem — read `journalctl -u rtsp-relay` |
| fails | — | Camera's multicast isn't reaching this server — see next section |

## Camera multicast not reaching the server

Confirm packets at the NIC (replace values from your `cameras.yml`):

```bash
sudo tcpdump -i any -c 5 host 239.10.10.1 and port 5004
```

**No packets:**

- **IGMP snooping without a querier** is the classic culprit on switched
  networks like this one: the switch only forwards multicast to ports that
  asked for it, and with no IGMP querier on the VLAN, nobody's membership
  reports get refreshed. Fix on the switch side: enable an IGMP querier on
  the camera VLAN (or disable IGMP snooping on it).
- Wrong address/port in `cameras.yml` — compare against what works in VLC.
- Camera VLAN not delivered to the server's NIC at all.

**Packets arrive but `--source` still fails:**

- Multiple NICs: the OS may be joining the multicast group on the wrong
  interface. Set `settings.interface_ip` in `cameras.yml` to the local IP of
  the correct NIC and run `sudo rtsp-relay-apply`. (Equivalent, at OS level:
  `sudo ip route add 239.0.0.0/8 dev <nic>`.)
- Firewall: `sudo ufw status` — allow the RTP ports or the camera subnet.
- Raw RTP that needs an SDP file — see [sdp/README.md](../sdp/README.md).
  Telltale sign: `tcpdump -vv` shows an RTP payload type other than 33.

## Relay works, app doesn't

- Test the exact URL from another machine first:
  `ffplay -rtsp_transport tcp rtsp://<server>:8554/cam-01`
- Force **RTSP over TCP** in the app (see [ANDROID.md](ANDROID.md)) — UDP from
  relay to app is the most common silent failure.
- Port 8554/tcp must be reachable from the viewer network.
- Codec: the relay never transcodes. H.264 plays everywhere; H.265 needs
  hardware support on the viewer device; MPEG-2/MJPEG won't play in
  ExoPlayer's RTSP module (libVLC handles them).

## Startup latency / lag tuning

- First viewer of an idle camera waits ~1-3 s for the on-demand ingest to
  spin up. If that matters (e.g. monitor walls cycling cameras), set
  `on_demand: false` globally or per camera — streams are then ingested
  24/7 and viewers connect instantly.
- Steady-state latency is mostly the *player's* buffer, not the relay.
  ffplay uses ~1 s; ExoPlayer and libVLC can be tuned down if needed.

## Config mistakes

`rtsp-relay-apply` validates `cameras.yml` before touching anything; on error
it prints what's wrong and leaves the running service untouched. To validate
without applying:

```bash
python3 /usr/local/lib/rtsp-relay/generate_config.py -i /etc/rtsp-relay/cameras.yml --check
```

## Ports used by the relay

| Port | Purpose |
|------|---------|
| 8554/tcp | RTSP — the only port viewers need (with TCP transport) |
| 8000/udp, 8001/udp | RTP/RTCP to viewers that negotiate UDP transport |

## Failover issues

See [FAILOVER.md](FAILOVER.md). Quick check of who owns the VIP:
`ip addr show | grep <VIP>` on each server; keepalived logs go to
`journalctl -u keepalived`.
