#!/usr/bin/env bash
# Ubuntu 26.04 LTS, fresh dedicated VM. Run with sudo from an interactive SSH terminal.
# Usage: sudo bash install-paseo-runner.sh [--resume] relay.example.com:443 [Paseo version or npm tag]
set -euo pipefail

RUNNER=paseo
RUNNER_HOME=/home/paseo
RESUME=false
if [[ "${1:-}" == --resume ]]; then
  RESUME=true
  shift
fi
RELAY=${1:-}
PASEO_NPM_VERSION=${2:-latest}

if [[ "${1:-}" == -h || "${1:-}" == --help ]]; then
  echo "Usage: sudo bash $0 [--resume] relay.example.com:443 [Paseo version or npm tag]"
  exit 0
fi
if [[ $# -lt 1 || $# -gt 2 || ! "$RELAY" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*:[0-9]{1,5}$ ]]; then
  echo "Usage: sudo bash $0 [--resume] relay.example.com:443 [Paseo version or npm tag]" >&2
  exit 2
fi
relay_port=${RELAY##*:}
if (( 10#$relay_port < 1 || 10#$relay_port > 65535 )); then
  echo "Invalid relay port." >&2; exit 2
fi

if [[ $EUID -ne 0 ]]; then
  echo "Run this installer as root (sudo bash $0)." >&2; exit 1
fi
if [[ ! -t 0 || ! -t 1 ]]; then
  echo "Run from an interactive SSH terminal; Paseo needs to prompt for its password." >&2; exit 1
fi
# /etc/os-release defines VERSION, so keep its variables out of installer scope.
if ! ( . /etc/os-release && [[ "${ID:-}" == ubuntu && "${VERSION_ID:-}" == 26.04 ]] ); then
  echo "This script targets Ubuntu 26.04 LTS." >&2; exit 1
fi
if [[ $RESUME == true ]]; then
  # Only reuse an explicitly selected, dedicated, unprivileged account.
  if ! id "$RUNNER" >/dev/null 2>&1 ||
     [[ ! -d "$RUNNER_HOME" || -L "$RUNNER_HOME" ]] ||
     [[ "$(getent passwd "$RUNNER" | cut -d: -f6-7)" != "$RUNNER_HOME:/bin/bash" ]] ||
     [[ "$(id -gn "$RUNNER")" != "$RUNNER" ]] ||
     [[ "$(id -G "$RUNNER")" != "$(id -g "$RUNNER")" ]] ||
     [[ "$(id -u "$RUNNER")" -lt 1000 ]] ||
     [[ "$(stat -c %u "$RUNNER_HOME")" != "$(id -u "$RUNNER")" ]]; then
    echo "Resume requires the original dedicated, unprivileged paseo account." >&2; exit 1
  fi
else
  if id "$RUNNER" >/dev/null 2>&1 || [[ -e "$RUNNER_HOME" || -L "$RUNNER_HOME" ]]; then
    echo "The paseo account/home already exists. For an interrupted installation only, use --resume." >&2; exit 1
  fi
fi

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y \
  ca-certificates curl wget git git-lfs openssh-client gh glab \
  build-essential pkg-config libssl-dev python3 python3-pip python3-venv pipx \
  nodejs npm golang-go sqlite3 jq ripgrep fd-find unzip zip rsync tmux \
  dbus-user-session uidmap podman podman-compose crun fuse-overlayfs \
  slirp4netns passt netavark aardvark-dns
# Both forge clients are required, not optional. Fail before provisioning
# the account if either package could not be installed.
gh --version
glab --version

# Regular user, locked OS password; no sudo/docker group, no SSH credentials.
if [[ $RESUME == false ]]; then
  useradd --create-home --user-group --home-dir "$RUNNER_HOME" --shell /bin/bash "$RUNNER"
  chmod 0700 "$RUNNER_HOME"
fi
RUNNER_UID=$(id -u "$RUNNER")
RUNTIME_DIR=/run/user/$RUNNER_UID

# Podman needs subordinate ID ranges. Normal useradd allocates them on Ubuntu.
for map in /etc/subuid /etc/subgid; do
  if ! awk -F: -v u="$RUNNER" '$1 == u && $3 >= 65536 { found=1 } END { exit !found }' "$map"; then
    echo "Missing subordinate ID range for $RUNNER in $map; allocate a non-overlapping range before continuing." >&2
    exit 1
  fi
done

loginctl enable-linger "$RUNNER"
systemctl start "user@$RUNNER_UID.service"

# Do not install npm packages as root. The user manager provides Podman's runtime dir.
as_runner() {
  runuser -u "$RUNNER" -- env -i \
    HOME="$RUNNER_HOME" USER="$RUNNER" LOGNAME="$RUNNER" SHELL=/bin/bash \
    TERM="${TERM:-xterm}" \
    PATH="$RUNNER_HOME/.local/bin:$RUNNER_HOME/go/bin:$RUNNER_HOME/.cargo/bin:/usr/local/bin:/usr/bin:/bin" \
    XDG_RUNTIME_DIR="$RUNTIME_DIR" DBUS_SESSION_BUS_ADDRESS="unix:path=$RUNTIME_DIR/bus" \
    "$@"
}

if as_runner systemctl --user is-active --quiet paseo.service; then
  echo "Paseo is already running. Use the normal maintenance instructions instead of provisioning." >&2
  exit 1
fi

echo "Installing Paseo CLI npm version/tag: $PASEO_NPM_VERSION"
as_runner bash -s -- "$PASEO_NPM_VERSION" "$RELAY" <<'USER_SETUP'
set -euo pipefail
umask 077
cd "$HOME"
mkdir -p "$HOME/.local/bin" "$HOME/Projects" "$HOME/.paseo" "$HOME/.config/systemd/user"

if ! grep -Fxq '# Paseo runner tools and user services' "$HOME/.profile" 2>/dev/null; then
  cat >> "$HOME/.profile" <<'PROFILE'

# Paseo runner tools and user services
export PATH="$HOME/.local/bin:$HOME/go/bin:$HOME/.cargo/bin:$PATH"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=$XDG_RUNTIME_DIR/bus}"
PROFILE
fi

npm config set prefix "$HOME/.local"
npm install --global --engine-strict "@getpaseo/cli@$1"

# Preserve any config from an interrupted install, but refuse unexpected settings.
if [[ ! -e "$HOME/.paseo/config.json" ]]; then
  cat > "$HOME/.paseo/config.json" <<CONFIG
{
  "\$schema": "https://paseo.sh/schemas/paseo.config.v1.json",
  "version": 1,
  "daemon": {
    "listen": "127.0.0.1:6767",
    "relay": {
      "enabled": true,
      "endpoint": "$2",
      "publicEndpoint": "$2",
      "useTls": true,
      "publicUseTls": true,
      "requireProtectedSecurity": true
    }
  }
}
CONFIG
fi
node -e '
  const d = require(process.env.HOME + "/.paseo/config.json").daemon;
  const r = d?.relay;
  if (d?.listen !== "127.0.0.1:6767" || !r?.enabled ||
      r.endpoint !== process.argv[1] || r.publicEndpoint !== process.argv[1] ||
      r.useTls !== true || r.publicUseTls !== true || r.requireProtectedSecurity !== true) {
    console.error("Existing Paseo configuration does not match this installer; refusing to alter it.");
    process.exit(1);
  }
' "$2"

unit_path="$HOME/.config/systemd/user/paseo.service"
unit_candidate=$(mktemp)
trap 'rm -f -- "$unit_candidate"' EXIT
cat > "$unit_candidate" <<'UNIT'
[Unit]
Description=Paseo agent runner

[Service]
Type=simple
WorkingDirectory=%h
Environment=HOME=%h
Environment=PASEO_HOME=%h/.paseo
Environment=PATH=%h/.local/bin:%h/go/bin:%h/.cargo/bin:/usr/local/bin:/usr/bin:/bin
ExecStart=%h/.local/bin/paseo daemon run
Restart=always
RestartSec=5
UMask=0077

[Install]
WantedBy=default.target
UNIT
if [[ -e "$unit_path" ]]; then
  if ! cmp -s "$unit_candidate" "$unit_path"; then
    echo "Existing Paseo systemd unit is different; refusing to overwrite it." >&2
    exit 1
  fi
else
  install -m 0600 "$unit_candidate" "$unit_path"
fi
USER_SETUP

# Never start an externally reachable relay-enabled daemon without its password.
has_daemon_password() {
  as_runner node -e 'const p=require(process.env.HOME+"/.paseo/config.json").daemon?.auth?.password; if(typeof p!=="string"||!p.startsWith("$2")) process.exit(1)'
}
if ! has_daemon_password; then
  echo
  echo "Set a unique password for this Paseo daemon (not the Linux login):"
  as_runner "$RUNNER_HOME/.local/bin/paseo" daemon set-password < /dev/tty
fi
if ! has_daemon_password; then
  echo "No bcrypt password saved; refusing to start." >&2
  exit 1
fi
as_runner systemctl --user daemon-reload
as_runner systemctl --user enable --now paseo.service

echo
echo "Checking rootless Podman (no privileged Docker socket):"
if ! as_runner podman info --format '{{.Host.Security.Rootless}}'; then
  echo "Podman check failed: inspect its output and AppArmor/user namespace configuration."
fi

echo
echo "Paseo daemon server ID (add this to Cloudflare WAF):"
for _ in {1..30}; do
  if as_runner test -s "$RUNNER_HOME/.paseo/server-id"; then
    as_runner cat "$RUNNER_HOME/.paseo/server-id"
    break
  fi
  sleep 1
done
if ! as_runner test -s "$RUNNER_HOME/.paseo/server-id"; then
  echo "ID not available yet. Check the service log before pairing."
fi
cat <<'NEXT'

Next:
  sudo -iu paseo
  systemctl --user status paseo
  journalctl --user -u paseo -f

After adding the server ID to the WAF allowlist:
  systemctl --user restart paseo
  paseo daemon pair

Authenticate the forge CLIs with the dedicated runner identity:
  gh auth login
  glab auth login

Install and authenticate your agent CLIs as paseo (never sudo npm).
For Lerd, prefer its *.localhost mode (no managed DNS, no sudoers rule).
The installer deliberately does not install rootful Docker, configure
Lerd's global port sysctl, open inbound ports, or grant Hub execution.
NEXT
