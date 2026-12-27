# Imprimer de partout avec Home Assistant

Lamelle peut parler à l'imprimante de deux façons :

- **en Wi-Fi**, directement, quand le téléphone est à la maison. C'est la liaison la plus complète ;
- **par Home Assistant**, de n'importe où. L'imprimante reste chez vous, sans cloud d'ELEGOO ni compte.

## Ce qu'il faut

1. Un Home Assistant joignable depuis l'extérieur, par une adresse en `https`.
2. L'intégration **Elegoo Printer** (`elegoo_printer`, à installer avec HACS), qui connaît déjà votre imprimante.
3. Dans Lamelle : toucher le nom de l'imprimante, « Ajouter une imprimante », « Par Home Assistant », puis l'adresse.

Deux façons de se connecter, au choix :

- **« Mon compte »** : l'identifiant et le mot de passe de Home Assistant, validation en deux étapes comprise ;
- **« Une clé »** : ce que Home Assistant appelle un jeton d'accès de longue durée. « Créer une clé » ouvre la page où la faire : tout en
  bas, « Créer un jeton ». Copiez-la, puis touchez « Coller ». Pour la retirer un jour, supprimez-la sur cette même page.

L'app liste alors les imprimantes que Home Assistant connaît.

## Ce que l'app peut faire

| | En Wi-Fi | Par Home Assistant |
|---|---|---|
| Envoyer le G-code et lancer | ✅ | ✅ |
| Choisir la bobine de chaque filament | ✅ | ✅ |
| Suivre : couche, temps restant, températures | ✅ | ✅ |
| Pause, reprise, arrêt | ✅ | ✅ |
| Caméra | ✅ | ✅ |
| Lumière, vitesse | ✅ | ✅ si l'intégration les propose |
| Chauffer, ventiler | ✅ | ✅ |
| Fichiers de l'imprimante : relancer, supprimer | ✅ | ✅ |
| Problème de l'imprimante et quoi faire | ✅ | ✅ ; la raison d'une pause : étendue |
| Sonner quand l'impression finit ou s'arrête, app fermée | ✅ | ✅ |
| Images des fichiers, historique, vidéos | ✅ | étendue |
| Déplacer la tête, charger une bobine, mesurer le plateau, arrêt d'urgence | ✅ | étendue |
| Tester le Canvas | ✅, page ouverte | étendue, même app fermée |
| Vérifier les bobines avant d'imprimer | ➖ | étendue |
| Filmer, choisir la face du plateau au lancement | ✅ | étendue |
| Décompter les bobines | ce qui est lancé d'ici | étendue : tout ce qui est imprimé |
| Fichiers de plus de 100 Mo | ✅ | étendue |

**Étendue** : avec une version de l'intégration qui n'est pas encore diffusée. L'app demande à votre Home Assistant ce qu'il sait faire, et
ne montre que cela : rien à régler le jour où vous l'aurez.

## Sécurité

- Le mot de passe va seulement à votre Home Assistant et n'est jamais gardé. L'app garde l'accès qu'il lui donne ; vous pouvez le
  retirer dans Home Assistant, sur la page de votre profil.
- Une adresse d'Internet sans `https`, ou dont le certificat n'est pas valable, est refusée. Une redirection vers une adresse sans
  chiffrement n'est jamais suivie.
- Les accès restent dans l'espace de l'app, fermé aux autres apps. Ils ne partent pas dans la sauvegarde en ligne du téléphone.

## Si ça ne marche pas

| Message | Quoi faire |
|---|---|
| « Home Assistant ne répond pas à cette adresse. » | Ouvrir la même adresse dans le navigateur du téléphone, Wi-Fi coupé. |
| « La connexion à ce serveur n'est pas sûre… » | Le certificat du serveur a expiré, ou l'adresse n'est pas en `https`. |
| « Aucune imprimante Elegoo dans ce Home Assistant… » | Installer l'intégration Elegoo Printer, puis y ajouter l'imprimante. |
| « Home Assistant refuse cette clé. » | La copier en entier. Home Assistant ne la montre qu'une fois : en cas de doute, en créer une autre. |
| « Home Assistant a bloqué cet appareil après trop d'essais. » | Retirer l'adresse du fichier `ip_bans.yaml` de Home Assistant, puis le relancer. |
| L'envoi d'un très gros fichier échoue | Un intermédiaire (Cloudflare, proxy) limite souvent la taille à 100 Mo. Envoyer ce fichier depuis la maison ; la version étendue de l'intégration le reçoit en morceaux. |
