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
| 3 | Ouvrir un fichier : STL, STEP, 3MF, OBJ, AMF, DRC, SVG, ZIP, G-code | La pièce au milieu du plateau, à la bonne taille | 🤖 📱 |
| 4 | « Ouvrir avec Lamelle » depuis une autre app | Le fichier s'ajoute au projet ouvert | 🤖 👤 |
| 5 | Tourner, déplacer, agrandir au doigt | La pièce suit le doigt, s'arrête à plat, « Annuler » revient en arrière | 🤖 👤 |
| 6 | « Comparer » | Des propositions classées, avec leur temps et leurs supports. Jamais pire que l'actuelle | 🤖 |
| 6 bis | « Image » : un logo, une photo | La pièce ressemble à l'aperçu, chaque couleur dans son filament | 🤖 👤 |
| 6 ter | « Vue assemblée » après une coupe | Les morceaux se rejoignent exactement ; « Coller » met deux faces l'une contre l'autre | 🤖 |
| 7 | Choisir profil, filaments, réglages | Les mêmes noms et valeurs que sur le PC | 🤖 |
| 8 | Découper | Une avancée visible, qu'on peut arrêter. Le même G-code que le PC | 🤖 📱 |
| 9 | Regarder les couches | Couche par couche, par type de ligne, vitesse, débit… | 🤖 📱 |
| 10 | Envoyer à l'imprimante | La bonne bobine pour chaque filament, puis « lancée » | 🤖 👤 |
| 11 | Suivre | Couche, temps restant, caméra, pause, arrêt | 🤖 👤 |
| 11 bis | « Tester le Canvas » | Chaque bobine essayée, la raison et quoi faire pour celle qui bloque ; la buse refroidit | 🤖 👤 |
| 11 ter | Deux imprimantes qui impriment | Toutes deux en direct dans la liste, une seule notification pour les deux | 🤖 |
| 12 | Fermer l'app pendant une impression | Le téléphone sonne à la pause, à l'erreur et à la fin ; toucher l'alerte ouvre la page de l'imprimante | 🤖 📱 👤 |
| 13 | Fermer et rouvrir l'app | Tout est à sa place | 🤖 📱 |

## Ce qui ne doit jamais arriver

| Situation | Attendu | Vérifié |
|---|---|---|
| Une pièce de 200 000 triangles pendant qu'on touche l'écran sans arrêt | L'écran répond toujours, Android ne parle jamais d'app bloquée | 🤖 📱 👤 |
| Fichier abîmé, vide, ou trop grand | Un message clair, le projet intact | 🤖 |
| Appel, rotation, changement de thème, app en arrière-plan pendant une découpe | La découpe continue, rien n'est perdu | 🤖 📱 |
| Android arrête l'app faute de mémoire | Le projet revient, avec un ticket déjà rempli à envoyer | 🤖 |
| Autre app ou écran éteint pendant un envoi | L'envoi continue ; une notification dit s'il a réussi | 🤖 👤 |
| Wi-Fi coupé pendant un envoi | Un message, rien de lancé à moitié | 🤖 |
| Imprimante occupée | Rien n'est envoyé | 🤖 |
| Une bobine trop courte pour l'impression | Dit avant de lancer, avec la couche où elle finira | 🤖 |
| Des gestes au hasard, partout, pendant des minutes | Ni erreur, ni écran cassé | 🤖 |

## Confort

| | Vérifié |
|---|---|
| Du petit écran (320 × 480) à la tablette, debout et couché | 🤖 |
| Lettres agrandies de 60 % | 🤖 |
| Chaque champ de chaque page : le clavier vient, reste, et ne cache pas ce qu'on tape | 🤖 📱 |
| Lecteur d'écran : chaque bouton a un nom, assez de place pour le doigt, assez de contraste | 🤖 |
| Thèmes clair, sombre et « Verre noir » | 🤖 |
| Vibrations, fluidité, chaleur, batterie | 👤 |

## Ce que font les tests

| Où | Quoi | Nombre |
|---|---|---|
| `engine/test/test_engine.py` | Chaque fonction du moteur, et la comparaison du G-code avec ElegooSlicer | 284 |
| `app/test/` | Les écrans, avec le vrai moteur, une imprimante et un Home Assistant simulés | 315 |
| `app/integration_test/` | L'app installée sur un téléphone Android simulé : parcours, impression suivie app fermée, mise à jour, grosse pièce | 4 parcours |

Avant une version, deux programmes agissent au hasard pendant des heures : `engine/test/monkey.py` appelle toutes les fonctions du moteur, vérifie
qu'un refus ne change rien et que chaque action s'annule ; `app/test/app/monkey_test.dart` touche l'écran n'importe où.

Un tour complet (`app/test/app/tour_test.dart`) ouvre chaque page sur cinq écrans : petit téléphone, grandes lettres,
les deux ensemble, téléphone couché en grandes lettres, tablette.
Il touche chaque champ avec le clavier ouvert et signale ce qui est coupé, trop petit, caché, ou sans nom pour un lecteur d'écran.

Le G-code a aussi été comparé, commande par commande, à celui d'ElegooSlicer sur 978 pièces de vrais projets (version 0.15.0) :

| Résultat | Pièces |
|---|---|
| Identique à la commande près | 920 |
| Le PC lui-même ne donne pas deux fois le même G-code pour cette pièce | 36 |
| Refusée des deux côtés, pour la même raison | 15 |
| Vide sur une partie de sa hauteur : la ligne de commande du PC refuse, l'app prévient comme le fait la fenêtre du PC | 7 |

Les tests ne parlent jamais à une vraie imprimante.

## À faire sur un vrai téléphone, à chaque version

1. Installer la version par-dessus l'ancienne, vérifier que le dernier projet revient.
2. Ouvrir sa plus grosse pièce. La tourner, ouvrir « Comparer », découper, faire défiler les couches.
3. Éteindre l'écran pendant une découpe, revenir par la notification.
4. Envoyer une petite pièce à l'imprimante en Wi-Fi, puis une autre par Home Assistant, Wi-Fi coupé.
5. Pendant une impression, fermer l'app et éteindre l'écran. Mettre en pause depuis l'imprimante : le téléphone sonne en moins d'une minute.
6. En cas de lenteur ou d'arrêt : « À propos », « Signaler un problème », et envoyer le ticket.
