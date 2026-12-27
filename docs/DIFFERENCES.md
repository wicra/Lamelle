# Lamelle et ElegooSlicer : ce qui est pareil, ce qui change

Lamelle contient le moteur d'ElegooSlicer 1.5.3.5, sans ses fenêtres. À réglages égaux, **chaque commande du G-code est la même que
celle du PC** : les tests `SameAsDesktop` découpent les mêmes projets avec le logiciel officiel et comparent ligne à ligne. Seuls
diffèrent les commentaires de date et de version.

✅ présent · ➕ présent, avec plus que le PC · ➖ absent, pour la raison indiquée

## Préparer

| Sur le PC | Dans Lamelle | |
|---|---|---|
| Ouvrir STL, STEP, 3MF, OBJ, AMF, DRC, SVG, ZIP | Aussi par « Ouvrir avec » et « Partager ». Un gros STEP montre son avancée et peut s'arrêter. | ➕ |
| *N'existe pas* | **« Image »** : un logo ou une photo devient une pièce, en couleurs, en relief ou en lithophanie. | ➕ |
| Pièces d'essai (Benchy, tolérance…) | « Ajouter », avec ce que chacune permet de juger. | ✅ |
| Déplacer, tourner, mettre à l'échelle, poser à plat, miroir | Au doigt, avec des poignées. La pièce s'arrête quand une face est à plat. Au millimètre près si on veut. | ➕ |
| Copies, remplir le plateau, copies indépendantes | Pareil. | ✅ |
| Disposer, orienter automatiquement | Pareil. | ✅ |
| *N'existe pas* | **« Comparer »** : plusieurs postures et profils essayés par de vraies découpes, pour moins de supports. Voir plus bas. | ➕ |
| Plusieurs plateaux | Chacun son plateau, son ordre d'impression, son mode vase. Tout se découpe d'un coup. | ✅ |
| Parties, trous, modificateurs, zones avec ou sans supports | Une partie ajoutée se place dessus, au travers ou au milieu selon son rôle. | ✅ |
| Opérations booléennes, séparer, assembler, réparer, alléger, lisser | Pareil. | ✅ |
| Couper : plan, tenons, chevilles, clips, queue d'aronde | Pareil. | ✅ |
| Mesurer | Un doigt sur une paroi courbe donne aussi son diamètre. On peut mettre la pièce à une taille mesurée. | ✅ |
| Peindre supports, couture, couleurs, surface rugueuse | Avec le doigt ; un second doigt tourne la vue. | ✅ |
| Texte et SVG, en relief ou gravés | Dix polices fournies, plus celles du téléphone. Le texte va sur la face plate la mieux vue. | ✅ |
| Oreilles de bordure, réglages par hauteur, couches variables | Pareil. | ✅ |
| Unités, remplacer un modèle, ordre des objets | Pareil. | ✅ |
| Copier les réglages d'un objet vers un autre | « Donner ces réglages aux autres ». | ✅ |
| Vue assemblée, assembler face contre face | Les pièces de tous les plateaux, qu'on écarte d'un curseur. « Coller » : on touche deux faces. Une pièce coupée y retrouve sa place, même retournée sur le plateau. | ➕ |

## Régler

| Sur le PC | Dans Lamelle | |
|---|---|---|
| Tous les réglages d'impression, de filament et d'imprimante | Tous, dans le même ordre et avec les mêmes noms. Une recherche, et une page « Essentiel ». | ✅ |
| Réglages d'un objet, d'une partie, d'une tranche | Pareil. Ne sont proposés que ceux qui ont un effet. | ✅ |
| Profils personnels | Créer, renommer, supprimer, échanger avec le PC. | ✅ |
| Synchroniser les profils par un compte | Aucun compte. Les profils passent par un fichier. | ➖ |
| Imprimantes d'autres marques | Seules les Elegoo sont fournies, pour garder l'app légère. | ➖ |
| Filaments, purge entre couleurs, tour de purge | Jusqu'à 16. | ✅ |
| Moins de déchets entre deux couleurs | « Jeter moins » compare quatre façons par de vraies découpes, avec les grammes et le temps. Le PC donne les réglages, à essayer un par un. | ➕ |
| Mélanger des matières de températures éloignées | L'app prévient et demande, au moment de découper. Sur le PC, une case à trouver dans les préférences. | ➕ |
| Calibrations : température, débit, avance de pression, rétraction, débit maximal, VFA, vibrations, angles | Toutes. On note la hauteur mesurée, l'app calcule la valeur et l'applique. | ➕ |
| Script après la découpe | Android n'exécute pas de programme extérieur. | ➖ |

