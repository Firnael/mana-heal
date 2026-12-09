<img src="logo.png" alt="" width="96" align="right">

# ManaHeal

Addon WoW Forever : en donjon, affiche la barre de mana du soigneur de votre groupe, pour savoir
d'un coup d'œil s'il faut l'attendre avant le prochain pack.

## Fonctionnalités

- **La barre de mana du soigneur**, avec son nom et son pourcentage, habillée comme la barre
  d'incantation du jeu et remplie comme les barres de vie de votre cadre de groupe. Le soigneur
  est le membre qui a le rôle Soigneur ; si personne ne l'a, tous les membres d'une classe qui
  soigne (prêtre, druide, paladin, chaman) ont leur barre.
- **Règle des cinq secondes** : après un sort payé en mana, une étincelle orange traverse la
  barre en 5 s. Quand elle arrive au bout, la régénération reprend.
- **Quand il boit** : l'icône de sa boisson apparaît à gauche de la barre, avec un battement et
  une surbrillance, et le temps restant.
- **Mana bas** (25 % et moins) : la barre bat doucement.
- Seulement en donjon : ailleurs, rien n'est affiché.
- Interface en français.

## Installation

1. Copier le dossier `ManaHeal` dans `<dossier du jeu>/_forever_/Interface/AddOns/`.
2. Relancer le jeu.

Pour développer depuis le dépôt sans copie, un lien suffit (macOS) :

```sh
ln -sfn ~/git/perso/wow-addons/mana-heal/ManaHeal "/Applications/World of Warcraft/_forever_/Interface/AddOns/ManaHeal"
```

## Commandes

| Commande | Effet |
|---|---|
| `/manaheal` | Déverrouille la barre pour la déplacer, ou la verrouille |

Un clic droit sur la barre fait la même chose. Déverrouillée hors donjon, elle montre votre propre
mana, pour avoir une barre à placer.

## Développement

Lua 5.1, comme le jeu.

```sh
luacheck .                                             # 0 avertissement attendu
luajit -b ManaHeal/Core.lua /dev/null && echo ok       # syntaxe Lua 5.1
```

## Licence

MIT, voir [LICENSE](LICENSE).
