#!/usr/bin/env bash
# tartine : installation du socle d'une VM Debian.
#
# Lancé par « tartine new » via tart exec, sous le compte admin de l'image
# Cirrus Labs. Ne fait que le socle : Debian à jour, sécurité, compte agent,
# identité unique de la VM. Les outils (agents IA, Node, Salesforce, Azure…)
# s'installent ensuite à la main : voir docs/recettes.md.
#
# Réglages, transmis par « tartine new » (valeurs par défaut entre parenthèses) :
#   TARTINE_DNS         serveurs DNS publics      (9.9.9.9 1.1.1.1)
#   TARTINE_TIMEZONE    fuseau horaire            (vide : UTC)
#   TARTINE_LOCALES     locales à générer         (vide : aucune, ex. "fr_FR.UTF-8")
#   TARTINE_ACCEPT_ENV  variables acceptées par SSH (ANTHROPIC_API_KEY OPENAI_API_KEY)
set -euo pipefail

DNS="${TARTINE_DNS:-9.9.9.9 1.1.1.1}"
TIMEZONE="${TARTINE_TIMEZONE:-}"
LOCALES="${TARTINE_LOCALES:-}"
ACCEPT_ENV="${TARTINE_ACCEPT_ENV:-ANTHROPIC_API_KEY OPENAI_API_KEY}"

export DEBIAN_FRONTEND=noninteractive
log() { printf '\n==> %s\n' "$*"; }

# --- 1. DNS public, en premier ---------------------------------------------
# Softnet bloque le Mac, donc aussi le DNS qu'il fournit par DHCP.
log "DNS public : $DNS"
sudo mkdir -p /etc/systemd/resolved.conf.d
printf '[Resolve]\nDNS=%s\nDomains=~.\n' "$DNS" \
  | sudo tee /etc/systemd/resolved.conf.d/10-tartine-dns.conf >/dev/null
if systemctl is-active --quiet systemd-resolved; then
  sudo systemctl restart systemd-resolved
else
  sudo rm -f /etc/resolv.conf
  for ns in $DNS; do echo "nameserver $ns"; done | sudo tee /etc/resolv.conf >/dev/null
fi

# --- 2. Debian à jour + paquets du socle -----------------------------------
log "Mise à jour de Debian"
sudo -E apt-get update
sudo -E apt-get install -y systemd-resolved
sudo systemctl enable --now systemd-resolved
sudo -E apt-get -y full-upgrade
# netcat-openbsd : tests d'isolation et tunnel SSH de tartine-proxy
# ncurses-term   : descriptions des terminaux récents (Ghostty, kitty, WezTerm…)
sudo -E apt-get install -y ca-certificates curl git netcat-openbsd ncurses-term unattended-upgrades

# --- 3. Mises à jour de sécurité automatiques ------------------------------
log "Mises à jour de sécurité automatiques"
echo 'unattended-upgrades unattended-upgrades/enable_auto_updates boolean true' \
  | sudo debconf-set-selections
sudo dpkg-reconfigure -f noninteractive unattended-upgrades

# --- 4. Fuseau horaire et locales (facultatifs) ----------------------------
if [[ -n "$TIMEZONE" ]]; then
  log "Fuseau horaire : $TIMEZONE"
  sudo timedatectl set-timezone "$TIMEZONE"
fi
if [[ -n "$LOCALES" ]]; then
  log "Locales : $LOCALES"
  sudo -E apt-get install -y locales
  for loc in $LOCALES; do
    sudo sed -i -E "s/^# *(${loc//./\\.} UTF-8)/\\1/" /etc/locale.gen
  done
  sudo locale-gen
fi

# --- 5. IPv6 coupé ------------------------------------------------------------
# Précaution en plus : Softnet ne laisse déjà pas passer l'IPv6.
log "IPv6 désactivé"
printf '%s\n' 'net.ipv6.conf.all.disable_ipv6 = 1' 'net.ipv6.conf.default.disable_ipv6 = 1' \
  | sudo tee /etc/sysctl.d/90-tartine-no-ipv6.conf >/dev/null
sudo sysctl --system >/dev/null

# --- 6. Compte agent, sans sudo -------------------------------------------
log "Compte agent"
id agent >/dev/null 2>&1 || sudo adduser --disabled-password --gecos "" agent
sudo install -d -m 700 -o agent -g agent /home/agent/.ssh
sudo install -m 600 -o agent -g agent /home/admin/.ssh/authorized_keys /home/agent/.ssh/authorized_keys

# --- 7. SSH durci ------------------------------------------------------------
# sshd garde la PREMIÈRE valeur lue : le préfixe 01- passe avant les fichiers
# fournis par l'image (ex. 50-cloud-init.conf avec PasswordAuthentication yes).
log "Durcissement SSH"
printf '%s\n' \
  'PasswordAuthentication no' \
  'KbdInteractiveAuthentication no' \
  'PermitRootLogin no' \
  'AllowAgentForwarding no' \
  'X11Forwarding no' \
  "AcceptEnv $ACCEPT_ENV" \
  | sudo tee /etc/ssh/sshd_config.d/01-tartine.conf >/dev/null
sudo sshd -t
# Sortie capturée d'abord : avec pipefail, « sshd -T | grep -q » échoue à tort
# (grep s'arrête au premier résultat, sshd reçoit SIGPIPE).
effective="$(sudo sshd -T)"
for setting in 'passwordauthentication no' 'kbdinteractiveauthentication no' 'permitrootlogin no'; do
  grep -qx "$setting" <<<"$effective" || { echo "!! sshd : « $setting » non appliqué" >&2; exit 1; }
done

# --- 8. Identité unique de la VM (en dernier) --------------------------------
# Tous les clones de l'image partagent les mêmes clés d'hôte SSH et le même
# machine-id. Le client DHCP s'identifie avec ce dernier : deux VM peuvent alors
# recevoir la même adresse IP.
log "Nouvelles clés d'hôte SSH et nouveau machine-id"
sudo rm -f /etc/ssh/ssh_host_*
sudo ssh-keygen -A
sudo rm -f /etc/machine-id /var/lib/dbus/machine-id
sudo systemd-machine-id-setup
if [[ -d /var/lib/dbus ]]; then sudo ln -sf /etc/machine-id /var/lib/dbus/machine-id; fi

log "Socle installé."
