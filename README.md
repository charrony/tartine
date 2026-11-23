# tartine

**Isolation des agents IA dans une VM Debian via Tart, sur Mac**

> **Pour qui :** développeur ou architecte sur Mac Apple Silicon, qui veut faire tourner Claude Code, OpenCode (ou un fork) en mode autonome sans exposer son Mac.
> **L'idée :** une VM Debian par client ou par projet, gardée le temps de la mission (des semaines, des mois), tenue à jour comme une vraie machine, et isolée du Mac comme des autres clients.

## 1. Le besoin et ce que ce montage protège

Les agents de code sont efficaces quand on les laisse travailler seuls (`claude --dangerously-skip-permissions`, OpenCode en mode autonome). Mais un agent qui exécute des commandes sans validation peut supprimer des fichiers, lire des secrets, ou exécuter du code malveillant arrivé par une dépendance npm compromise ou une injection de prompt.

Ce guide répond à trois objectifs :

1. **Protéger le Mac** : l'agent ne doit jamais avoir de shell macOS, ni accès au home, aux clés SSH, au trousseau ou aux services locaux.
2. **Cloisonner les clients** : une VM par client. Le code, les jetons d'org Salesforce, les identifiants Git et Azure d'un client ne sont visibles que dans sa VM. Une compromission reste confinée.
3. **Rester à jour** : rien n'est figé. Debian, Node, Java, `gh` et Azure CLI se mettent à jour avec `apt`, les correctifs de sécurité s'appliquent tout seuls, et la création d'une nouvelle VM installe toujours les dernières versions.

### Le point clé : l'agent tourne *dans* la VM

Si Claude Code est lancé dans un terminal macOS, ses commandes s'exécutent **sur le Mac**, même s'il a par ailleurs un accès SSH à une VM. Donner un outil SSH ou MCP vers une VM à un agent local ne confine rien : son shell natif reste macOS.

Ici, l'exécutable de l'agent est installé et lancé **dans Debian**. Le Mac ne sert que d'écran et de clavier : terminal SSH, ou VS Code / Cursor en Remote-SSH (l'interface reste sur le Mac, le terminal, les extensions et l'agent tournent dans la VM).

### Ce que ça protège, et ce que ça ne protège pas

| L'agent compromis peut… | Avec ce montage |
| --- | --- |
| Lire `~/.ssh`, le trousseau, les fichiers du Mac | **Non** : aucun montage, aucun accès au Mac |
| Joindre les services du Mac ou du réseau local | **Non** : bloqué côté Mac par Softnet |
| Toucher aux VM des autres clients | **Non** : VM séparées, trafic inter-VM bloqué |
| Devenir root dans la VM | Difficile : compte sans sudo, mises à jour de sécurité automatiques. Pas impossible (faille locale non corrigée) |
| Lire et exfiltrer ce qui est **dans** sa VM (code, jetons du client) | **Oui** : Internet reste ouvert. C'est le risque résiduel, d'où le cloisonnement par client |
| Casser ou effacer le projet dans la VM | **Oui** : d'où Git poussé régulièrement et les sauvegardes par clone |

## 2. Décision : pourquoi Tart, et pas autre chose

Ce guide est parti d'une première version pensée pour des VM jetables (une par ticket, détruite après usage). En la confrontant à l'usage réel, plusieurs choix ont été revus. Cette section retrace le raisonnement.

### Ce qui a fait évoluer le besoin

- **Pas de cadre de conformité.** C'est une sécurité que je m'impose, pas une exigence d'un client ou d'un employeur. Le guide décrit donc des choix techniques argumentés, pas des règles à respecter.
- **Pas de configuration figée.** Des failles sortent en continu. Plutôt qu'une image de référence qui vieillit, un **script de provisioning** installe tout en dernière version à la création de chaque VM, et `apt` fait le reste ensuite.
- **Des VM qui durent.** Je ne recrée pas une VM par ticket. Je garde une VM par client ou par projet pendant toute la mission. Ce qui compte : l'isolation entre clients, la limitation de la propagation en cas de compromission, la protection du Mac.
- **Des projets variés** : Salesforce (CLI, Java pour le serveur de langage Apex), Azure (`az`, `azd`), et des projets front + back avec des tests d'intégration (Kafka par exemple).
- **Docker n'était pas nécessaire.** Il avait été ajouté par réflexe, et le groupe `docker` équivaut à root. Il est remplacé par Podman (sans root, sans démon), installé seulement si un projet en a besoin.

