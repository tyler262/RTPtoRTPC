# Two-server automatic failover

## How it works

Both central servers run the identical relay install. Because the cameras
multicast, **each server can independently serve every stream** — there is no
state to replicate.

Failover is a single shared **virtual IP (VIP)** managed by
[keepalived](https://www.keepalived.org/) (VRRP):

```
Android app --> rtsp://VIP:8554/cam-01
                     |
        VIP lives on server A ... until A's relay stops answering,
        then it moves to server B in ~6 seconds.
```

Each server runs a health check every 2 s (`rtsp-relay-health`, installed by
`install.sh`) that verifies its *local* relay is accepting connections. A
server that fails 3 checks in a row gives up the VIP. `nopreempt` keeps the
VIP where it is when the failed server recovers, avoiding a second video
interruption; viewers reconnect once, not twice.

## Setup (both servers, during lab staging)

1. Install the relay on both servers first (`sudo ./scripts/install.sh`).

2. Install keepalived (needs internet, so do it in the lab):

   ```
   sudo apt-get install keepalived
   ```

3. Copy the matching template to each server:

   - server A: `config/keepalived/keepalived-server-a.conf` → `/etc/keepalived/keepalived.conf`
   - server B: `config/keepalived/keepalived-server-b.conf` → `/etc/keepalived/keepalived.conf`

4. Edit every line marked `EDIT` in both files:

   | Field | Value |
   |-------|-------|
   | `interface` | the NIC viewers reach the server on (`ip addr` to list) |
   | `unicast_src_ip` | that server's own IP |
   | `unicast_peer` | the *other* server's IP |
   | `virtual_ipaddress` | the VIP — a **free** address on the viewer subnet, reserved so DHCP never hands it out. This is the address the Android app uses. |
   | `auth_pass` | any string up to 8 chars, identical on both servers |

5. Start it:

   ```
   sudo systemctl enable --now keepalived
   ```

6. Verify: the VIP should answer from server A (`ip addr show` on A lists it).

## Testing failover

```
# From a viewer machine, start a stream:
ffplay -rtsp_transport tcp rtsp://<VIP>:8554/cam-01

# On server A, kill the relay:
sudo systemctl stop rtsp-relay

# Within ~6 s the VIP moves to B (watch: ip addr show on both servers).
# A player with auto-reconnect (docs/ANDROID.md) resumes by itself.

# Clean up:
sudo systemctl start rtsp-relay
```

The VIP stays on B (`nopreempt`) until B fails in turn — that's intentional.

## Spreading viewer load (optional)

Both servers are always fully capable, even while only one holds the VIP.
If total viewer bandwidth ever gets close to a server's uplink capacity
(see the math in the README), the app can be pointed at the two servers'
*real* IPs for different monitor groups and keep the VIP as the default —
no relay changes needed.
