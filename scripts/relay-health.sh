#!/bin/bash
# rtsp-relay-health: exit 0 only if the local RTSP relay accepts connections.
# Used by keepalived to decide which server holds the virtual IP
# (see docs/FAILOVER.md). Change the port if settings.rtsp_port was changed.
PORT="${RTSP_RELAY_PORT:-8554}"
exec timeout 2 bash -c "exec 3<>/dev/tcp/127.0.0.1/$PORT" 2>/dev/null
