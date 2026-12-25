<img src="docs/logo.svg" width="96" alt="">

# Lamelle

Un slicer complet pour les imprimantes Elegoo, **entièrement sur le téléphone** : pas de serveur, pas de compte. Il contient le
moteur d'ElegooSlicer, et produit donc le même G-code que le logiciel sur ordinateur.

Application indépendante, ni éditée ni approuvée par ELEGOO. Licence AGPL-3.0.

## Installer

1. Sur le téléphone (Android 9 ou plus récent), ouvrir la page **Releases** de ce dépôt en étant connecté à GitHub.
2. Télécharger `Lamelle-….apk`, l'ouvrir, et autoriser l'installation depuis le navigateur quand Android le demande.

Une nouvelle version s'installe par-dessus l'ancienne, sans perdre les projets.

## Dans ce dépôt

| Dossier | Contenu |
|---|---|
| [`app/`](app/README.md) | L'application (Flutter) : ce qu'elle fait, comment la développer. |
| [`engine/`](engine/README.md) | Le moteur (C++), compilé pour Android par GitHub Actions. |
| [`CHANGELOG.md`](CHANGELOG.md) | Ce qui change à chaque version. |
