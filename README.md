<img src="docs/logo.svg" width="96" alt="">

# Lamelle

Un slicer complet pour les imprimantes Elegoo, **entièrement sur le téléphone** : pas de serveur, pas de compte. Il contient le
moteur d'ElegooSlicer, et produit donc le même G-code que le logiciel sur ordinateur.

**[Télécharger la dernière version](https://github.com/wicra/Lamelle/releases/latest)** · Android 9 ou plus récent, 64 bits

*A full on-device slicer for Elegoo printers, built on the ElegooSlicer engine. The app is in French.*

<p>
<img src="docs/images/guide.png" width="16%" alt="Le guide des pièces en couleurs, sur un logo en quatre pièces">
<img src="docs/images/tourner.png" width="16%" alt="Une pièce sur le plateau, avec les poignées pour la tourner">
<img src="docs/images/couches.png" width="16%" alt="L'aperçu des couches, avec la durée, la matière et le coût">
<img src="docs/images/comparer.png" width="16%" alt="Plusieurs postures comparées, avec leur temps et leurs supports">
<img src="docs/images/logo.png" width="16%" alt="Un logo devient une pièce en couleurs">
<img src="docs/images/assemblee.png" width="16%" alt="Les pièces d'un projet, écartées dans la vue assemblée">
</p>

## Ce qu'elle fait

- **Découvrir** : la première fois, un geste montré sur la pièce et des exemples qui se lancent d'un doigt, dont un
  guide pas à pas pour imprimer un logo en plusieurs couleurs. Aucune question, rien à passer.
- **Préparer** : STL, STEP, 3MF, OBJ, AMF, DRC, SVG, et vos photos et logos. Couper, peindre, écrire, mesurer, assembler, sur plusieurs
  plateaux.
- **Choisir pour vous** : « Optimiser » essaie plusieurs postures par de vraies découpes, et montre laquelle demande le moins de temps
  et de supports.
- **Régler** : tous les réglages et toutes les calibrations du PC, avec les mêmes noms.
- **Imprimer** : en Wi-Fi, ou de partout par votre Home Assistant. Choix des bobines, caméra, commandes, et une alerte à la fin.

Imprimantes : celles d'Elegoo pour préparer ; Centauri 2, Centauri Carbon 2 et celles sous Klipper (Moonraker) pour envoyer et suivre.

## Installer

1. Sur le téléphone, [télécharger](https://github.com/wicra/Lamelle/releases/latest) `Lamelle-….apk`.
2. L'ouvrir, et autoriser l'installation depuis le navigateur quand Android le demande.

L'app annonce ensuite elle-même les nouvelles versions. Elles s'installent par-dessus l'ancienne, sans perdre les projets.

Vous avez la 0.14.0 ou une version d'avant ? Une seule fois, il faut la désinstaller d'abord : [pourquoi, et que garder](CHANGELOG.md).

## Dans ce dépôt

| Dossier | Contenu |
|---|---|
| [`app/`](app/README.md) | L'application (Flutter) : ce qu'elle fait, comment la développer. |
| [`engine/`](engine/README.md) | Le moteur (C++), compilé pour Android par GitHub Actions. |
| [`CHANGELOG.md`](CHANGELOG.md) | Ce qui change à chaque version. |

| Document | Contenu |
|---|---|
| [Lamelle et ElegooSlicer](docs/DIFFERENCES.md) | Ce qui est pareil que sur le PC, ce qui change et pourquoi. |
| [Imprimer de partout](docs/HOME-ASSISTANT.md) | Relier l'app à Home Assistant. |
| [Performances](docs/PERFORMANCES.md) | Temps et mémoire, face au logiciel du PC. |
| [Recette](docs/RECETTE.md) | Ce qui est vérifié, et ce qui reste à essayer à la main. |
| [Suivi](docs/SUIVI.md) | Où en est le projet, les décisions, les risques. |

## Un problème, une idée

Dans l'app, « À propos » › « Signaler un problème » ouvre un ticket déjà rempli : il décrit le téléphone, jamais vos fichiers. Vous pouvez aussi
[choisir un formulaire](https://github.com/wicra/Lamelle/issues/new/choose). Pour aller plus loin : [participer](CONTRIBUTING.md).

## Licence

[AGPL-3.0](LICENSE), celle d'ElegooSlicer et d'OrcaSlicer dont vient le moteur. Les licences des autres composants sont dans l'app, « À propos ».

Application indépendante, ni éditée ni approuvée par ELEGOO.
