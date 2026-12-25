# Recette

Ce que l'app doit savoir faire, et comment on le vérifie.

- 🤖 vérifié à chaque changement par les tests, avec le vrai moteur ;
- 📱 rejoué sur un téléphone Android simulé avant chaque version ;
- 👤 à essayer à la main sur un vrai téléphone : personne d'autre ne peut le faire.

## Le parcours

| | Étape | Attendu | Vérifié |
|---|---|---|---|
| 1 | Installer l'app par-dessus l'ancienne | Projets, réglages et imprimantes gardés | 🤖 📱 👤 |
| 2 | Choisir son imprimante au premier lancement | Son plateau et ses profils | 🤖 📱 |
| 3 | Ouvrir un fichier : STL, STEP, 3MF, OBJ, AMF, SVG, ZIP, G-code | La pièce au milieu du plateau, à la bonne taille | 🤖 📱 |
| 4 | « Ouvrir avec Lamelle » depuis une autre app | Le fichier s'ajoute au projet ouvert | 🤖 👤 |
| 5 | Tourner, déplacer, agrandir au doigt | La pièce suit le doigt, s'arrête à plat, « Annuler » revient en arrière | 🤖 👤 |
| 6 | « Comparer » | Des propositions classées, avec leur temps et leurs supports. Jamais pire que l'actuelle | 🤖 |
| 7 | Choisir profil, filaments, réglages | Les mêmes noms et valeurs que sur le PC | 🤖 |
| 8 | Découper | Une avancée visible, qu'on peut arrêter. Le même G-code que le PC | 🤖 📱 |
| 9 | Regarder les couches | Couche par couche, par type de ligne, vitesse, débit… | 🤖 📱 |
| 10 | Envoyer à l'imprimante | La bonne bobine pour chaque filament, puis « lancée » | 🤖 👤 |
| 11 | Suivre | Couche, temps restant, caméra, pause, arrêt | 🤖 👤 |
| 12 | Fermer et rouvrir l'app | Tout est à sa place | 🤖 📱 |

## Ce qui ne doit jamais arriver

| Situation | Attendu | Vérifié |
|---|---|---|
| Une pièce de 200 000 triangles pendant qu'on touche l'écran sans arrêt | L'écran répond toujours, Android ne parle jamais d'app bloquée | 🤖 📱 👤 |
| Fichier abîmé, vide, ou trop grand | Un message clair, le projet intact | 🤖 |
| Appel, rotation, changement de thème, app en arrière-plan pendant une découpe | La découpe continue, rien n'est perdu | 🤖 📱 |
| Android arrête l'app faute de mémoire | Le projet revient, avec un rapport à partager | 🤖 |
| Wi-Fi coupé pendant un envoi | Un message, rien de lancé à moitié | 🤖 |
| Imprimante occupée | Rien n'est envoyé | 🤖 |
| Des gestes au hasard, partout, pendant des minutes | Ni erreur, ni écran cassé | 🤖 |

## Confort

| | Vérifié |
|---|---|
| Du petit écran (320 × 480) à la tablette, debout et couché | 🤖 |
| Lettres agrandies de 60 % | 🤖 |
| Lecteur d'écran : chaque bouton a un nom, assez de place pour le doigt, assez de contraste | 🤖 |
| Thèmes clair, sombre et « Verre noir » | 🤖 |
| Vibrations, fluidité, chaleur, batterie | 👤 |

## Ce que font les tests

| Où | Quoi | Nombre |
|---|---|---|
| `engine/test/test_engine.py` | Chaque fonction du moteur, et la comparaison du G-code avec ElegooSlicer | 249 |
| `app/test/` | Les écrans, avec le vrai moteur, une imprimante et un Home Assistant simulés | 192 |
| `app/integration_test/` | L'app installée sur un téléphone Android simulé : parcours, mise à jour, grosse pièce | 3 parcours |

Avant une version, deux programmes agissent au hasard pendant des heures : `engine/test/monkey.py` appelle toutes les fonctions du moteur, vérifie
qu'un refus ne change rien et que chaque action s'annule ; `app/test/app/monkey_test.dart` touche l'écran n'importe où.

Les tests ne parlent jamais à une vraie imprimante.

## À faire sur un vrai téléphone, à chaque version

1. Installer la version par-dessus l'ancienne, vérifier que le dernier projet revient.
2. Ouvrir sa plus grosse pièce. La tourner, ouvrir « Comparer », découper, faire défiler les couches.
3. Éteindre l'écran pendant une découpe, revenir par la notification.
4. Envoyer une petite pièce à l'imprimante en Wi-Fi, puis une autre par Home Assistant, Wi-Fi coupé.
5. En cas de lenteur ou d'arrêt : « À propos », « Lenteur, blocage, arrêt ? », et partager le rapport.
