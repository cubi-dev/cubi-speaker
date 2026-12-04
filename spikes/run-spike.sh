#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
CAPTURES_DIR="$REPO_ROOT/spikes/captures"
CONF_PATH="$CAPTURES_DIR/spike.conf"
PIPE_PATH="$CAPTURES_DIR/metadata.pipe"
SPIKE_BIN="$REPO_ROOT/spikes/AudioSpike/.build/release/AudioSpike"

find_shairport() {
    if command -v shairport-sync >/dev/null 2>&1; then
        command -v shairport-sync
    elif [ -x /opt/homebrew/bin/shairport-sync ]; then
        echo /opt/homebrew/bin/shairport-sync
    elif [ -x /usr/local/bin/shairport-sync ]; then
        echo /usr/local/bin/shairport-sync
    else
        echo "error: shairport-sync not found in PATH, /opt/homebrew/bin, or /usr/local/bin" >&2
        exit 1
    fi
}

escape_conf_string() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    # Unescaped `{` in replacement is required for macOS /bin/bash 3.2 (otherwise `\{` is literal).
    s="${s//\$\{/\$\${}"
    printf '%s' "$s"
}

ensure_fifo() {
    local p="$1"
    if [ -L "$p" ] || { [ -e "$p" ] && [ ! -p "$p" ]; }; then
        rm -f "$p"
    fi
    if [ ! -p "$p" ]; then
        mkfifo "$p"
    fi
}

write_config() {
    local name="${1:-cubi spike}"
    local escaped_name escaped_pipe
    escaped_name="$(escape_conf_string "$name")"
    escaped_pipe="$(escape_conf_string "$PIPE_PATH")"

    mkdir -p "$CAPTURES_DIR"
    cat >"$CONF_PATH" <<EOF
general = {
  name = "$escaped_name";
  port = 5100;
  udp_port_base = 6101;
  output_backend = "stdout";
  audio_backend_buffer_desired_length_in_seconds = 0.1;
};
stdout = {
  output_rate = 44100;
  output_format = "S16_LE";
  output_channels = 2;
};
metadata = {
  enabled = "yes";
  include_cover_art = "yes";
  pipe_name = "$escaped_pipe";
};
EOF
}

usage() {
    cat >&2 <<'EOF'
Usage:
  spikes/run-spike.sh --write-config [name]
  spikes/run-spike.sh <label> [AudioSpike args...]

Examples:
  spikes/run-spike.sh --write-config
  spikes/run-spike.sh youtube
  spikes/run-spike.sh pinned --device BuiltInSpeakerDevice
EOF
}

