#!/usr/bin/env python3
"""Generate the MediaMTX configuration (mediamtx.yml) from cameras.yml.

Maintainers edit cameras.yml only; this script turns it into a full MediaMTX
config where every camera is ingested by an ffmpeg process (stream copy, no
transcoding) and republished as RTSP at rtsp://<server>:<rtsp_port>/<name>.

Normally invoked via `rtsp-relay-apply`, not directly.

Usage:
    generate_config.py [-i cameras.yml] [-o mediamtx.yml]
    generate_config.py -i cameras.yml --check            # validate only
    generate_config.py -i cameras.yml --list [--host IP] # print stream table
"""

import argparse
import os
import re
import shlex
import sys

try:
    import yaml
except ImportError:
    sys.exit(
        "error: PyYAML is missing. Install it with: sudo apt-get install python3-yaml"
    )

NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")

SETTING_DEFAULTS = {
    "rtsp_port": 8554,
    "on_demand": True,
    "interface_ip": "",
    "extra_input_args": "",
    "log_level": "info",
}

LOG_LEVELS = ("debug", "info", "warn", "error")
CAMERA_KEYS = {"name", "source", "sdp", "on_demand", "input_args"}
SOURCE_SCHEMES = ("rtp://", "udp://")

GENERATED_HEADER = """\
###############################################################################
# GENERATED FILE - DO NOT EDIT BY HAND.
#
# Edit {input_path} instead, then run:  sudo rtsp-relay-apply
###############################################################################
"""


def fail(errors):
    for err in errors:
        print("error: %s" % err, file=sys.stderr)
    sys.exit(1)


def load_input(path):
    try:
        with open(path) as fh:
            data = yaml.safe_load(fh)
    except FileNotFoundError:
        fail(["camera list not found: %s" % path])
    except yaml.YAMLError as exc:
        fail(["%s is not valid YAML: %s" % (path, exc)])
    if not isinstance(data, dict):
        fail(["%s must contain a mapping with 'settings' and 'cameras' keys" % path])
    return data


def parse_settings(data, errors):
    settings = dict(SETTING_DEFAULTS)
    raw = data.get("settings") or {}
    if not isinstance(raw, dict):
        errors.append("'settings' must be a mapping")
        return settings
    for key, value in raw.items():
        if key not in SETTING_DEFAULTS:
            errors.append(
                "unknown setting '%s' (valid: %s)"
                % (key, ", ".join(sorted(SETTING_DEFAULTS)))
            )
            continue
        settings[key] = value

    if not isinstance(settings["rtsp_port"], int) or not (
        1 <= settings["rtsp_port"] <= 65535
    ):
        errors.append("settings.rtsp_port must be an integer between 1 and 65535")
    if not isinstance(settings["on_demand"], bool):
        errors.append("settings.on_demand must be true or false")
    for key in ("interface_ip", "extra_input_args"):
        if not isinstance(settings[key], str):
            errors.append("settings.%s must be a string" % key)
            settings[key] = ""
    if settings["log_level"] not in LOG_LEVELS:
        errors.append("settings.log_level must be one of: %s" % ", ".join(LOG_LEVELS))
        settings["log_level"] = "info"
    return settings


def parse_cameras(data, settings, base_dir, check_files, errors):
    raw = data.get("cameras")
    if not isinstance(raw, list) or not raw:
        errors.append("'cameras' must be a non-empty list (see cameras.yml comments)")
        return []

    cameras = []
    seen = set()
    for idx, cam in enumerate(raw, start=1):
        where = "camera #%d" % idx
        if not isinstance(cam, dict):
            errors.append("%s must be a mapping (name/source/... keys)" % where)
            continue

        name = cam.get("name")
        if isinstance(name, str) and name:
            where = "camera '%s'" % name
            if not NAME_RE.match(name):
                errors.append(
                    "%s: name may only contain letters, digits, '.', '_' and '-' "
                    "(it becomes part of the rtsp:// URL)" % where
                )
            elif name in seen:
                errors.append("%s: duplicate name" % where)
            seen.add(name)
        else:
            errors.append("%s is missing a 'name'" % where)
            continue

        for key in cam:
            if key not in CAMERA_KEYS:
                errors.append(
                    "%s: unknown key '%s' (valid: %s)"
                    % (where, key, ", ".join(sorted(CAMERA_KEYS)))
                )

        source = cam.get("source")
        sdp = cam.get("sdp")
        if bool(source) == bool(sdp):
            errors.append("%s must have exactly one of 'source' or 'sdp'" % where)
            continue

        if source is not None:
            if not isinstance(source, str) or not source.startswith(SOURCE_SCHEMES):
                errors.append(
                    "%s: source must be a URL starting with rtp:// or udp:// "
                    "(got %r)" % (where, source)
                )
                continue
        else:
            if not isinstance(sdp, str) or not sdp.endswith(".sdp"):
                errors.append("%s: sdp must be a path to a .sdp file" % where)
                continue
            if not os.path.isabs(sdp):
                sdp = os.path.normpath(os.path.join(base_dir, sdp))
                cam = dict(cam, sdp=sdp)
            if check_files and not os.path.isfile(sdp):
                errors.append("%s: SDP file not found: %s" % (where, sdp))

        if "on_demand" in cam and not isinstance(cam["on_demand"], bool):
            errors.append("%s: on_demand must be true or false" % where)
        if "input_args" in cam and not isinstance(cam["input_args"], str):
            errors.append("%s: input_args must be a string" % where)

        cameras.append(cam)
    return cameras