### Les alternatives évaluées

| Option | Verdict |
| --- | --- |
| **Lima** (VM Linux, CNCF, Apache 2.0) | Sérieux concurrent. Comparé en détail ci-dessous. |
| **Apple `container`** (1.0, juin 2026) | Une micro-VM par conteneur, excellent pour de l'éphémère. Mais c'est un modèle d'images reconstruites, pas une machine qu'on garde et met à jour sur place. Son mode « machine » monte le home par défaut. Exige macOS 26. |
| **OrbStack** | Rapide et agréable, mais conçu pour s'intégrer au Mac : accès aux fichiers macOS et possibilité de lancer des commandes macOS depuis Linux. L'inverse du but recherché. |
| **Devcontainers** (Docker / Podman sur le Mac) | Un conteneur se reconstruit, il ne se met pas à jour. Tous les conteneurs partagent la même VM Linux, donc le même noyau entre clients. Et l'usage courant monte un dossier du Mac. |
| **Environnements cloud** (Codespaces, VM distante) | Le Mac est totalement protégé, mais le code et les accès des clients vivent chez un tiers, et ces environnements sont faits pour être recréés souvent. |

### Tart contre Lima

Les deux font tourner de vraies VM avec le framework de virtualisation d'Apple, à vitesse quasi native. La frontière principale est la même. Les différences :

| Critère | Tart + Softnet | Lima |
| --- | --- | --- |
| Accès au `localhost` du Mac depuis la VM | Non | **Oui par défaut** (via `host.lima.internal`). Coupable avec `networkOpts.hostLoopback: false` depuis Lima 2.3 |
| Montage du home du Mac | Aucun par défaut | Home monté en lecture seule par défaut, à désactiver (`mounts: []`) |
| Blocage du Mac et du réseau local | **Côté Mac** (Softnet) : tient même si la VM est compromise en root | Pare-feu à poser **dans la VM** : tombe si l'agent devient root |
| Suivi des ports VM → Mac | Automatique avec VS Code Remote-SSH, sinon `LocalForward` dans `~/.ssh/config` | Automatique partout |
| Provisioning | Une fonction zsh + un script bash, une seule commande | YAML + cloud-init, une seule commande. Les scripts sont rejoués à chaque démarrage : ils doivent le supporter |
| Licence | FSL (depuis Tart 2.33, sous OpenAI) : libre, sauf pour faire un produit concurrent, puis Apache 2.0 après deux ans | Apache 2.0, projet CNCF |
| Déjà maîtrisé | Oui | Non |

**Le critère décisif est le blocage réseau.** Avec Lima, la protection du Mac et du réseau local repose sur des règles posées dans la VM. Elle tient tant que l'agent n'est pas root. Or devenir root sans sudo n'est pas trivial, mais pas impossible non plus : des failles d'élévation de privilèges locales sortent plusieurs fois par an, et du code malveillant arrivé par une dépendance peut en embarquer une. Avec Tart, Softnet filtre le trafic **côté Mac** : même une VM entièrement compromise ne peut pas joindre le Mac ni le réseau local.

Le confort du suivi automatique des ports, principal atout de Lima au quotidien, est largement compensé par VS Code Remote-SSH, qui fait la même chose. Et depuis le passage de Tart sous licence FSL, l'argument licence ne pèse presque plus.

**Le choix est réversible.** Le script de provisioning est du bash standard : il se réutiliserait presque tel quel dans la section `provision:` d'un YAML Lima si Tart changeait de cap.

## 3. Préparer le Mac (une seule fois)

