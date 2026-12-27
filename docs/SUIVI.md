# Suivi du projet

But : préparer, envoyer et suivre ses impressions depuis le téléphone, sans ordinateur, avec tout ce que sait faire ElegooSlicer.

## Où on en est

| Version | Date | L'essentiel |
|---|---|---|
| 0.9.0 | 24 décembre 2026 | Première version installable : tout le parcours, du fichier à l'imprimante, en Wi-Fi ou par Home Assistant. |
| 0.10.0 | 25 décembre 2026 | Nouvel accueil, « Comparer », plusieurs plateaux, coupe avec tenons, STEP, profils du PC, mises à jour depuis l'app. |
| 0.11.0 | 25 décembre 2026 | Ne fige plus sur les grosses pièces. Pièces tournées au doigt. L'imprimante au complet. Nom et logo « Lamelle ». |
| 0.12.0 | 25 décembre 2026 | Aperçu net pendant qu'on le tourne, toutes les calibrations, pièces d'essai, matières mélangées, pièces plus longues que le plateau. Des milliers d'actions au hasard, et les défauts qu'elles ont montrés corrigés. |
| 0.13.0 | 26 décembre 2026 | Le téléphone sonne quand une impression finit ou s'arrête, app fermée comprise. Ce qu'il reste sur les bobines, et si ça suffira. |
| 0.14.0 | 26 décembre 2026 | Photos et logos en pièces à imprimer, vue assemblée, fichiers DRC, Home Assistant avec une clé, logo animé. Dépôt public. |
| 0.15.0 | 26 décembre 2026 | Moins de déchets entre deux couleurs, aide « Impression ratée », annuler une seule pièce (Klipper), envois qui survivent aux coupures. |
| 0.16.0 | 26 décembre 2026 | « Découvrir » : des cartes animées qui se lancent pour de vrai, et un guide pas à pas pour imprimer en plusieurs couleurs. |
| 0.17.0 | 28 décembre 2026 | « Tester le Canvas », toute l'imprimante à distance par Home Assistant, gros fichiers en morceaux, plusieurs imprimantes suivies à la fois. Voir [`CHANGELOG.md`](../CHANGELOG.md). |

## Ce qui reste

| Sujet | État |
|---|---|
| Essais au hasard du moteur et de l'app | en place, à relancer avant chaque version : [`RECETTE.md`](RECETTE.md) |
| Performances | mesurées face au PC : [`PERFORMANCES.md`](PERFORMANCES.md). Reste à mesurer sur un vrai téléphone. |
| Version iPhone | L’app prépare et découpe une pièce sur un iPhone simulé, vue 3D comprise ([`ios.yml`](../.github/workflows/ios.yml)). Reste à l’essayer sur un vrai iPhone ; pour l’y installer, il faut un compte Apple. |
| Version étendue de l'intégration Home Assistant | Prête et testée avec une imprimante simulée. Reste à essayer chaque commande sur une vraie Centauri 2, puis à la proposer à son auteur. |

## Décisions

| Décision | Pourquoi |
|---|---|
| Moteur d'ElegooSlicer tel quel, sans ses fenêtres | Même G-code que le PC. Les sources d'origine ne sont jamais modifiées : les corrections sont dans `engine/patches/`. |
| Tout sur le téléphone | Ni serveur, ni compte, ni abonnement. Fonctionne sans réseau, sauf pour envoyer. |
| Flutter pour l'interface, OpenGL pour la vue 3D | Un seul code pour Android et iPhone. La vue 3D a son propre fil : une grosse pièce ne bloque pas les boutons. |
| Home Assistant pour imprimer de loin | Déjà chez l'utilisateur et sous son contrôle, sans le cloud du fabricant. |
| Licence AGPL-3.0 | Celle du moteur, qui s'impose à l'app entière. |

## Risques

| Risque | Ce qui est fait | Ce qui manque |
|---|---|---|
| La clé qui signe l'app se perd : plus aucune mise à jour ne s'installerait par-dessus l'ancienne. | C'est arrivé avant la 0.15.0, avec une clé rangée dans un stockage temporaire. La nouvelle est dans un secret du dépôt, vérifiée tous les trois jours et avant chaque version ; le propriétaire en garde une copie. | — |
| Un modèle énorme épuise la mémoire du téléphone. | Mémoire rendue après chaque découpe, projet sauvegardé en continu, rapport proposé après un arrêt. | Essais sur de vrais téléphones, avec peu de mémoire surtout. |
| Une commande dangereuse à l'imprimante. | Rien ne part vers une imprimante occupée. Les limites de chauffe et de course viennent de son profil. | — |
| Le G-code s'écarte de celui du PC. | Comparaison automatique à chaque changement du moteur, et sur 978 vraies pièces pour la 0.15.0. | À refaire à chaque nouvelle version d'ElegooSlicer. |
| Android va demander que l'auteur d'une app installée hors du Play Store soit [déclaré](https://developer.android.com/developer-verification). | — | Compte gratuit « diffusion limitée » de Google, à ouvrir par le propriétaire. |

## Comment on travaille

- Chaque changement est essayé par les tests du moteur et de l'app. GitHub compile l'app, l'installe sur un téléphone simulé et y rejoue
  le parcours ; la version n'est publiée que si tout passe.
- Une version = un numéro dans `app/pubspec.yaml` et un titre dans `CHANGELOG.md`. GitHub la publie seul.
- La liste de ce qui est vérifié : [`RECETTE.md`](RECETTE.md).
