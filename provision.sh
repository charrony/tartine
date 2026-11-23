#!/usr/bin/env bash
# provision.sh : installe une VM Debian tartine. Lancé par vm-new, sous admin.
set -euo pipefail

TIMEZONE="Europe/Paris"
PUBLIC_DNS="9.9.9.9 1.1.1.1"
OPENCODE_INSTALL_URL="https://opencode.ai/install"   # URL du fork si besoin

export DEBIAN_FRONTEND=noninteractive
. /etc/os-release
ARCH="$(dpkg --print-architecture)"
log() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }

# --- 1. Système à jour + paquets de base ----------------------------------
log "Mise à jour de Debian"
sudo -E apt-get update
sudo -E apt-get -y full-upgrade
sudo -E apt-get install -y \
  ca-certificates curl gnupg git jq unzip zip build-essential htop \
  python3 python3-venv default-jdk-headless \
  unattended-upgrades apt-listchanges locales \
  bubblewrap socat netcat-openbsd systemd-resolved ncurses-term

# --- 2. Réseau : DNS public, pas d'IPv6 ----------------------------------
# Fait tôt : une fois le Mac bloqué par Softnet, son DNS n'est plus joignable.
log "DNS public et IPv6 désactivé"
sudo mkdir -p /etc/systemd/resolved.conf.d
printf '[Resolve]\nDNS=%s\nDomains=~.\n' "$PUBLIC_DNS" \
  | sudo tee /etc/systemd/resolved.conf.d/10-public-dns.conf >/dev/null
sudo systemctl enable --now systemd-resolved
sudo systemctl restart systemd-resolved
printf '%s\n' 'net.ipv6.conf.all.disable_ipv6 = 1' 'net.ipv6.conf.default.disable_ipv6 = 1' \
  | sudo tee /etc/sysctl.d/90-no-ipv6.conf >/dev/null
sudo sysctl --system >/dev/null

# --- 3. Mises à jour de sécurité automatiques -----------------------------
log "Mises à jour de sécurité automatiques"
echo 'unattended-upgrades unattended-upgrades/enable_auto_updates boolean true' \
  | sudo debconf-set-selections
sudo dpkg-reconfigure -f noninteractive unattended-upgrades

# --- 4. Fuseau horaire et locales ------------------------------------------
log "Fuseau horaire et locales"
sudo timedatectl set-timezone "$TIMEZONE"
sudo sed -i -E 's/^# *(en_US.UTF-8 UTF-8)/\1/; s/^# *(fr_FR.UTF-8 UTF-8)/\1/' /etc/locale.gen
sudo locale-gen
sudo update-locale LANG=en_US.UTF-8

# --- 5. Dépôts APT tiers (mis à jour par apt ensuite) ---------------------
log "Dépôts NodeSource, GitHub CLI, Azure CLI"
sudo install -m 0755 -d /etc/apt/keyrings

# Node.js LTS : le script officiel NodeSource ajoute le dépôt de la LTS courante.
curl -fsSL https://deb.nodesource.com/setup_lts.x | sudo -E bash -

# GitHub CLI
curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
  | sudo tee /etc/apt/keyrings/githubcli-archive-keyring.gpg >/dev/null
sudo chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg
echo "deb [arch=$ARCH signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
  | sudo tee /etc/apt/sources.list.d/github-cli.list >/dev/null

# Azure CLI (dépôt Microsoft), limité au seul paquet azure-cli
curl -fsSL https://packages.microsoft.com/keys/microsoft.asc \
  | sudo gpg --dearmor --yes -o /etc/apt/keyrings/microsoft.gpg
sudo chmod go+r /etc/apt/keyrings/microsoft.gpg
echo "deb [arch=$ARCH signed-by=/etc/apt/keyrings/microsoft.gpg] https://packages.microsoft.com/repos/azure-cli/ $VERSION_CODENAME main" \
  | sudo tee /etc/apt/sources.list.d/azure-cli.list >/dev/null
sudo tee /etc/apt/preferences.d/99-microsoft >/dev/null <<'EOF'
Package: *
Pin: origin packages.microsoft.com
Pin-Priority: 1

Package: azure-cli
Pin: origin packages.microsoft.com
Pin-Priority: 500
EOF

