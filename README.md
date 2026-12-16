# Ubuntu-Imps Paseo runner

Provision a fresh dedicated Linux coding-agent VM with one unprivileged user
(`paseo`), a persistent systemd user service, a TLS-enabled custom relay,
development tooling, and rootless Podman.

This is the VM counterpart to [agent-wsl-setup](https://github.com/Rughalt/agent-wsl-setup).
Unlike its WSL setup, it uses an already-created Ubuntu 26.04 machine and does
not grant the runner user administrative access or configure Windows integration.

## Install

On the VM, copy `install-paseo-runner.sh`, review the script, and run in an
interactive SSH session as an administrator:

```bash
sudo bash install-paseo-runner.sh relay.example.com:443
# Optionally pin the Paseo package version rather than using npm latest:
sudo bash install-paseo-runner.sh relay.example.com:443 0.21.4
```

The version above is an example, not a recommended minimum. The script is intended
for fresh VMs with Ubuntu's standard APT repositories (including universe). It
refuses to reuse an existing `paseo` account by default.

### Resume an interrupted install

Download the current script again, then run:

```bash
sudo bash install-paseo-runner.sh --resume relay.example.com:443
```

This reuses the original unprivileged user, rechecks the packages, and
preserves the existing daemon configuration, password and matching service
unit. It refuses to modify a different config or unit, a privileged user,
or a running Paseo service. This is not a general upgrade command.

During installation you set a unique **daemon** password (stored by Paseo as a
bcrypt hash). The script does not add the user to `sudo` or `docker`, nor does
it provision SSH credentials or open inbound ports.

The script installs both `gh` (GitHub) and `glab` (GitLab), Git, Git LFS,
Node.js/npm, Go, Python/pipx/venv, common development utilities, and rootless
Podman with Compose. Paseo is installed in `~/.local` as the runner user,
not globally as root.

## Pair and authenticate

If your relay uses a WAF server-ID allowlist, add the printed ID to it before
pairing. The runner initiates an outbound WSS connection; no VM port forwarding
or independent Cloudflare Tunnel is necessary.

```bash
sudo -iu paseo
systemctl --user status paseo
systemctl --user restart paseo
paseo daemon pair
```

Authenticate forge CLIs separately, using a runner-specific account or appropriately
scoped credentials:

```bash
gh auth login
glab auth login
# For self-hosted GitLab: glab auth login --hostname gitlab.example.com
```

Install and authenticate your agent provider CLIs as the same user. Do not copy
an administrator's SSH keys, personal tokens or home directory into the runner.
The `~/Projects` directory is ready for cloning repositories.

### Optional tools from the Ubuntu-Imps stack

Run these commands as `paseo`, not root. Install only the tools wanted by the
runner; review any downloaded installer before executing it.

```bash
pipx install uv
# Gitea/Forgejo CLI (same official installer as agent-wsl-setup):
curl -fsSL https://gitea.com/gitea/cli/raw/branch/main/scripts/install.sh -o /tmp/install-gt.sh
GITEA_CLI_INSTALL_DIR="$HOME/.local/bin" sh /tmp/install-gt.sh
gt auth login
```

For Shiori skills, use the [Shiori Brain setup instructions](https://github.com/Dragonshorn-Studios/shiori-brain).
Provider CLIs, credentials, Shiori skills and Lerd remain independently
managed, so updating or authenticating them never requires the VM installer
to run again.

## Imp shell experience

Install the red/pink/orange Oh My Posh theme and the Paseo-Imps login banner
as the unprivileged runner user (no sudo inside that account):

```bash
sudo -iu paseo
curl -fsSLO https://raw.githubusercontent.com/Rughalt/agent-paseo-setup/main/setup-imp-shell.sh
bash setup-imp-shell.sh
exec bash -l
```

The script uses the official Oh My Posh installer only if needed, stores the
theme locally in `~/.config/ohmyposh/paseo-imp.omp.json`, and adds one guarded
interactive Bash hook. It preserves a backup of an existing Bash configuration
and backs up a customized theme before replacing it. The banner is silent in
non-interactive shells. Configure a Nerd Font in your client terminal if
needed for full symbol coverage.

## Maintenance

```bash
sudo -iu paseo
journalctl --user -u paseo -f
podman info --format '{{.Host.Security.Rootless}}'
```

To update Paseo, stop and update explicitly (choose an appropriate version):

```bash
systemctl --user stop paseo
npm install --global --engine-strict @getpaseo/cli@latest
systemctl --user start paseo
```

Rootless Podman is not fully interchangeable with Docker. If a project requires
the Docker engine, set up Docker's rootless mode separately and avoid granting
access to a rootful Docker socket.

[Lerd](https://lerd.sh) can use the installed rootless Podman environment.
Its initial installation is deliberately separate: prefer the DNS-disabled
`*.localhost` mode on a runner to avoid its DNS sudoers rule and global CA
changes; any needed privileged port configuration should be performed by an
administrator. Do not add general sudo access for Lerd or the coding agents.
Keep development service ports private.

All agents on this daemon share the runner user's filesystem and credentials;
worktrees are not a security boundary. Do not enable `hub.execute` until you
review Hub permissions and trust the trigger configuration.

## Validation

Shell syntax checks and isolated, mocked configuration/resume tests; complete
provisioning on an Ubuntu 26.04 VM has not been verified.
