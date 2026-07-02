# SDP files (only for cameras that need them)

Most cameras here send self-describing MPEG-TS over RTP and just work with a
plain `source: rtp://ip:port` line in `cameras.yml` — **no SDP file needed**.

A camera needs an SDP file when its RTP is *raw* (bare H.264/H.265 packets
with no container). Symptom: the stream will NOT play in VLC as a bare
`rtp://ip:port` URL, and `rtsp-relay-check <name> --source` times out even
though packets are arriving.

## Writing one

Copy `example.sdp`, then edit (SDP files allow no comments, so every line
matters):

| Line | Set it to |
|------|-----------|
| `o=` and `c=` IP address | the camera's multicast group |
| `m=video 5004 ...` port | the camera's RTP port |
| payload number (`96`) on `m=` and `a=rtpmap` | from the camera's docs, or sniff it: `sudo tcpdump -i <nic> -c 5 -vv host <multicast-ip>` prints the RTP payload type of each packet |
| codec in `a=rtpmap` | `H264/90000`, `H265/90000`, `MP4V-ES/90000`, or `JPEG/90000` |

If tcpdump shows payload type **33**, the stream is MPEG-TS after all — skip
the SDP file and use a normal `source:` entry in `cameras.yml`.

## Using it

Put the file in `/etc/rtsp-relay/sdp/` on the server and reference it in
`/etc/rtsp-relay/cameras.yml`:

```yaml
  - name: old-cam-07
    sdp: sdp/old-cam-07.sdp
```

then run `sudo rtsp-relay-apply`.