def ffmpeg_command(cam, settings):
    """Build the shell command MediaMTX runs to ingest one camera.

    ffmpeg pulls the camera's RTP (joining the multicast group), copies the
    compressed video untouched (-c copy) and publishes it into the local
    MediaMTX over RTSP/TCP. $RTSP_PORT and $MTX_PATH are expanded by the
    shell MediaMTX spawns, from environment variables MediaMTX provides.
    """
    parts = ["ffmpeg", "-nostdin", "-loglevel", "warning"]
    extra = " ".join(
        s for s in (settings["extra_input_args"], cam.get("input_args", "")) if s
    )

    if cam.get("sdp"):
        parts += ["-protocol_whitelist", "file,udp,rtp"]
        if extra:
            parts += shlex.split(extra)
        parts += ["-i", cam["sdp"]]
    else:
        source = cam["source"]
        if settings["interface_ip"]:
            sep = "&" if "?" in source else "?"
            source += "%slocaladdr=%s" % (sep, settings["interface_ip"])
        # Cap stream analysis at 2 s so viewers aren't stuck waiting on
        # ffmpeg's default 5 s probe of the transport stream.
        parts += ["-analyzeduration", "2000000", "-probesize", "2000000"]
        if extra:
            parts += shlex.split(extra)
        parts += ["-i", source]

    cmd = " ".join(shlex.quote(p) for p in parts)
    return cmd + " -c copy -rtsp_transport tcp -f rtsp rtsp://localhost:$RTSP_PORT/$MTX_PATH"


def build_config(settings, cameras):
    paths = {}
    for cam in cameras:
        cmd = ffmpeg_command(cam, settings)
        if cam.get("on_demand", settings["on_demand"]):
            paths[cam["name"]] = {
                "runOnDemand": cmd,
                "runOnDemandRestart": True,
                "runOnDemandStartTimeout": "15s",
                "runOnDemandCloseAfter": "10s",
            }
        else:
            paths[cam["name"]] = {
                "runOnInit": cmd,
                "runOnInitRestart": True,
            }

    return {
        "logLevel": settings["log_level"],
        "logDestinations": ["stdout"],
        "rtsp": True,
        "rtspAddress": ":%d" % settings["rtsp_port"],
        # Everything except RTSP is unused in this deployment; keep the
        # attack/port surface small.
        "rtmp": False,
        "hls": False,
        "webrtc": False,
        "srt": False,
        "paths": paths,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("-i", "--input", default="cameras.yml", help="camera list")
    parser.add_argument(
        "-o", "--output", default="-", help="output file ('-' for stdout)"
    )
    parser.add_argument(
        "--check", action="store_true", help="validate the camera list and exit"
    )
    parser.add_argument(
        "--list",
        action="store_true",
        help="print one line per camera: name<TAB>source<TAB>rtsp URL",
    )
    parser.add_argument(
        "--host", default="<server>", help="hostname/IP to use in --list URLs"
    )
    parser.add_argument(
        "--skip-file-checks",
        action="store_true",
        help="do not require referenced SDP files to exist",
    )
    args = parser.parse_args()

    data = load_input(args.input)
    base_dir = os.path.dirname(os.path.abspath(args.input))

    errors = []
    settings = parse_settings(data, errors)
    cameras = parse_cameras(data, settings, base_dir, not args.skip_file_checks, errors)
    if errors:
        fail(errors)

    if args.check:
        print(
            "%s OK (%d camera%s)"
            % (args.input, len(cameras), "" if len(cameras) == 1 else "s")
        )
        return

    if args.list:
        for cam in cameras:
            print(
                "%s\t%s\trtsp://%s:%d/%s"
                % (
                    cam["name"],
                    cam.get("source") or cam["sdp"],
                    args.host,
                    settings["rtsp_port"],
                    cam["name"],
                )
            )
        return

    config = build_config(settings, cameras)
    text = GENERATED_HEADER.format(input_path=os.path.abspath(args.input))
    text += yaml.safe_dump(config, sort_keys=False, default_flow_style=False, width=1000)

    if args.output == "-":
        sys.stdout.write(text)
    else:
        with open(args.output, "w") as fh:
            fh.write(text)


if __name__ == "__main__":
    main()
