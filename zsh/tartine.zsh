# tartine : une VM Debian par client pour les agents IA (Tart + Softnet, macOS)
#
# À charger depuis ~/.zshrc :
#   source ~/tartine/zsh/tartine.zsh
#
# Réglages facultatifs, à définir dans ~/.zshrc AVANT le « source » :
#   TARTINE_IMAGE        image de base                (ghcr.io/cirruslabs/debian:latest)
#   TARTINE_CPU          processeurs                  (4)
#   TARTINE_MEMORY       mémoire en Mio               (8192)
#   TARTINE_DISK         disque en Go, capacité max   (80)
#   TARTINE_SSH_KEY      clé SSH privée dédiée        (~/.ssh/id_ed25519_tartine)
#   TARTINE_KNOWN_HOSTS  empreintes des VM            (~/.ssh/known_hosts_tartine)
#   TARTINE_DNS          DNS publics de la VM         (9.9.9.9 1.1.1.1)
#   TARTINE_TIMEZONE     fuseau horaire, ex. Europe/Paris  (vide : UTC)
#   TARTINE_LOCALES      locales à générer, ex. "fr_FR.UTF-8"  (vide : aucune)
#   TARTINE_ACCEPT_ENV   variables transmissibles par SSH  (ANTHROPIC_API_KEY OPENAI_API_KEY)
#   TARTINE_NET_OPTS     options réseau de tart run (tableau zsh, voir ci-dessous)
#   TARTINE_LOG_DIR      journaux de tart run         (~/Library/Logs/tartine)

TARTINE_HOME="${TARTINE_HOME:-${${(%):-%x}:A:h:h}}"
: "${TARTINE_IMAGE:=ghcr.io/cirruslabs/debian:latest}"
: "${TARTINE_CPU:=4}"
: "${TARTINE_MEMORY:=8192}"
: "${TARTINE_DISK:=80}"
: "${TARTINE_SSH_KEY:=$HOME/.ssh/id_ed25519_tartine}"
: "${TARTINE_KNOWN_HOSTS:=$HOME/.ssh/known_hosts_tartine}"
: "${TARTINE_DNS:=9.9.9.9 1.1.1.1}"
: "${TARTINE_TIMEZONE:=}"
: "${TARTINE_LOCALES:=}"
: "${TARTINE_ACCEPT_ENV:=ANTHROPIC_API_KEY OPENAI_API_KEY}"
: "${TARTINE_LOG_DIR:=$HOME/Library/Logs/tartine}"
# Softnet bloque par défaut les réseaux privés (réseau local) ; on bloque en plus
# le Mac lui-même (@host) et la plage 100.64.0.0/10 (Tailscale, CGNAT).
(( ${+TARTINE_NET_OPTS} )) || TARTINE_NET_OPTS=(--net-softnet --net-softnet-block=@host,100.64.0.0/10)

tartine() {
  local cmd="${1:-help}"
  (( $# )) && shift
  case "$cmd" in
    new)     _tartine_new "$@" ;;
    start)   _tartine_start "$@" ;;
    stop)    _tartine_stop "$@" ;;
    ssh)     _tartine_ssh "$@" ;;
    list)    tart list ;;
    backup)  _tartine_backup "$@" ;;
    destroy) _tartine_destroy "$@" ;;
    *)       _tartine_help ;;
  esac
}

