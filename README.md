# 🍞 tartine

**Isolation des agents IA dans une VM Debian via Tart, sur Mac**

tartine crée sur un Mac Apple Silicon une VM Debian par client ou par projet, dans laquelle tournent les agents de code (Claude Code, OpenCode…), y compris en mode autonome. L'agent travaille librement dans sa VM, sans accès au Mac, au réseau local ni aux VM des autres clients. Les VM sont faites pour durer le temps d'une mission, et se mettent à jour comme une machine normale.

Ce n'est qu'un assemblage d'outils existants : [Tart](https://tart.run) pour les VM, [Softnet](https://github.com/cirruslabs/softnet) (publié dans le même tap que Tart) pour l'isolation réseau, SSH, et quelques scripts.

## Ce que ça protège, et ce que ça ne protège pas

| Un agent compromis dans la VM peut-il… | |
| --- | --- |
| lire les fichiers, clés SSH ou le trousseau du Mac ? | **Non** : aucun dossier partagé. |
| joindre le Mac ou le réseau local (box, NAS, imprimante) ? | **Non** : bloqué **côté Mac** par Softnet, même si la VM est entièrement compromise. IPv4 et IPv6 testés. |
| toucher aux VM des autres clients ? | **Non** : une VM par client, trafic entre VM bloqué. |
| devenir root dans la VM ? | Difficile : compte `agent` sans sudo, mises à jour de sécurité automatiques. Pas impossible (faille locale non corrigée). |
| lire et envoyer sur Internet ce qui est **dans** sa VM ? | **Oui.** Internet reste ouvert : c'est le risque résiduel, d'où une VM par client. |
| casser ou effacer le projet dans la VM ? | **Oui** : poussez souvent, et sauvegardez avec `tartine backup`. |

Le point clé : l'agent est **installé et lancé dans la VM**. Un agent lancé dans un terminal macOS exécute ses commandes sur le Mac, même s'il a par ailleurs un accès à la VM.

## Comment ça marche

```
Mac ── tart exec (vsock, sans réseau) ──► VM Debian « clientx »
 │       └─ SSH : terminal, VS Code / Cursor Remote-SSH, suivi des ports
 │
 └─ Softnet : la VM sort sur Internet, mais ne voit ni le Mac, ni le réseau local
```

- **Softnet** bloque les réseaux privés et le Mac lui-même (`@host`), plus la plage `100.64.0.0/10` (Tailscale).
- Comme le Mac est bloqué, **SSH passe par `tart exec`**, un canal direct entre le Mac et la VM via l'agent invité de Tart, sans réseau.
- Dans la VM : un compte **`agent`** sans sudo pour travailler, un compte **`admin`** (sudo) pour la maintenance, accessible uniquement par clé.

## Prérequis