> **Avec le dépôt tartine**, les fichiers de ce guide sont prêts à l'emploi. Après avoir installé Tart, donné ses droits à Softnet et créé la clé SSH (ci-dessous) :
>
> ```zsh
> git clone <url-du-depot> ~/tartine
> mkdir -p ~/.local/bin && ln -sf ~/tartine/bin/tart-proxy ~/.local/bin/tart-proxy
> echo 'source ~/tartine/zsh/tartine.zsh' >> ~/.zshrc
> ```
>
> Puis copiez le contenu de `ssh/config.example` **en tête** de `~/.ssh/config`. Un `git pull` suffit ensuite pour récupérer les évolutions.

### Installer Tart

Tart et Softnet sont maintenant publiés par OpenAI. L'ancien tap `cirruslabs/cli` est figé et ne reçoit plus de mises à jour.

```zsh
brew trust openai/tools
brew install openai/tools/tart
tart --version
```

Si une ancienne version vient de `cirruslabs/cli`, désinstallez-la d'abord (`brew uninstall tart softnet`, puis `brew untap cirruslabs/cli`). Les images de base restent publiées sur `ghcr.io/cirruslabs`.

### Donner à Softnet les droits root

Softnet a besoin des privilèges root pour créer son réseau (via `vmnet`). Il faut soit le bit SUID sur son binaire, soit une règle `sudo` sans mot de passe. Tart affiche la marche à suivre au premier `tart run --net-softnet` si rien n'est configuré. La méthode SUID :

```zsh
SOFTNET="$(readlink -f "$(command -v softnet)")"
sudo chown root:wheel "$SOFTNET"
sudo chmod u+s "$SOFTNET"
ls -l "$SOFTNET"    # doit afficher -rwsr-xr-x root wheel
```

À savoir :

- **À refaire après chaque `brew upgrade`** qui met à jour Softnet : le nouveau binaire n'a plus le bit SUID. Les VM ne démarreraient plus avec `--net-softnet` (c'est un échec visible, pas une isolation silencieusement perdue).
- Un binaire SUID root placé dans `/opt/homebrew`, un dossier qui appartient à votre utilisateur, est un compromis : un programme malveillant tournant déjà sous votre compte macOS pourrait en abuser. Dans ce guide, l'agent ne tourne jamais sous ce compte, donc le risque est acceptable. Mais il faut le savoir.

### Créer une clé SSH dédiée

```zsh
ssh-keygen -t ed25519 -a 100 -f "$HOME/.ssh/id_ed25519_tart" -C "mac-tart-vm"
```

Une passphrase est recommandée (le trousseau macOS peut la retenir). Cette clé ne sert qu'aux VM. La clé privée ne quitte jamais le Mac.

### Se connecter sans passer par le réseau

Le Mac est bloqué par Softnet (`--net-softnet-block=@host`). Ce blocage coupe aussi les réponses de la VM vers le Mac : une connexion SSH classique, par l'IP de la VM, ne passe plus. On fait donc passer SSH par `tart exec`, qui communique avec la VM par un canal direct (vsock), via l'agent invité de Tart, sans réseau.

Avantages :

- le Mac peut être bloqué totalement côté réseau, sans perdre SSH ;
- l'IP de la VM n'a plus d'importance (elle change souvent avec Softnet) ;
- l'autorisation « Réseau local » de macOS n'est plus nécessaire ;
- VS Code / Cursor en Remote-SSH et le suivi des ports fonctionnent normalement, puisqu'ils passent par SSH.

Créez `~/.local/bin/tart-proxy` :

```zsh
#!/bin/zsh
# ProxyCommand SSH : "tart-<vm>" -> port 22 de la VM <vm>, via tart exec (vsock)
name="${1#tart-}"
exec /opt/homebrew/bin/tart exec -i "$name" nc 127.0.0.1 22
```

```zsh
mkdir -p ~/.local/bin
chmod +x ~/.local/bin/tart-proxy
```

