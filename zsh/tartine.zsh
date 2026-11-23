# --- tartine --------------------------------------------------------------
export TART_BASE_IMAGE="ghcr.io/cirruslabs/debian:latest"
export TART_PROVISION="$HOME/tartine/provision.sh"
export TART_KNOWN_HOSTS="$HOME/.ssh/known_hosts_tart"
# Softnet : réseau local bloqué par défaut, Mac (@host) bloqué explicitement.
TART_NET_OPTS=(--net-softnet --net-softnet-block=@host)

# Vrai si la VM tourne.
vm-running() {
  tart list | awk -v n="$1" '$2 == n && $NF == "running" { found = 1 } END { exit !found }'
}

# Démarre une VM en arrière-plan et attend que son serveur SSH réponde (via tart exec).
# --provisioning : Softnet sans bloquer le Mac (DNS du Mac nécessaire au 1er démarrage).
vm-start() {
  local name="${1:?Usage: vm-start <vm> [--provisioning]}"
  local -a net=("${TART_NET_OPTS[@]}")
  [[ "${2:-}" == "--provisioning" ]] && net=(--net-softnet)
  if vm-running "$name"; then
    print "$name tourne déjà."
    return 0
  fi
  tart run "$name" --no-graphics "${net[@]}" >/dev/null 2>&1 &!
  local i
  for i in {1..60}; do
    # bash /dev/tcp : fonctionne même avant le provisioning (nc pas encore installé)
    if tart exec "$name" bash -c ': </dev/tcp/127.0.0.1/22' >/dev/null 2>&1; then
      print "$name prête : ssh tart-$name"
      return 0
    fi
    sleep 2
  done
  print -u2 "$name : SSH ne répond pas après 2 min. Vérifiez tart list,"
  print -u2 "tart exec $name id, et les droits root de Softnet."
  return 1
}

vm-stop() {
  tart stop "${1:?Usage: vm-stop <vm>}"
}

# Crée et provisionne une VM client.
vm-new() {
  local name="${1:?Usage: vm-new <vm>}"
  [[ -r "$TART_PROVISION" ]] || { print -u2 "Script introuvable : $TART_PROVISION"; return 1; }
  # tart-<vm> est un alias SSH (bloc Host tart-* de ~/.ssh/config) : on vérifie qu'il est actif.
  if ! ssh -G "tart-$name" | grep -q '^proxycommand .*tart-proxy'; then
    print -u2 "Le bloc 'Host tart-*' avec ProxyCommand tart-proxy n'est pas actif dans ~/.ssh/config."
    print -u2 "Vérifiez avec : ssh -G tart-$name | grep proxycommand  (voir section 3)"
    return 1
  fi
  # Tant qu'il n'est pas provisionné, un clone partage le machine-id de l'image :
  # une autre VM issue de la même image peut recevoir la même IP en DHCP,
  # ce qui affaiblit le filtrage de Softnet.
  local running
  running="$(tart list | grep -w running)"
  if [[ -n "$running" ]]; then
    print -u2 "Des VM tournent déjà (risque de conflit d'IP pendant le provisioning) :"
    print -u2 "$running"
    read -q "?Continuer quand même ? [y/N] " || { print; return 1; }
    print
  fi
  tart clone "$TART_BASE_IMAGE" "$name" || return
  tart set "$name" --cpu 4 --memory 8192 --disk-size 80 || return
  vm-start "$name" --provisioning || return
  ssh-keygen -R "tart-$name" -f "$TART_KNOWN_HOSTS" >/dev/null 2>&1

  # L'agent invité de Tart (tart exec) permet d'agir dans la VM sans SSH ni mot de passe.

  print "\n1/3 Installation de la clé SSH (via tart exec)"
  local pubkey
  pubkey="$(<"$HOME/.ssh/id_ed25519_tart.pub")"
  # Chemins explicites : HOME n'est pas forcément défini dans une session tart exec.
  tart exec "$name" sh -c "umask 077; mkdir -p /home/admin/.ssh; echo '$pubkey' >> /home/admin/.ssh/authorized_keys" || return

  print "\n2/3 Verrouillage du mot de passe public d'admin (secours : tart exec)"
  tart exec "$name" sudo passwd -l admin || return

  print "\n3/3 Provisioning (via tart exec)"
  tart exec -i "$name" env HOME=/home/admin bash -s < "$TART_PROVISION" || return

  # Le provisioning a régénéré les clés d'hôte : on oublie l'ancienne empreinte,
  # puis on redémarre avec le Mac bloqué.
  tart stop "$name"
  ssh-keygen -R "tart-$name" -f "$TART_KNOWN_HOSTS" >/dev/null 2>&1
  vm-start "$name" || return

  print "\nOutils de l'agent (Claude Code, OpenCode, Salesforce CLI), dans une vraie session SSH"
  ssh -t "tart-$name" bash -l /usr/local/share/tartine/agent-tools.sh || return
  print "\nVM $name prête. Connexion : ssh tart-$name"
}

# Sauvegarde : clone d'une VM arrêtée (coût disque faible grâce au CoW d'APFS).
vm-backup() {
  local name="${1:?Usage: vm-backup <vm>}"
  local backup="$name-backup-$(date +%Y%m%d-%H%M)"
  tart stop "$name" 2>/dev/null
  tart clone "$name" "$backup" && print "Sauvegarde : $backup"
}

# Suppression définitive, avec confirmation par le nom exact.
vm-destroy() {
  local name="${1:?Usage: vm-destroy <vm>}"
  print -P "Suppression définitive de la VM %F{red}$name%f"
  read "reply?Tapez le nom exact pour confirmer : "
  [[ "$reply" == "$name" ]] || { print "Annulé."; return 1; }
  tart stop "$name" 2>/dev/null
  tart delete "$name" && ssh-keygen -R "tart-$name" -f "$TART_KNOWN_HOSTS" >/dev/null 2>&1
}