- un Mac **Apple Silicon** (M1 ou plus récent) ;
- **macOS 13 (Ventura) ou plus récent** ;
- [Homebrew](https://brew.sh) **6.0 ou plus récent** (la commande `brew trust`, ci-dessous, en a besoin) ;
- un terminal en `zsh` (le shell par défaut de macOS).

## Installation (une fois)

**1. Tart et Softnet.** Tart et Softnet sont maintenus par OpenAI depuis 2026, dans le tap Homebrew `openai/tools`. Softnet est une formule à part : installez bien les deux.

```zsh
brew trust openai/tools
brew install openai/tools/tart openai/tools/softnet
```

Softnet doit tourner en root. La méthode SUID, à **refaire après chaque `brew upgrade`** qui le met à jour :

```zsh
SOFTNET="$(readlink -f "$(command -v softnet)")"
sudo chown root:wheel "$SOFTNET" && sudo chmod u+s "$SOFTNET"
```

Un binaire SUID root dans `/opt/homebrew` (dossier de votre utilisateur) est un compromis : un programme malveillant déjà actif sous votre compte macOS pourrait en abuser. L'agent, lui, ne tourne jamais sous ce compte.

**2. Le dépôt, une clé SSH dédiée, la configuration :**

```zsh
git clone https://github.com/charrony/tartine.git ~/tartine
ssh-keygen -t ed25519 -a 100 -f ~/.ssh/id_ed25519_tartine -C tartine
echo 'source ~/tartine/zsh/tartine.zsh' >> ~/.zshrc
```

Copiez ensuite le contenu de [`ssh/config.example`](ssh/config.example) **en tête** de `~/.ssh/config`, puis ouvrez un nouveau terminal. C'est ce bloc qui fixe la clé utilisée (`IdentityFile`) : si la vôtre porte un autre nom, changez-la là, et nulle part ailleurs.

**3. Côté Mac, recommandé :** FileVault activé (les VM contiendront du code et des accès clients), `~/.tart` exclu de Time Machine (sinon les sauvegardes gardent des copies des VM), et un profil de navigateur dédié au dev.

## Utilisation

```zsh
tartine new clientx        # crée la VM et installe le socle (quelques minutes)
ssh tartine-clientx        # terminal sous agent
tartine ssh clientx admin  # maintenance sous admin
tartine stop clientx
tartine start clientx
tartine backup clientx     # sauvegarde (clone d'une VM arrêtée, peu coûteux grâce à APFS)
tartine destroy clientx    # fin de mission
```

**VS Code / Cursor :** avec Remote-SSH, connectez-vous à l'hôte `tartine-clientx`. Installez les extensions côté VM et lancez l'agent dans le **terminal distant**. Les ports ouverts dans la VM (serveur de dev, callbacks OAuth) sont suivis automatiquement vers le `localhost` du Mac.

**Les outils** (Claude Code, OpenCode, Node.js, Salesforce CLI, Azure, Podman…) ne sont pas installés par tartine : chacun installe les siens, en quelques lignes, voir [`docs/recettes.md`](docs/recettes.md).

### Ce qu'installe `tartine new`

Le script [`provision.sh`](provision.sh), lancé dans la VM via `tart exec` :

- DNS public (celui du Mac est bloqué) ;
- Debian à jour, mises à jour de sécurité automatiques ;
- compte `agent` sans sudo ;
- SSH par clé uniquement, sans transfert d'agent SSH ;
- nouvelles clés d'hôte SSH et nouveau `machine-id`, pour que chaque VM soit unique ;
- IPv6 coupé, en précaution supplémentaire ;
- alias `ll`, `la` et `l` activés dans le `.bashrc` ;
- une bannière de connexion avec le nom de la VM (et une tartine).

`tartine new` installe aussi les clés SSH des deux comptes, verrouille le mot de passe d'`admin`, et copie dans la VM la description de votre terminal (Ghostty, kitty, WezTerm… souvent inconnus de Debian).

## Réglages

À définir dans `~/.zshrc`, **avant** la ligne `source` (tous facultatifs) :

| Variable | Rôle | Défaut |
| --- | --- | --- |
| `TARTINE_CPU`, `TARTINE_MEMORY`, `TARTINE_DISK` | ressources de la VM (Mio, Go) | `4`, `8192`, `80` |
| `TARTINE_TIMEZONE` | fuseau horaire, ex. `Europe/Paris` | UTC |
| `TARTINE_LOCALES` | locales à générer, ex. `"fr_FR.UTF-8"` | aucune |
| `TARTINE_DNS` | DNS publics de la VM | `9.9.9.9 1.1.1.1` |
| `TARTINE_ACCEPT_ENV` | variables transmissibles par SSH (garder `SendEnv` aligné) | `ANTHROPIC_API_KEY OPENAI_API_KEY` |
| `TARTINE_IMAGE` | image de base | `ghcr.io/cirruslabs/debian:latest` |
| `TARTINE_NET_OPTS` | options réseau de `tart run` (tableau zsh) | Softnet ; Mac, `100.64.0.0/10` et multicast bloqués |

Si votre Mac est en français, `TARTINE_LOCALES="fr_FR.UTF-8"` évite les avertissements « Setting locale failed » à la connexion.

## Tester l'isolation

À faire au moins une fois, et après chaque mise à jour de Tart ou Softnet. Sur le Mac, lancez un serveur de test :

```zsh
python3 -m http.server 8000 --bind 0.0.0.0
```

Dans la VM :

```bash
GW="$(ip route | awk '/default/ {print $3; exit}')"
curl -m 5 -sI "http://$GW:8000" || echo "Mac bloqué : OK"     # délai dépassé attendu
nc -vz -w 3 192.168.1.254 80                                   # votre box : délai dépassé attendu
curl -sI https://deb.debian.org | head -1                      # Internet : réponse attendue
```

Pour le réseau local, faites le **contrôle croisé** : la même commande `nc` doit réussir depuis le Mac. « Connection refused » signifie que la cible a répondu, donc qu'elle est joignable : seul un délai dépassé prouve un blocage.

## Limites et points d'attention

- **Internet reste ouvert** dans la VM : un agent peut exfiltrer ce qu'il y lit. Une VM par client, des accès minimaux, et pas d'org ou de compte de production sans y réfléchir.
- **Les jetons restent dans la VM** (logins OAuth, `~/.claude`, orgs Salesforce, `~/.azure`…) pendant toute la mission, lisibles par l'agent. Révoquez-les en fin de mission.
- **La même clé SSH ouvre `agent` et `admin`**, et `admin` équivaut à root dans la VM. Protégez cette clé par une passphrase.
- **Presse-papiers (séquence de terminal OSC 52)** : un agent dans la VM peut écrire dans le presse-papiers du Mac en émettant une séquence OSC 52 sur son terminal — c'est le terminal du Mac qui l'exécute, pas un accès à la machine. L'écriture seule est possible (la lecture est refusée), donc pas d'exfiltration par ce biais ; le risque est qu'une commande piégée soit déposée dans le presse-papiers en espérant que vous la colliez. Parade, côté terminal : régler l'écriture du presse-papiers sur « demander » ou « refuser » (dans Ghostty, `clipboard-write = ask`). tartine ne peut pas l'empêcher depuis la VM.
- **Autres canaux vers le Mac** : `tart exec` et la session SSH relaient votre terminal ; VS Code Remote-SSH ajoute le suivi des ports et l'ouverture d'URL dans le navigateur du Mac (désactivez `remote.autoForwardPorts` si inutile).
- **mDNS / Bonjour** : sans blocage, le Mac répond aux requêtes multicast de la VM et lui révèle son nom, son modèle, sa version de macOS et ses adresses — une fuite d'informations, sans accès. tartine bloque le multicast (`224.0.0.0/4`) par défaut, ce qui ferme ce bavardage.
- **VPN** : un VPN client actif sur le Mac et ses plages d'adresses sont à tester avec votre configuration (voir ci-dessus).
- **`SendEnv`** ne sert qu'avec une clé API. Avec un abonnement, le jeton de connexion est stocké dans la VM.
- **Confiance dans l'hyperviseur** : tartine repose sur l'isolation de Tart et du framework de virtualisation d'Apple, comme il repose sur Softnet pour le réseau. Une faille de l'hyperviseur sort de son périmètre.
- Ce montage n'a pas fait l'objet d'un audit de sécurité indépendant. L'isolation réseau a en revanche été éprouvée par un agent IA autonome (y compris avec les droits root dans la VM) qui n'a obtenu aucun accès au Mac ni au réseau local — un test ponctuel, mené à la main, pas un banc de test reproductible.

## Licence

[MIT](LICENSE)