`nc` est installé dans la VM par le script de provisioning. Si la VM est éteinte, `tart exec` échoue et SSH s'arrête aussitôt : démarrez-la avec `vm-start`.

### Configurer SSH

Ajoutez **en tête** de `~/.ssh/config`, avant tout bloc `Host *` (SSH retient la première valeur trouvée) :

```sshconfig
Host tart-*
  User agent
  ProxyCommand ~/.local/bin/tart-proxy %n
  IdentityFile ~/.ssh/id_ed25519_tart
  IdentitiesOnly yes
  UserKnownHostsFile ~/.ssh/known_hosts_tart
  StrictHostKeyChecking accept-new
  ForwardAgent no
  ForwardX11 no
  ServerAliveInterval 30
  SendEnv ANTHROPIC_API_KEY OPENAI_API_KEY
```

- `ssh tart-clientx` se connecte à la VM `clientx` sous le compte `agent`, sans passer par son IP. Le préfixe `tart-` n'est pas un nom réseau : c'est lui qui déclenche ce bloc et donc `tart-proxy`. Pour vérifier qu'il est bien pris en compte : `ssh -G tart-clientx | grep proxycommand`. `ssh -l admin tart-clientx` pour la maintenance.
- Les empreintes sont rangées sous le nom `tart-clientx` dans un fichier séparé : un changement de clé d'hôte déclenche une alerte, comme il se doit.
- `ForwardAgent no` est explicite à dessein. Avec un `ForwardAgent yes` hérité d'un autre bloc, la VM pourrait utiliser l'agent SSH du Mac, donc signer avec vos vraies clés (GitHub, serveurs) sans jamais posséder la clé privée.
- `SendEnv` ne transmet une clé API que si elle est définie dans la session du Mac (voir section 6).

### Trois réglages du Mac à ne pas oublier

- **FileVault activé.** Les disques des VM contiendront des mois durant du code client et des jetons d'accès. Sans chiffrement du disque du Mac, ils sont lisibles en clair si le Mac est perdu ou volé.
- **Exclure `~/.tart` de Time Machine** (Réglages Système → Général → Time Machine → Options), ou l'assumer. Sinon vos sauvegardes gardent des copies complètes de chaque VM, secrets compris, longtemps après la fin des missions. Les sauvegardes de VM se font autrement (section 7).
- **Un profil de navigateur dédié au dev**, sans vos sessions personnelles ni celles des clients. En dev front, le navigateur du Mac exécute du JavaScript servi par la VM : si une dépendance est compromise, son code ne doit rien trouver d'intéressant dans ce profil.

## 4. Les fonctions zsh

Ajoutez à `~/.zshrc` :

```zsh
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
```

Rechargez avec `source ~/.zshrc`.

## 5. Le script de provisioning

Enregistrez ce script dans `~/tartine/provision.sh` (le dépôt tartine le contient déjà). Il est lancé par `vm-new` sous le compte `admin` de la VM. Il ne fige aucune version : tout est installé en dernière version disponible.

Ce qu'il fait :

