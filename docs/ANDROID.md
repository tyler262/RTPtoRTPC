# Connecting the Android app

## Stream URLs

Every camera in `cameras.yml` is served at:

```
rtsp://<server-or-vip>:8554/<camera-name>
```

Examples (with the failover VIP from `docs/FAILOVER.md`):

```
rtsp://10.0.0.50:8554/cam-01
rtsp://10.0.0.50:8554/cam-02
```

Point the app at the **virtual IP** so streams keep working when a server
fails. The camera name in the URL is exactly the `name:` field from
`cameras.yml` — renaming a camera changes its URL.

## Recommended player settings

Whatever player the app embeds, two settings matter:

1. **Force RTSP over TCP (interleaved).** RTP over UDP from the relay to the
   app can be silently dropped by switches/firewalls; TCP always works and
   only needs port 8554 open. All snippets below do this.
2. **Auto-reconnect on error.** During a server failover viewers get ~5-10 s
   of connection errors while the VIP moves. A simple retry loop makes
   failover invisible apart from a short freeze.

### ExoPlayer / AndroidX Media3

```kotlin
// build.gradle: implementation("androidx.media3:media3-exoplayer-rtsp:<media3-version>")

val mediaSource = RtspMediaSource.Factory()
    .setForceUseRtpTcp(true)                       // RTSP over TCP
    .createMediaSource(MediaItem.fromUri("rtsp://10.0.0.50:8554/cam-01"))

val player = ExoPlayer.Builder(context).build()
player.setMediaSource(mediaSource)
player.prepare()
player.playWhenReady = true

// Simple auto-reconnect (covers camera hiccups and server failover):
player.addListener(object : Player.Listener {
    override fun onPlayerError(error: PlaybackException) {
        handler.postDelayed({ player.prepare(); player.play() }, 2_000)
    }
})
```

### libVLC for Android

```kotlin
val libVlc = LibVLC(context, arrayListOf("--rtsp-tcp"))
val mediaPlayer = MediaPlayer(libVlc)
mediaPlayer.media = Media(libVlc, Uri.parse("rtsp://10.0.0.50:8554/cam-01"))
mediaPlayer.play()
```

## Codec caveat

The relay copies the camera's video untouched (no transcoding), so the app's
player must be able to decode whatever the cameras produce. H.264 decodes in
hardware on effectively every Android device. If any cameras turn out to be
H.265, verify the target tablets/monitors decode it; if they are MPEG-2 or
MJPEG, ExoPlayer's RTSP module won't play them — use libVLC for those, or ask
about adding a transcode option.

## Quick test without the app

From any machine on the network:

```
vlc rtsp://10.0.0.50:8554/cam-01
ffplay -rtsp_transport tcp rtsp://10.0.0.50:8554/cam-01
```
