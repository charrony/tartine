# Recettes : installer ses outils dans une VM tartine

tartine n'installe que le socle. Les outils s'ajoutent à la main, selon les besoins de chaque projet, avec les commandes ci-dessous.

Deux comptes :

- **`agent`** (`ssh tartine-<vm>`) : là où tournent les agents et les outils du projet. Pas de `sudo`.
- **`admin`** (`tartine ssh <vm> admin`) : pour les paquets système (`sudo apt …`).

Après une installation qui modifie le `PATH`, ouvrez une nouvelle session.

## Identité Git (agent)

```bash
git config --global user.name "Votre Nom"
git config --global user.email "vous@example.org"
git config --global init.defaultBranch main
```

## Claude Code (agent)

```bash
curl -fsSL https://claude.ai/install.sh | bash
claude
```

- **Connexion** : avec un abonnement, `claude` affiche une URL à ouvrir sur le Mac. Avec une clé API, voir « Clés API » plus bas.
- **Sandbox intégrée** (`/sandbox`), une couche de confinement en plus dans la VM. Sous admin : `sudo apt install -y bubblewrap socat`.
- **Mises à jour** : automatiques (`claude update` pour forcer).

## OpenCode (agent)

```bash
curl -fsSL https://opencode.ai/install | bash
```

Pour un fork, utilisez son propre installateur. Si `opencode` ou `nano` affichent « Error opening terminal », votre terminal est inconnu de Debian : vérifiez que `ncurses-term` est installé (il fait partie du socle), ou copiez sa description depuis le Mac, par exemple `infocmp -x xterm-ghostty | ssh tartine-<vm> -- tic -x -`.

## Node.js et npm

Sous admin, la version de Debian :

```bash
sudo apt install -y nodejs npm
```

Pour la dernière version LTS, utilisez plutôt le dépôt NodeSource, mis à jour ensuite par `apt` :

```bash
curl -fsSL https://deb.nodesource.com/setup_lts.x | sudo -E bash -
sudo apt install -y nodejs
```

Si des modules npm doivent être compilés : `sudo apt install -y build-essential`.

Sous agent, pour installer les paquets npm globaux sans root :

```bash
npm config set prefix "$HOME/.npm-global"
echo 'export PATH="$HOME/.npm-global/bin:$PATH"' >> ~/.profile
```

## GitHub CLI

```bash
sudo apt install -y gh      # admin
gh auth login               # agent : connexion par code, à saisir sur le Mac
```

Préférez une clé SSH ou un jeton *fine-grained* **créé pour cette VM** et limité aux dépôts du client.

## Salesforce CLI

Après Node.js :

```bash
sudo apt install -y default-jdk-headless   # admin : Java, pour le serveur de langage Apex et Code Analyzer
npm install -g @salesforce/cli             # agent
```

- **Connexion à une org** : `sf org login web` attend le retour du navigateur sur le port **1717**. VS Code le fait généralement suivre tout seul. En terminal : `ssh -L 1717:localhost:1717 tartine-<vm>`, puis lancez le login dans cette session.
- **Mises à jour** : `npm update -g @salesforce/cli`.
- Les jetons d'org restent dans la VM (`~/.sf`, `~/.sfdx`) : préférez des sandboxes à la production.

## Azure CLI et Azure Developer CLI (admin)

```bash
apt policy azure-cli               # le paquet existe-t-il pour cette version de Debian ?
sudo apt install -y azure-cli      # si oui
curl -fsSL https://aka.ms/install-azd.sh | bash
```

Si `azure-cli` n'existe pas dans Debian, suivez la [méthode du dépôt Microsoft](https://learn.microsoft.com/cli/azure/install-azure-cli-linux?pivots=apt) (les paquets ARM64 sont surtout publiés pour Ubuntu). Connexion, sous agent : `az login --use-device-code`.

## Podman, Kafka et Testcontainers

Conteneurs sans root et sans démon, avec les mêmes commandes que Docker. Sous admin :

```bash
sudo apt install -y podman podman-compose
grep -q '^agent:' /etc/subuid || sudo usermod --add-subuids 100000-165535 --add-subgids 100000-165535 agent
sudo loginctl enable-linger agent
```

Kafka en un seul conteneur (mode KRaft), dans un `compose.yaml` du projet :

```yaml
services:
  kafka:
    image: docker.io/apache/kafka:latest
    ports:
      - "9092:9092"
```

```bash
podman compose up -d
```

Pour Testcontainers, sous agent :

```bash
systemctl --user enable --now podman.socket
echo 'export DOCKER_HOST="unix:///run/user/$(id -u)/podman/podman.sock"' >> ~/.profile
echo 'export TESTCONTAINERS_RYUK_DISABLED=true' >> ~/.profile
```

Évitez d'ajouter `agent` au groupe `docker` : ça revient à lui donner root dans la VM.

## Clés API

Pour ne jamais écrire une clé API dans la VM, saisissez-la dans la session du Mac avant de vous connecter. `SendEnv` (Mac) et `AcceptEnv` (VM) la transmettent pour la durée de la session :

```zsh
read -s "ANTHROPIC_API_KEY?Clé API Anthropic : " && export ANTHROPIC_API_KEY && print
ssh tartine-<vm>
```

Utilisez une clé dédiée, avec un plafond de dépense. Pour d'autres variables, adaptez `TARTINE_ACCEPT_ENV` (puis `tartine new`) et la ligne `SendEnv` de `~/.ssh/config`.

## Mises à jour

| Quoi | Comment |
| --- | --- |
| Correctifs de sécurité Debian | automatiques |
| Debian et paquets apt (Node, Java, gh, az…) | `sudo apt update && sudo apt full-upgrade` (admin) |
| Claude Code | automatique |
| OpenCode | `opencode upgrade`, ou relancer l'installateur |
| Paquets npm globaux (Salesforce CLI…) | `npm update -g` (agent) |
| azd | relancer son installateur (admin) |