## Découper et voir

| Sur le PC | Dans Lamelle | |
|---|---|---|
| Aperçu par couche, par vitesse, débit, température… | Pareil. Pendant qu'on le tourne, les traits trop petits pour être vus sont reliés : il reste fluide et net. | ✅ |
| Pause, changement de filament, G-code à une couche | Pareil. | ✅ |
| Voir le G-code | Pareil. | ✅ |
| Ouvrir un G-code existant | Sur son propre plateau, sans fermer le projet, et **il peut partir à l'imprimante**. Comprend aussi PrusaSlicer, Cura, Bambu Studio, Simplify3D et ideaMaker. L'app demande avant d'envoyer celui d'une autre imprimante. | ➕ |
| Enregistrer le projet en 3MF, le G-code, le STL, le DRC | Pareil, vers les fichiers du téléphone ou par « Partager ». | ✅ |
| Export du tracé en OBJ, `.gcode.3mf` | Sans usage pour imprimer depuis un téléphone. | ➖ |
| Continuer pendant la découpe | Une notification suit la découpe ; elle continue écran éteint. | ➕ |

## Imprimer

| Sur le PC | Dans Lamelle | |
|---|---|---|
| Envoyer en Wi-Fi, choisir la bobine de chaque filament | Centauri 2, Centauri Carbon 2, et toute imprimante Klipper avec Moonraker. | ✅ |
| Page « Appareil » | Caméra, lumière, vitesse, chauffe, ventilateurs, déplacements, bobines, mesures, fichiers, historique et vidéos. | ✅ |
| *N'existe pas* | **« Tester le Canvas »** : chaque filament va jusqu'à la buse et revient, avant une longue impression en couleurs. | ➕ |
| Imprimer de loin | Le PC passe par le cloud d'ELEGOO et un compte. Lamelle passe par **votre Home Assistant** : rien ne sort de chez vous. | ➕ |
| Envoyer tous les plateaux d'un coup | « Tout envoyer », dans la liste des plateaux. | ✅ |
| Savoir qu'une impression finit ou s'arrête | Le téléphone sonne, app fermée et écran éteint compris, en Wi-Fi comme par Home Assistant. | ➕ |
| Ce qu'il reste sur une bobine | Noté une fois, décompté à chaque impression lancée d'ici. Avant de lancer, l'app dit si ça suffit et, sinon, à quelle couche la bobine finira. | ➕ |
| Annuler une seule pièce pendant l'impression | Sur les imprimantes Klipper, en touchant la pièce sur le plan du plateau. La Centauri 2 ne le permet pas, ni du PC ni d'ici. | ✅ |
| Une impression ratée | Choisir le dessin du défaut : l'app dit quoi essayer et le règle, ou ouvre le bon test. | ➕ |
| Plusieurs imprimantes | Toutes d'un coup d'œil, et leurs impressions suivies ensemble. | ✅ |
| Serveurs OctoPrint, Duet, Repetier… | Pas prévus : les Elegoo ne les utilisent pas. | ➖ |

## Choix différents, voulus

- **« Comparer »** laisse sans supports les plafonds qui vont d'une paroi à l'autre sur 30 mm ou moins : l'imprimante les franchit seule.
  Ces endroits sont peints, donc visibles et modifiables. Une posture en équilibre sur une arête n'est jamais proposée.
- **Calibrations.** Vos profils ne changent qu'au moment où vous appliquez un résultat. Un test qui ne tiendrait pas sur le plateau est
  refusé ; le PC, lui, enlève des lignes sans le dire.
- **Avertissements.** Celui sur la température du plateau ne concerne que les imprimantes fermées, celui sur la buse seulement les
  filaments abrasifs : ils n'apparaissent que quand ils servent.
- **Départ des boucles.** Le point où commence une boucle dépend de la place sur le plateau. Une pièce posée ailleurs donne donc un
  G-code un peu différent, sur le PC comme ici.
- **Deux défauts du PC corrigés.** Un texte posé pile sur un angle de la pièce le fait planter. Un texte sans surface valable
  disparaît ; ici, il se pose à plat.