if ! sudo apt-get update; then
  echo "!! Dépôt Azure CLI indisponible pour $VERSION_CODENAME : retiré (voir le guide)."
  sudo rm -f /etc/apt/sources.list.d/azure-cli.list
  sudo apt-get update
fi
sudo -E apt-get install -y nodejs gh
sudo -E apt-get install -y azure-cli \
  || echo "!! azure-cli non installé pour $VERSION_CODENAME/$ARCH (voir le guide)."

# --- 6. Azure Developer CLI (installateur officiel) -----------------------
log "Azure Developer CLI (azd)"
curl -fsSL https://aka.ms/install-azd.sh | bash

# --- 7. Compte agent (sans sudo, sans groupe docker) ----------------------
log "Compte agent"
if ! id agent >/dev/null 2>&1; then
  sudo adduser --disabled-password --gecos "" agent
fi
sudo install -d -m 700 -o agent -g agent /home/agent/.ssh
sudo install -m 600 -o agent -g agent ~/.ssh/authorized_keys /home/agent/.ssh/authorized_keys

# --- 8. Script d'installation des outils de l'agent -----------------------
# Les installateurs de Claude Code et d'OpenCode fonctionnent mal hors d'une vraie
# session (pas de terminal, environnement minimal de tart exec). Ce script est
# donc seulement déposé ici ; vm-new le lance ensuite dans une session SSH réelle
# sous agent. Il peut être relancé plus tard pour réinstaller les outils.
log "Dépôt du script d'installation des outils de l'agent"
sudo install -d -m 755 /usr/local/share/tartine
{
  printf '#!/usr/bin/env bash\nOPENCODE_INSTALL_URL=%q\n' "$OPENCODE_INSTALL_URL"
  cat <<'EOF'
# agent-tools.sh : Claude Code, OpenCode, Salesforce CLI dans le compte courant.
set -euo pipefail
cd "$HOME"
LINE='export PATH="$HOME/.local/bin:$HOME/.npm-global/bin:$PATH"'
grep -qxF "$LINE" ~/.profile || echo "$LINE" >> ~/.profile
export PATH="$HOME/.local/bin:$HOME/.npm-global/bin:$PATH"

# npm global sans root : les paquets globaux vont dans ~/.npm-global
npm config set prefix "$HOME/.npm-global"

curl -fsSL https://claude.ai/install.sh | bash
curl -fsSL "$OPENCODE_INSTALL_URL" | bash
npm install -g @salesforce/cli

echo
claude --version
sf --version
echo "Ouvrez une nouvelle session pour que le PATH (dont OpenCode) soit à jour."
EOF
} | sudo tee /usr/local/share/tartine/agent-tools.sh >/dev/null
sudo chmod 755 /usr/local/share/tartine/agent-tools.sh

# --- 9. Durcissement SSH ----------------------------------------------------
log "Durcissement SSH"
printf '%s\n' \
  'PasswordAuthentication no' \
  'KbdInteractiveAuthentication no' \
  'PermitRootLogin no' \
  'AllowAgentForwarding no' \
  'X11Forwarding no' \
  'AcceptEnv ANTHROPIC_API_KEY OPENAI_API_KEY' \
  | sudo tee /etc/ssh/sshd_config.d/01-tartine.conf >/dev/null
# sshd garde la PREMIÈRE valeur lue : le préfixe 01- passe avant les fichiers
# fournis par l'image (ex. 50-cloud-init.conf avec PasswordAuthentication yes).
sudo sshd -t
sudo sshd -T | grep -E '^(passwordauthentication|kbdinteractiveauthentication|permitrootlogin) '
ls /etc/ssh/sshd_config.d/

# --- 10. Identité unique de la VM (en dernier) ----------------------------
# Tous les clones de l'image partagent les mêmes clés d'hôte et le même
# machine-id. Un machine-id commun peut donner la même IP DHCP à deux VM,
# ce qui contourne le filtrage de Softnet.
log "Nouvelles clés d'hôte SSH et nouveau machine-id"
sudo rm -f /etc/ssh/ssh_host_*
sudo ssh-keygen -A
sudo rm -f /etc/machine-id /var/lib/dbus/machine-id
sudo systemd-machine-id-setup

log "Provisioning terminé. vm-new va redémarrer la VM avec le Mac bloqué."