_tartine_help() {
  cat <<'EOF'
tartine : une VM Debian par client pour les agents IA

  tartine new <vm>          crée et installe une VM
  tartine start <vm>        démarre une VM (réseau isolé par Softnet)
  tartine ssh <vm> [admin]  se connecte (compte agent, ou admin pour la maintenance)
  tartine stop <vm>         arrête une VM
  tartine list              liste les VM
  tartine backup <vm>       sauvegarde une VM (clone d'une VM arrêtée)
  tartine destroy <vm>      supprime définitivement une VM

Connexion directe : ssh tartine-<vm> (ou Remote-SSH dans VS Code / Cursor)
EOF
}

# Vrai si la VM existe / tourne (colonnes de « tart list » : Source Name … State).
_tartine_exists()  { tart list | awk -v n="$1" '$2 == n { f = 1 } END { exit !f }'; }
_tartine_running() { tart list | awk -v n="$1" '$2 == n && $NF == "running" { f = 1 } END { exit !f }'; }

_tartine_start() {
  local name="${1:?Usage : tartine start <vm>}"
  if _tartine_running "$name"; then
    print "$name tourne déjà."
    return 0
  fi
  mkdir -p "$TARTINE_LOG_DIR"
  local logfile="$TARTINE_LOG_DIR/$name.log"
  print -r -- "--- $(date '+%F %T') tart run $name ${TARTINE_NET_OPTS[*]}" >>"$logfile"
  tart run "$name" --no-graphics "${TARTINE_NET_OPTS[@]}" >>"$logfile" 2>&1 &!
  local pid=$! i
  for i in {1..60}; do
    if ! kill -0 "$pid" 2>/dev/null; then
      print -u2 "$name : tart run s'est arrêté. Fin du journal ($logfile) :"
      tail -n 15 "$logfile" >&2
      print -u2 "(Après un « brew upgrade », Softnet perd souvent ses droits root : voir le README.)"
      return 1
    fi
    # Test en bash pur : fonctionne même avant l'installation du socle.
    if tart exec "$name" bash -c ': </dev/tcp/127.0.0.1/22' >/dev/null 2>&1; then
      print "$name prête : ssh tartine-$name"
      return 0
    fi
    sleep 2
  done
  print -u2 "$name : SSH ne répond pas après 2 min. Journal : $logfile"
  return 1
}

# Arrêt après écriture des données sur disque : sans « sync », les derniers
# fichiers modifiés peuvent se retrouver vides si l'arrêt est brutal.
_tartine_stop() {
  local name="${1:?Usage : tartine stop <vm>}"
  tart exec "$name" sync >/dev/null 2>&1
  tart stop "$name"
}

_tartine_ssh() {
  local name="${1:?Usage : tartine ssh <vm> [admin]}"
  if [[ "${2:-}" == "admin" ]]; then
    ssh -l admin "tartine-$name"
  else
    ssh "tartine-$name"
  fi
}

_tartine_new() {
  local name="${1:?Usage : tartine new <vm>}"
  local provision="$TARTINE_HOME/provision.sh"

  # Prérequis
  [[ -r "$provision" ]] || { print -u2 "Script introuvable : $provision"; return 1; }
  [[ -r "$TARTINE_SSH_KEY.pub" ]] || { print -u2 "Clé publique introuvable : $TARTINE_SSH_KEY.pub (voir le README)"; return 1; }
  if ! ssh -G "tartine-$name" | grep -q '^proxycommand .*tartine-proxy'; then
    print -u2 "Le bloc « Host tartine-* » de ~/.ssh/config n'est pas actif (voir ssh/config.example)."
    print -u2 "Vérification : ssh -G tartine-$name | grep proxycommand"
    return 1
  fi

  # Création, ou reprise d'une installation interrompue
  if _tartine_exists "$name"; then
    print "La VM $name existe déjà : reprise de l'installation."
  else
    # Avant l'installation du socle, un clone partage le machine-id de l'image :
    # deux VM non installées peuvent recevoir la même adresse IP.
    if tart list | awk '$NF == "running" { f = 1 } END { exit !f }'; then
      print -u2 "Attention : d'autres VM tournent (risque de conflit d'adresse IP pendant l'installation)."
      read -q "?Continuer quand même ? [y/N] " || { print; return 1; }
      print
    fi
    tart clone "$TARTINE_IMAGE" "$name" || return
    tart set "$name" --cpu "$TARTINE_CPU" --memory "$TARTINE_MEMORY" --disk-size "$TARTINE_DISK" || return
  fi
  _tartine_start "$name" || return

  # L'agent invité de Tart (tart exec) agit dans la VM sans réseau ni mot de passe.
  print "\n1/4 Clé SSH du compte admin"
  local pubkey
  pubkey="$(<"$TARTINE_SSH_KEY.pub")"
  tart exec "$name" sh -c "umask 077; mkdir -p /home/admin/.ssh; grep -qxF '$pubkey' /home/admin/.ssh/authorized_keys 2>/dev/null || echo '$pubkey' >> /home/admin/.ssh/authorized_keys" || return

  print "\n2/4 Verrouillage du mot de passe public d'admin (secours : tart exec)"
  tart exec "$name" sudo passwd -l admin || return

  print "\n3/4 Installation du socle"
  tart exec -i "$name" env HOME=/home/admin \
    "TARTINE_DNS=$TARTINE_DNS" "TARTINE_TIMEZONE=$TARTINE_TIMEZONE" \
    "TARTINE_LOCALES=$TARTINE_LOCALES" "TARTINE_ACCEPT_ENV=$TARTINE_ACCEPT_ENV" \
    bash -s < "$provision" || return

  print "\n4/4 Clé SSH du compte agent"
  tart exec "$name" sudo -u agent sh -c "umask 077; mkdir -p /home/agent/.ssh; grep -qxF '$pubkey' /home/agent/.ssh/authorized_keys 2>/dev/null || echo '$pubkey' >> /home/agent/.ssh/authorized_keys" || return

  # Redémarrage : nouvelle identité (clés d'hôte, machine-id) prise en compte.
  _tartine_stop "$name"
  ssh-keygen -R "tartine-$name" -f "$TARTINE_KNOWN_HOSTS" >/dev/null 2>&1
  _tartine_start "$name" || return
  print "\nVM $name prête : ssh tartine-$name"
  print "Installez ensuite vos outils (agents IA, Node, Salesforce…) : $TARTINE_HOME/docs/recettes.md"
}

_tartine_backup() {
  local name="${1:?Usage : tartine backup <vm>}"
  if _tartine_running "$name"; then
    print "La VM $name tourne. Un agent y travaille peut-être."
    read -q "?L'arrêter pour la sauvegarder ? [y/N] " || { print; return 1; }
    print
    _tartine_stop "$name" || return
  fi
  local backup="$name-backup-$(date +%Y%m%d-%H%M)"
  tart clone "$name" "$backup" || return
  print "Sauvegarde : $backup"
  print "Ne la démarrez pas en même temps que $name : elles partagent la même identité réseau."
}

_tartine_destroy() {
  local name="${1:?Usage : tartine destroy <vm>}"
  _tartine_exists "$name" || { print -u2 "VM introuvable : $name"; return 1; }
  print -P "Suppression définitive de la VM %F{red}$name%f"
  read "reply?Tapez le nom exact pour confirmer : "
  [[ "$reply" == "$name" ]] || { print "Annulé."; return 1; }
  _tartine_stop "$name" 2>/dev/null
  tart delete "$name" && ssh-keygen -R "tartine-$name" -f "$TARTINE_KNOWN_HOSTS" >/dev/null 2>&1
}
