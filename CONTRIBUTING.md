# Participer

Pas besoin de savoir programmer : un problème bien raconté ou une idée font avancer Lamelle autant que du code.

## Raconter un problème, donner une idée

- **Depuis l'app**, « À propos » › « Signaler un problème » ouvre un ticket déjà rempli : la version, le téléphone, et où l'app s'est
  arrêtée. Relisez-le avant de l'envoyer : tout le monde pourra le lire.
- **Depuis un navigateur**, [choisissez un formulaire](https://github.com/wicra/Lamelle/issues/new/choose).

Un modèle qui pose problème aide beaucoup, si vous acceptez de le montrer. Ne mettez jamais d'adresse, de mot de passe ou de clé.

## Corriger un texte

Les noms et les explications des réglages viennent d'ElegooSlicer. Ceux qui manquent ou se lisent mal en français sont dans
[`engine/i18n/fr.po`](engine/i18n/fr.po), qui passe avant : ajoutez-y le texte anglais et le vôtre. Ce fichier se modifie depuis
GitHub, sans rien installer.

## Proposer du code

1. Pour un grand changement, ouvrez d'abord un ticket : il évite de travailler pour rien.
2. Préparez l'app sur un ordinateur sous Linux : [`app/README.md`](app/README.md), et [`engine/README.md`](engine/README.md) pour le moteur.
3. Gardez une chose par proposition, avec un test qui échoue sans elle.
4. Vérifiez : `cd app && flutter analyze && flutter test`. Pour le moteur : `engine/test/test_engine.py`.

Ce qui guide les choix :

- **Le même G-code que le PC.** Le test `SameAsDesktop` compare chaque commande avec ElegooSlicer. Les sources du moteur ne sont jamais
  modifiées : ce qui doit changer est dans `engine/patches/`.
- **Simple d'abord, complet ensuite.** L'écran montre ce que tout le monde utilise ; le reste est à une touche, jamais absent.
- **Rien ne quitte le téléphone** sans que la personne le demande.
- **Tous les écrans** : petit téléphone, grandes lettres, téléphone couché, tablette, et lecteur d'écran. `app/test/visit.dart` les essaie.

Le code est en anglais, l'interface et la documentation en français. En proposant du code, vous acceptez qu'il soit publié sous
[AGPL-3.0](LICENSE), comme le reste.
