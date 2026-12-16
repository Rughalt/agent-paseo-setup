#!/usr/bin/env bash
# Install the Paseo-Imps Bash prompt for the current unprivileged user.
set -euo pipefail
umask 077

if [[ $EUID -eq 0 ]]; then
  echo 'Run this as the Paseo runner user (sudo -iu paseo first), not as root.' >&2
  exit 1
fi

for cmd in curl unzip realpath dirname; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Missing dependency: $cmd. Ask the VM administrator to install it." >&2
    exit 1
  fi
done

bin_dir="$HOME/.local/bin"
theme_dir="$HOME/.config/ohmyposh"
theme_file="$theme_dir/paseo-imp.omp.json"
banner="$bin_dir/paseo-imp-motd"
bashrc="$HOME/.bashrc"
mkdir -p "$bin_dir" "$theme_dir"

# The official installer is executed only as the current user.
if [[ ! -x "$bin_dir/oh-my-posh" ]]; then
  installer=$(mktemp)
  trap 'rm -f -- "$installer"' EXIT
  curl -fsSL --proto '=https' https://ohmyposh.dev/install.sh -o "$installer"
  bash "$installer" -d "$bin_dir"
  rm -f -- "$installer"
  trap - EXIT
fi

# Validate a candidate, then retain a custom theme if the managed file was edited.
theme_candidate=$(mktemp "$theme_dir/.paseo-imp.XXXXXX.omp.json")
trap 'rm -f -- "$theme_candidate"' EXIT
cat > "$theme_candidate" <<'THEME'
{
  "$schema": "https://raw.githubusercontent.com/JanDeDobbeleer/oh-my-posh/main/themes/schema.json",
  "version": 4,
  "final_space": true,
  "blocks": [
    {
      "type": "prompt",
      "alignment": "left",
      "segments": [
        {
          "type": "text",
          "style": "plain",
          "foreground": "#FF5555",
          "template": "╭─ 😈 imp "
        },
        {
          "type": "session",
          "style": "plain",
          "foreground": "#F38BA8",
          "template": "{{ .UserName }}@{{ .HostName }} "
        },
        {
          "type": "path",
          "style": "plain",
          "foreground": "#FAB387",
          "options": { "style": "folder" },
          "template": "{{ .Path }} "
        },
        {
          "type": "git",
          "style": "plain",
          "foreground": "#F9E2AF",
          "template": "{{ .HEAD }}{{ if .Working.Changed }}*{{ end }} "
        }
      ]
    },
    {
      "type": "prompt",
      "alignment": "left",
      "newline": true,
      "segments": [
        {
          "type": "text",
          "style": "plain",
          "foreground": "#FF5555",
          "template": "╰─❯ "
        }
      ]
    }
  ]
}
THEME
"$bin_dir/oh-my-posh" print primary --config "$theme_candidate" >/dev/null
if [[ -f "$theme_file" ]] && ! cmp -s "$theme_candidate" "$theme_file"; then
  backup=$(mktemp "$theme_file.backup.XXXXXX")
  cp -p -- "$theme_file" "$backup"
  echo "Previous theme saved to $backup"
fi
mv -f -- "$theme_candidate" "$theme_file"
chmod 0600 "$theme_file"
trap - EXIT

cat > "$banner" <<'BANNER'
#!/bin/sh
red='\033[38;2;255;85;85m'
rose='\033[38;2;243;139;168m'
orange='\033[38;2;250;179;135m'
dim='\033[2m'
reset='\033[0m'
printf '%b\n' "${red}╭──────────────────────────────────────────────╮${reset}"
printf '%b\n' "${red}│${reset} ${rose}😈  Paseo-Imps agent workshop${reset}                ${red}│${reset}"
printf '%b\n' "${red}│${reset} ${orange}no sudo · code & sausages · behave${reset}           ${red}│${reset}"
printf '%b\n' "${red}╰──────────────────────────────────────────────╯${reset}"
printf '%b\n' "${dim}$(id -un)@$(hostname) · $(uname -r)${reset}"
BANNER
chmod 0700 "$banner"

# Use the validated local theme; no remote theme download on shell startup.
touch "$bashrc"
if ! grep -Fxq '# >>> Paseo-Imps shell >>>' "$bashrc"; then
  cp -p -- "$bashrc" "$bashrc.pre-paseo-imp"
  cat >> "$bashrc" <<'BASHRC'

# >>> Paseo-Imps shell >>>
if [[ $- == *i* && -t 1 ]]; then
  if [[ -z ${PASEO_IMP_MOTD_SHOWN:-} && -x "$HOME/.local/bin/paseo-imp-motd" ]]; then
    export PASEO_IMP_MOTD_SHOWN=1
    "$HOME/.local/bin/paseo-imp-motd"
  fi
  if [[ -x "$HOME/.local/bin/oh-my-posh" ]]; then
    eval "$("$HOME/.local/bin/oh-my-posh" init bash --config "$HOME/.config/ohmyposh/paseo-imp.omp.json")"
  fi
fi
# <<< Paseo-Imps shell <<<
BASHRC
fi

printf '\nPaseo-Imps is ready. Restart your shell with: exec bash -l\n'
