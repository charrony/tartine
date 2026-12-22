# Politique de sécurité

tartine est un projet personnel, fourni « en l'état » (voir la [licence](LICENSE)), sans garantie. Il réduit la surface d'attaque d'un agent IA, mais ne la supprime pas : lisez la section **Limites et points d'attention** du [README](README.md) avant de vous y fier.

## Signaler une vulnérabilité

Si vous pensez avoir trouvé une faille de sécurité, **merci de ne pas ouvrir d'issue publique**. Contactez l'auteur en privé via les [GitHub Security Advisories](https://github.com/charrony/tartine/security/advisories/new) du dépôt.

Décrivez autant que possible :

- ce qui est touché (script, commande, étape du socle) ;
- comment reproduire le problème ;
- l'impact que vous envisagez.

Les réponses se font sur le temps libre : merci d'avance pour votre patience.

## Portée

Sont dans le périmètre : les scripts de ce dépôt (`provision.sh`, `zsh/tartine.zsh`, `bin/tartine-proxy`, `ssh/config.example`) et ce qu'ils configurent.

Sont hors périmètre, car tartine en dépend sans les maîtriser : Tart, Softnet, le framework de virtualisation d'Apple, et les outils installés dans la VM. Signalez ces failles à leurs projets respectifs.