- met Debian à jour et active les **mises à jour de sécurité automatiques** ;
- ajoute les dépôts APT de **NodeSource** (Node.js LTS), **GitHub CLI** et **Azure CLI**, pour que `apt` les mette à jour ;
- installe **Java** (serveur de langage Apex, Code Analyzer), **azd**, et les dépendances de la sandbox de Claude Code ;
- configure un **DNS public** (le DNS du Mac est bloqué par Softnet) et coupe **IPv6** (Softnet ne filtre que l'IPv4) ;
- crée le compte **`agent`**, sans sudo, et dépose le script qui y installera **Claude Code**, **OpenCode** et la **Salesforce CLI**. `vm-new` le lance à la fin, dans une vraie session SSH : ces installateurs fonctionnent mal sans terminal ;
- durcit SSH et régénère les **identités de la VM** (clés d'hôte, `machine-id`) pour qu'aucun clone ne ressemble à un autre.

Pour un fork d'OpenCode, remplacez l'URL dans `OPENCODE_INSTALL_URL`.

```bash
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
```

**Si Azure CLI ne s'installe pas :** Microsoft publie ses paquets ARM64 surtout pour Ubuntu. Si le dépôt n'a pas de paquet `arm64` pour votre version de Debian, le script le signale et continue. Les versions récentes de Debian embarquent aussi leur propre paquet `azure-cli`, parfois en retard sur Microsoft : essayez `sudo apt install azure-cli` sans le dépôt Microsoft. En dernier recours, `az` s'installe avec `pip` dans un environnement virtuel.

**Vérifier après le premier démarrage** (dans la VM, sous `agent`) :

```bash
getent ahostsv4 deb.debian.org       # le DNS public fonctionne
curl -sI https://github.com | head -1 # Internet fonctionne
ip -6 addr                            # aucune adresse IPv6 globale
node --version && sf --version && az version && azd version && gh --version
```

## 6. Créer et utiliser une VM client

### Créer la VM

```zsh
vm-new clientx
```

Comptez quelques minutes. `vm-new` n'utilise jamais le mot de passe public `admin` / `admin` de l'image. Il passe par `tart exec`, qui exécute des commandes dans la VM via l'agent invité de Tart, sans réseau. Il installe ainsi la clé SSH, puis **verrouille** ce mot de passe. Personne ne peut plus se connecter en `admin` par mot de passe, ni en SSH ni avec `su` depuis le compte `agent`. En cas de problème SSH, l'accès de secours est `tart exec <vm> <commande>` depuis le Mac.

Ensuite, dans la VM (`ssh tart-clientx`), configurez l'identité Git du compte `agent` :

```bash
git config --global user.name "Votre Nom"
git config --global user.email "vous@example.org"
git config --global init.defaultBranch main
```

### Tester l'isolation (à faire au moins une fois)

Le comportement exact de Softnet dépend de sa version. Avant de faire confiance au montage, vérifiez-le.

Sur le Mac, lancez un petit serveur web qui écoute sur toutes les interfaces :

```zsh
python3 -m http.server 8000 --bind 0.0.0.0
```

Puis dans la VM :

```bash
GW="$(ip route | awk '/default/ {print $3; exit}')"   # la passerelle = le Mac

# Le Mac : un délai dépassé est attendu
curl -m 5 -sI "http://$GW:8000" || echo "Mac bloqué : OK"

# Votre box ou un NAS (adaptez l'adresse) : un délai dépassé est attendu
nc -vz -w 3 192.168.1.1 80

# Internet : une réponse est attendue
curl -sI https://deb.debian.org | head -1
```

Pour que le test du réseau local prouve quelque chose, faites le contrôle croisé : la même commande `nc -vz -w 3 <adresse> 80`, lancée **depuis le Mac**, doit réussir. L'adresse de votre box (souvent celle du serveur DHCP, en `.1` ou `.254`) convient bien. Si le Mac la joint et pas la VM, l'isolation est démontrée.

Attention à la lecture de `nc` : « Connection refused » signifie que la machine a **répondu**, donc qu'elle est joignable. Seul un délai dépassé indique un vrai blocage. Arrêtez le serveur Python ensuite.

SSH, lui, continue de fonctionner malgré ce blocage : il passe par `tart exec` (vsock) et non par le réseau (section 3).

### Travailler au quotidien

```zsh
vm-start clientx      # démarre en arrière-plan
ssh tart-clientx      # terminal sous agent
vm-stop clientx       # arrêt propre en fin de journée si besoin
```

**VS Code / Cursor :** avec l'extension Remote-SSH, connectez-vous à l'hôte `tart-clientx` (il apparaît grâce à `~/.ssh/config`). Ouvrez le dossier du projet dans la VM, installez les extensions **côté VM** (Salesforce Extension Pack, etc.), et lancez l'agent dans le terminal intégré :

```bash
cd ~/work/projet
claude --dangerously-skip-permissions
# ou
opencode
```

Vérifiez avec `hostname` et `whoami` que vous êtes bien dans la VM, sous `agent`. Lancez l'agent CLI dans le terminal distant. Ne présumez pas qu'un bouton « agent » intégré à l'IDE s'exécute côté VM.

**Le code vit dans la VM.** Clonez les dépôts dans la VM (`~/work/…`). Aucun dossier du Mac n'est partagé.

### Faire suivre les ports (front, back, callbacks OAuth)

Les ports ne sont ouverts que sur le `localhost` du Mac, et seulement dans le sens Mac → VM.

1. **VS Code / Cursor en Remote-SSH : automatique.** Quand `npm run dev` affiche `localhost:5173` dans le terminal distant, l'éditeur fait suivre le port. Ouvrez `http://localhost:5173` dans le navigateur du Mac (profil dev). L'onglet **Ports** liste les ports suivis et permet d'en ajouter.
2. **Ports fixes d'un projet**, dans `~/.ssh/config` (avant le bloc `Host tart-*`) :

   ```sshconfig
   Host tart-clientx
     LocalForward 5173 localhost:5173
     LocalForward 8080 localhost:8080
     LocalForward 1717 localhost:1717
   ```

3. **Ponctuellement** : `ssh -N -L 3000:localhost:3000 tart-clientx` (`Ctrl+C` pour fermer).

### Clés API

Pour ne jamais écrire une clé API dans la VM, saisissez-la dans la session du Mac, puis connectez-vous : `SendEnv` (côté Mac) et `AcceptEnv` (côté VM) la transmettent pour la durée de la session SSH.

```zsh
read -s "ANTHROPIC_API_KEY?Clé API Anthropic : " && export ANTHROPIC_API_KEY && print
ssh tart-clientx
```

L'agent peut lire cette clé pendant la session : utilisez une clé dédiée, avec un plafond de dépense, et révoquez-la au moindre doute. En terminal intégré VS Code, la transmission dépend de la façon dont l'éditeur ouvre la session. Vérifiez avec `[[ -n "$ANTHROPIC_API_KEY" ]] && echo ok`.

### Logins navigateur (abonnement Claude, OpenCode, `gh`, orgs Salesforce, Azure)

La VM n'a pas de navigateur. Le login se fait dans celui du Mac, de deux façons selon l'outil :

- **Par code** (« visit … and enter the code ») : ouvrez l'URL sur le Mac, saisissez le code. Rien d'autre à faire. C'est le cas de `gh auth login`, `az login --use-device-code`, et de nombreux outils dont OpenCode.
- **Par redirection vers `localhost:<port>`** : le navigateur du Mac doit atteindre ce port dans la VM. VS Code le fait souvent suivre automatiquement. Sinon, ajoutez un `LocalForward` pour ce port. Cas typique : `sf org login web` attend le retour sur le port **1717**.

Les jetons obtenus restent **dans la VM** (`~/.claude`, `~/.sf` / `~/.sfdx`, `~/.azure`, `~/.config/gh`…), lisibles par l'agent, pendant toute la mission. Deux conséquences :

- **Jamais deux clients dans la même VM.**
- Réfléchissez à deux fois avant d'autoriser une **org Salesforce de production** dans une VM où tourne un agent autonome. Les sandboxes conviennent dans la grande majorité des cas.

### Sandbox intégrée de Claude Code

Claude Code peut en plus confiner les commandes qu'il lance (`/sandbox`) : sous Linux, il s'appuie sur bubblewrap (installé par le script) pour limiter l'écriture au projet et filtrer le réseau. C'est une couche de plus dans la VM, peu coûteuse. Testez-la sur votre projet avant de vous y fier.

## 7. Garder la VM à jour et la sauvegarder

### Mises à jour

| Quoi | Comment |
| --- | --- |
| Correctifs de sécurité Debian | **Automatiques** (unattended-upgrades) |
| Debian, Node.js, Java, `gh`, `az` | `sudo apt update && sudo apt full-upgrade` (sous `admin`) |
| Claude Code | Se met à jour seul (`claude update` pour forcer) |
| OpenCode / fork | Selon l'outil (`opencode upgrade`, ou relancer l'installateur) |
| Salesforce CLI | `npm update -g @salesforce/cli` (sous `agent`) |
| azd | Relancer `curl -fsSL https://aka.ms/install-azd.sh \| bash` (sous `admin`) |

Pour la maintenance : `ssh -l admin tart-clientx`.

Le dépôt NodeSource suit une version majeure de Node (la LTS courante au moment du provisioning). Pour passer à la LTS suivante, relancez le script `setup_lts.x` de NodeSource puis `apt full-upgrade`.

### Sauvegardes

- **Le vrai filet, c'est Git** : poussez régulièrement.
- **Avant une opération risquée** (grosse mise à jour, session d'agent hasardeuse) : `vm-backup clientx`. La VM est arrêtée puis clonée. Grâce au Copy-on-Write d'APFS, le clone ne coûte presque rien au départ. Pour revenir en arrière : `tart delete clientx && tart clone clientx-backup-… clientx`. Supprimez les vieilles sauvegardes (`tart list`).

## 8. Optionnel : Podman pour les tests d'intégration (Kafka…)

Podman fait tourner des conteneurs **sans root et sans démon**, avec les mêmes commandes que Docker. Il est mis à jour par `apt`. À installer seulement dans les VM qui en ont besoin, sous `admin` :

```bash
sudo apt install -y podman podman-compose
grep -q '^agent:' /etc/subuid || sudo usermod --add-subuids 100000-165535 --add-subgids 100000-165535 agent
sudo loginctl enable-linger agent   # services utilisateur actifs même sans session
```

**Kafka** en un seul conteneur (mode KRaft, sans Zookeeper), dans un `compose.yaml` du projet :

```yaml
services:
  kafka:
    image: docker.io/apache/kafka:latest
    ports:
      - "9092:9092"
```

```bash
podman compose up -d
podman compose logs -f kafka
```

**Testcontainers** (tests d'intégration Java, Node…) attend une API Docker. Sous `agent` :

```bash
systemctl --user enable --now podman.socket
echo 'export DOCKER_HOST="unix:///run/user/$(id -u)/podman/podman.sock"' >> ~/.profile
echo 'export TESTCONTAINERS_RYUK_DISABLED=true' >> ~/.profile
```

Ryuk, le conteneur de nettoyage de Testcontainers, s'entend souvent mal avec Podman sans root, d'où sa désactivation. Prévoyez 1 à 2 Go de mémoire pour Kafka.

Si un projet résiste vraiment à Podman, Docker Engine en mode *rootless* est le repli. Évitez d'ajouter `agent` au groupe `docker`, qui équivaut à root.

## 9. Fin de mission

1. Poussez tout ce qui doit l'être.
2. Révoquez les accès depuis la VM, puis côté services :

   ```bash
   sf org logout --all
   gh auth logout
   az logout
   ```

   Supprimez aussi les clés SSH ou tokens créés pour ce client (GitHub → Settings → SSH keys / Fine-grained tokens), et les clés API dédiées.
3. Supprimez la VM et ses sauvegardes : `vm-destroy clientx`, puis `vm-destroy clientx-backup-…`.

## 10. Checklist

- [ ] L'agent tourne dans la VM, sous `agent` (`hostname`, `whoami`), jamais dans un terminal macOS.
- [ ] Une VM par client. Jamais deux clients dans la même.
- [ ] Softnet actif avec `--net-softnet-block=@host`. Les tests d'isolation de la section 6 passent.
- [ ] Softnet a ses droits root, à revérifier après chaque `brew upgrade`.
- [ ] `ForwardAgent no` pour `tart-*`. Aucun dossier du Mac partagé avec la VM.
- [ ] Mot de passe `admin` verrouillé (`tart exec <vm> sudo passwd -S admin` affiche `L`). Authentification SSH par mot de passe désactivée.
- [ ] `agent` n'a ni sudo ni groupe `docker`.
- [ ] Clés API dédiées, plafonnées, transmises par `SendEnv`, jamais écrites dans la VM.
- [ ] Pas d'org Salesforce de production dans une VM à agent autonome, sauf décision consciente.
- [ ] FileVault actif. `~/.tart` exclu de Time Machine (ou choix assumé).
- [ ] Profil de navigateur dédié au dev.
- [ ] En fin de mission : accès révoqués, VM et sauvegardes supprimées.

## 11. Aide-mémoire Debian

Commandes à lancer dans la VM. `sudo` uniquement sous `admin`.

**Paquets**

```bash
sudo apt update                 # rafraîchir les index
sudo apt full-upgrade           # tout mettre à jour
sudo apt install <paquet>       # installer
sudo apt purge <paquet>         # supprimer avec la configuration
sudo apt autoremove             # nettoyer les dépendances inutiles
apt search <terme>; apt show <paquet>
cat /etc/os-release             # version de Debian
```

**Services et journaux (systemd)**

```bash
systemctl status ssh
sudo systemctl restart ssh
systemctl --failed
journalctl -u ssh -n 100 --no-pager
journalctl -f                   # suivre les journaux en direct
```

**Réseau** (`ip` et `ss` remplacent `ifconfig` et `netstat`)

```bash
ip -c a                         # interfaces et adresses
ip r                            # routes
ss -tulpn                       # ports en écoute
resolvectl status               # DNS utilisés
```

**Disque, mémoire, processus**

```bash
df -h                           # espace libre
du -sh * | sort -h              # taille des dossiers
free -h                         # mémoire
htop                            # processus
```

**« Error opening terminal: xterm-ghostty »** (ou `xterm-kitty`, `wezterm`…) : Debian ne connaît pas votre terminal. Le paquet `ncurses-term`, installé par le script, contient les descriptions des terminaux récents. Vérifiez avec `infocmp "$TERM"`. Sinon, copiez la description depuis le Mac (`infocmp -x xterm-ghostty | ssh tart-<vm> -- tic -x -`), ou laissez Ghostty le faire avec son option `shell-integration-features = ssh-terminfo`.

**Si une commande est introuvable** (outils installés dans `~/.local/bin` ou `~/.npm-global/bin`) : reconnectez-vous, puis vérifiez `echo "$PATH"` et `command -v claude sf opencode`.

## 12. Commandes Tart utiles

```zsh
tart list                        # VM locales et leur état
tart ip clientx                  # IP courante
tart stop clientx                # arrêt
tart delete clientx              # suppression (préférez vm-destroy)
tart prune                       # nettoyage des caches d'images (lire la sortie avant)
du -sh ~/.tart/vms/*             # espace réellement occupé par chaque VM
```

Le disque d'une VM est *sparse* : 80 Go est une capacité maximale, pas une réservation. `ls -lh` montre la taille apparente, `du -sh` l'espace réellement utilisé. Surveillez l'espace libre du Mac au fil des mois.

---

## Références

- [Tart](https://tart.run/) et [son dépôt](https://github.com/openai/tart) (maintenu par OpenAI depuis 2026)
- [Softnet](https://github.com/cirruslabs/softnet) : réseau isolé pour Tart
- [Lima](https://lima-vm.io/) : l'alternative évaluée
- [Claude Code : installation](https://code.claude.com/docs/en/setup)
- [OpenCode](https://opencode.ai/)
- [Salesforce CLI](https://developer.salesforce.com/tools/salesforcecli)
- [Azure CLI sur Linux (apt)](https://learn.microsoft.com/cli/azure/install-azure-cli-linux?pivots=apt) et [Azure Developer CLI](https://learn.microsoft.com/azure/developer/azure-developer-cli/install-azd)
- [NodeSource : distributions Node.js](https://github.com/nodesource/distributions)
- [GitHub CLI : installation Linux](https://github.com/cli/cli/blob/trunk/docs/install_linux.md)
- [Podman](https://podman.io/) et [image Apache Kafka](https://hub.docker.com/r/apache/kafka)