if [ $# -lt 1 ]; then
    usage
    exit 2
fi

if [ "$1" = "--write-config" ]; then
    write_config "${2:-cubi spike}"
    exit 0
fi

if [ "$1" = "-h" ] || [ "$1" = "--help" ]; then
    usage
    exit 0
fi

LABEL="$1"
shift

case "$LABEL" in
    ""|-*|*/*|*[[:space:]]*)
        echo "error: invalid label \"$LABEL\" (must be non-empty, not start with '-', and contain no slashes or whitespace)" >&2
        exit 2
        ;;
esac

if [ ! -x "$SPIKE_BIN" ]; then
    echo "error: $SPIKE_BIN not found; build it first with:" >&2
    echo "  swift build -c release --package-path spikes/AudioSpike" >&2
    exit 1
fi

SHAIRPORT_BIN="$(find_shairport)"
write_config "cubi spike"
ensure_fifo "$PIPE_PATH"

PID_FIFO="$CAPTURES_DIR/.shairport-pid-$LABEL-$$.pipe"
rm -f "$PID_FIFO"
mkfifo "$PID_FIFO"

META_OUT="$CAPTURES_DIR/metadata-$LABEL.bin"
STDERR_OUT="$CAPTURES_DIR/stderr-$LABEL.log"

CAT_PID=""
SHAIRPORT_PID=""
SPIKE_PID=""
CLEANED=0

# True while the PID runs. A zombie (stat Z) counts as gone: `kill -0` still succeeds on it.
process_alive() {
    case "$(ps -o stat= -p "$1" 2>/dev/null || true)" in
        ""|Z*) return 1 ;;
        *) return 0 ;;
    esac
}

cleanup() {
    if [ "$CLEANED" -eq 1 ]; then
        return
    fi
    CLEANED=1

    if [ -n "$SPIKE_PID" ]; then
        kill "$SPIKE_PID" 2>/dev/null || true
        wait "$SPIKE_PID" 2>/dev/null || true
        SPIKE_PID=""
    fi
    if [ -n "$SHAIRPORT_PID" ]; then
        kill "$SHAIRPORT_PID" 2>/dev/null || true
        # shairport-sync is started inside process substitution, not a direct child of bash, so
        # poll briefly rather than calling `wait` (which only accepts direct child PIDs).
        local tries=0
        while process_alive "$SHAIRPORT_PID" && [ "$tries" -lt 20 ]; do
            sleep 0.05
            tries=$((tries + 1))
        done
        if process_alive "$SHAIRPORT_PID"; then
            kill -9 "$SHAIRPORT_PID" 2>/dev/null || true
        fi
        SHAIRPORT_PID=""
    fi
    if [ -n "$CAT_PID" ]; then
        kill "$CAT_PID" 2>/dev/null || true
        wait "$CAT_PID" 2>/dev/null || true
        CAT_PID=""
    fi
    # Braces scope the 2>/dev/null; a bare `exec 3<&- 2>/dev/null` would silence the script's
    # stderr for good, hiding every message printed after cleanup.
    { exec 3<&-; } 2>/dev/null || true
    rm -f "$PID_FIFO"
}

on_signal() {
    cleanup
    exit "$1"
}

trap cleanup EXIT
trap 'on_signal 130' INT
trap 'on_signal 143' TERM

cat "$PIPE_PATH" >"$META_OUT" &
CAT_PID=$!

echo "run-spike: label=$LABEL" >&2
echo "  config:   $CONF_PATH" >&2
echo "  metadata: $META_OUT" >&2
echo "  stderr:   $STDERR_OUT" >&2
echo "  args:     ${*:-<follow default output>}" >&2
echo "  Press Ctrl-C to stop." >&2

# Connect shairport-sync to AudioSpike over a real anonymous pipe (XNU kqueue EVFILT_READ only
# delivers EV_EOF on pipes, not named FIFOs), while handing back shairport-sync's PID via PID_FIFO
# so cleanup can stop it immediately if AudioSpike exits early or a signal arrives.
exec 3< <(
    exec /bin/sh -c 'printf "%s\n" "$$" >"$1"; shift; exec "$@"' _ \
        "$PID_FIFO" "$SHAIRPORT_BIN" -vv -c "$CONF_PATH" 2>"$STDERR_OUT"
)
IFS= read -r SHAIRPORT_PID <"$PID_FIFO"
rm -f "$PID_FIFO"

"$SPIKE_BIN" "$@" <&3 3<&- &
SPIKE_PID=$!
exec 3<&-

set +e
wait "$SPIKE_PID"
SPIKE_STATUS=$?
SPIKE_PID=""
set -e

# AudioSpike exits 0 on stdin EOF, which is also what it sees when shairport-sync dies. Check
# before cleanup kills it. Only when AudioSpike exited 0: if AudioSpike crashed, shairport-sync
# dies of SIGPIPE afterwards, and AudioSpike's own status is the one to report.
SHAIRPORT_DIED=0
if [ "$SPIKE_STATUS" -eq 0 ] && [ -n "$SHAIRPORT_PID" ] && ! process_alive "$SHAIRPORT_PID"; then
    SHAIRPORT_DIED=1
fi

cleanup
if [ "$SHAIRPORT_DIED" -eq 1 ]; then
    echo "error: shairport-sync exited before AudioSpike; last lines of $STDERR_OUT:" >&2
    tail -n 20 "$STDERR_OUT" >&2 || true
    exit 1
fi
exit "$SPIKE_STATUS"
