# Nouveautés

## 0.17.0

**Tester le Canvas**
- Dans « Contrôle », un bouton amène chaque filament jusqu'à la buse, puis le retire, et réessaie une fois celui qui ne passe pas. Vous savez avant d'imprimer si toutes les couleurs passent, et quoi faire pour celle qui bloque.

**Toute l'imprimante par Home Assistant**
- Avec la version étendue de l'intégration Elegoo Printer, la page « Contrôle » fait à distance ce qu'elle fait en Wi-Fi : prise d'origine et déplacements, charger et retirer une bobine, dire ce qu'elle contient, mesures, arrêt d'urgence.
- L'historique arrive aussi, avec les grammes pris sur chaque bobine et les vidéos, ainsi que les images des fichiers et la raison d'une pause.
- Au lancement : filmer, choisir la face du plateau, et « Vérifier les bobines avant », qui n'imprime rien si une couleur ne passe pas.
- Home Assistant décompte lui-même les bobines, d'où que l'impression soit lancée. Le poids noté dans l'app est noté chez lui.
- Un gros fichier part compressé et en morceaux : plus de limite à 100 Mo, et une coupure ne fait recommencer qu'un morceau.
- Avec l'intégration d'origine, rien ne change : l'app ne montre que ce que la vôtre permet.

**Plusieurs imprimantes**
- « Mes imprimantes » dit en direct ce que fait chacune.
- Le téléphone suit toutes leurs impressions à la fois, et vous dit laquelle a besoin de vous.

**Corrigé**
- Une couleur restée coincée dans la tête est expliquée comme telle, avec quoi faire. L'app parlait à tort d'une bobine à recharger.
- Klipper : une connexion coupée au tout début d'un envoi pouvait arrêter l'envoi sans explication.

## 0.16.0

**Découvrir**
- Sur le plateau vide, des cartes animées montrent ce que l'app sait faire : une photo en relief, un prénom sur une pièce, couper ce qui est trop grand, peindre en plusieurs couleurs… Touchez-en une : elle se lance pour de vrai, sur votre pièce ou sur un exemple.
- « Un logo en couleurs » : un guide en six étapes, sur un vrai logo en quatre pièces, celui de l'équipe Décider. Toucher une lettre, changer sa couleur, découper, jeter moins, assembler. Faites-le vous-même ou laissez son bouton le faire ; fermez-le quand vous voulez. Vos bobines servent si vous en avez quatre.
  - Ce qu'il montre, calculé pour la Centauri 2 : les quatre couleurs ensemble, 59 changements, 32 g jetés et 1 h 59 pour 3 g de logo ; une pièce après l'autre, 3 changements, 2 g jetés et 19 min.
- Toutes sont dans le menu, à « Découvrir ».
- La première fois, un doigt montre sur le plateau comment déplacer une pièce et tourner autour. Il s'efface dès que vous touchez l'écran et ne revient pas. Aucune question, rien à passer.

**Imprimer**
- « Mesurer le plateau avant » se retient : éteignez-le une fois, il reste éteint.

**Tablette**
- Les pages se tiennent au milieu de l'écran au lieu de s'étirer d'un bord à l'autre.

## 0.15.0

**À réinstaller, une seule fois**
- La clé qui signait l'app a été perdue. Android refuse donc de mettre à jour la 0.14.0 et les versions d'avant : partagez vos projets et vos profils, désinstallez l'app, puis installez celle-ci. Reconnectez ensuite votre imprimante. Les prochaines mises à jour se feront toutes seules.

**Jeter moins de filament entre deux couleurs**
- Après la découpe, l'app dit combien de grammes partent à la poubelle. « Jeter moins » essaie quatre façons par de vraies découpes : un objet après l'autre, purger dans le remplissage, des couches plus épaisses, purger un peu moins.
- Deux petits cubes de deux couleurs, par exemple : 1 h 36 et 29 g jetés couche par couche, 11 min et moins d'un gramme l'un après l'autre.

**Impression ratée ?**
- Dans le menu, choisissez le dessin qui ressemble à votre pièce : décollée, fils, trous, couches décalées… L'app dit quoi essayer, dans l'ordre, et change le réglage ou ouvre le bon test d'un geste. Elle le propose aussi quand vous arrêtez une impression.

**Annuler une seule pièce**
- Une pièce s'est décollée ? Touchez-la sur le plan du plateau : les autres continuent. Pour les imprimantes Klipper (Neptune 4…) ; la Centauri 2 ne le permet pas.

**Déplacer et tourner, plus simple**
- Les flèches et les poignées sont sur la pièce : les chiffres X, Y, Z ne prennent plus de place. « Position exacte » et « Angle exact » les montrent à qui les veut.
- Une hauteur tapée est enfin gardée : la pièce reste en l'air au lieu de retomber sur le plateau.

**Signaler un problème**
- L'app remplit un ticket sur GitHub à votre place : son arrêt, le téléphone, jamais vos fichiers. Vous le relisez, puis vous l'envoyez.

**Corrigé**
- « Texte, logo » : le clavier se refermait dès qu'on touchait le texte d'une pièce, et rien ne s'écrivait.
- Chaque page a été ouverte sur un petit téléphone, en grandes lettres, téléphone couché et sur tablette, et chaque champ rempli avec le clavier :
  - le téléphone couché, le clavier cachait certains champs des réglages ;
  - des boutons et des titres étaient coupés ou illisibles sur un petit écran, dont « Copier » ;
  - un réglage laissé à l'imprimante affichait « nil » ; il affiche « Auto » ;
  - les interrupteurs et les boutons disent tous leur nom aux lecteurs d'écran : « Objets : 4 », et non plus « 4 » ;
  - les petits messages passent au-dessus de tout : certains restaient cachés derrière les réglages ou le clavier ;
  - la fenêtre des couleurs, celle de la purge, les plateaux et le choix d'un filament dépassaient d'un petit écran ;
  - téléphone couché, les réglages ont plus de place : la recherche est à côté des onglets ;
  - le nom d'un champ est dans le champ, et non plus à cheval sur son bord.
- Une centaine de textes étaient encore en anglais : des messages d'erreur, et l'explication de certains réglages. Ils sont en français.
- Un imprévu ne montre plus un message technique : l'app le dit simplement, et propose de le signaler. Un téléphone plein est annoncé comme tel.
- Un plateau dont tous les objets sont en « Ne pas imprimer » n'est plus dit « trop petit ».
- Un projet abîmé deux fois de suite ne remplace plus le premier « Plateau récupéré ».
- « Remplir le plateau » poussait les autres pièces hors du plateau. Elles restent maintenant où elles sont, et l'app remplit autour.
- Imprimantes Klipper : quitter l'app un instant puis y revenir laissait la page de l'imprimante figée.
- Avec « Objet par objet » choisi pour un seul plateau, l'app proposait une pause à une couche, qui n'aurait rien fait.
- « Retour », touché pendant que l'app travaillait, pouvait fermer deux pages au lieu d'une.
- « Optimiser » s'arrêtait net quand rien n'était à imprimer sur le plateau ; l'app le dit.
- Vue 3D : de très près, des carrés clairs pouvaient apparaître sur le plateau.
- Une pièce peinte puis passée en pouces ou en mètres pouvait remplir la mémoire du téléphone.
- « Fusionner » pouvait fermer l'app si des parties peintes étaient à des kilomètres l'une de l'autre, après une faute de frappe par exemple.

**Plus fluide**
- Au moindre changement, tout l'écran était redessiné pendant un cinquième de seconde pour rien. Ce n'est plus le cas.

**Plus solide**
- Une coupure du réseau pendant un envoi ne l'arrête plus : il reprend tout seul, et l'ordre d'imprimer n'est jamais donné deux fois. Vérifié en coupant le réseau à des moments tirés au hasard, pour les trois façons de se connecter.
- Un réseau qui se tait sans couper (tunnel, ascenseur, Wi-Fi trop loin) est remarqué : l'envoi recommence au lieu de rester bloqué.
- Le G-code de 978 pièces de vrais projets a été comparé à celui du PC, commande par commande. Les seuls écarts sont sur 36 pièces où le PC lui-même ne donne pas deux fois le même résultat.
- Certains supports dépendaient de ce qui avait été découpé avant, comme sur le PC tant qu'on ne le ferme pas. Chaque découpe repart maintenant de zéro.

## 0.14.0

**Une photo ou un logo devient une pièce**
- « Image », au départ ou dans « Ajouter » : un logo garde ses couleurs, chacune dans le filament qui lui ressemble. Une photo s'imprime en relief, dans les teintes de vos filaments, ou en lithophanie à mettre devant une lampe.
- L'aperçu montre la vraie pièce pendant que vous réglez. Vous pouvez aussi partager une image vers l'app depuis la galerie, ou poser un logo sur une pièce avec « Texte ».

**Vue assemblée**
- Dans le menu, les pièces de tous les plateaux se remettent ensemble, comme une fois montées. Ce que vous avez coupé ou séparé retrouve sa place tout seul.
- Écartez-les d'un curseur, cachez-en une, ou retrouvez-la sur son plateau. « Coller » met une face contre une autre. Rien ne bouge sur les plateaux.

**Home Assistant avec une clé**
- Plus besoin de donner votre mot de passe : créez une clé dans Home Assistant, collez-la dans l'app.

**Le logo s'anime**
- Le ruban se dépose à l'ouverture et pendant les chargements.

**Et aussi**
- Les fichiers DRC s'ouvrent, et se partagent : bien plus légers qu'un STL.
- L'aperçu des couches s'ouvre au plus près de la pièce, sans la ligne qui nettoie la buse.
- « Impression lancée » ne reste plus affichée une fois l'impression suivie ou finie.
- Avec de grandes lettres, les nombres à côté des curseurs ne sont plus coupés.

## 0.13.0

**Vous êtes prévenu**
- Le téléphone sonne quand une impression se termine, se met en pause ou s'arrête sans vous, même si l'app est fermée et l'écran éteint. Une notification montre où elle en est et vers quelle heure elle finit.
- « Me prévenir » est coché d'avance au moment de lancer. Pour une impression lancée ailleurs, touchez la cloche en haut de la page de l'imprimante.

**L'envoi continue sans vous**
- Un fichier en route vers l'imprimante continue quand vous passez à une autre app ou que l'écran s'éteint. Une notification montre où il en est, et dit si l'envoi a échoué.
- « Tout envoyer » met tous les plateaux d'un projet dans la mémoire de l'imprimante. Vous lancez chacun quand vous voulez.

**Ce qu'il reste sur vos bobines**
- Notez une fois le poids de filament d'une bobine : l'app retire ensuite ce que prend chaque impression, et rend ce qui n'a pas servi quand vous l'arrêtez.
- Avant de lancer, elle dit si la bobine suffit. Sinon, elle donne la couche et l'heure où il faudra la changer.

**Une pause que personne n'a demandée**
- La page de l'imprimante dit ce qui a pu se passer, ce qu'il reste à imprimer en grammes, et quoi vérifier avant de reprendre.
- Si l'impression se remet en pause juste après « Reprendre », elle le dit aussi : inutile d'insister à distance.

## 0.12.0

**Toutes les calibrations du PC**
- L'imprimante a ses propres tests : fréquence et amortissement des vibrations, vitesse dans les angles, vitesses qui laissent de fines rides.
- L'avance de pression se règle aussi avec des lignes ou des chevrons, imprimés en quelques minutes, leur valeur écrite à côté.

**Des pièces d'essai**
- Benchy, test de tolérance, test des fils, petit chat… : huit modèles connus sont dans « Ajouter », avec ce que chacun permet de juger.

**Les réglages d'un objet**
- Un objet réglé à part peut donner ses réglages à tous les autres, ou revenir d'un coup à ceux du plateau.

**Mélanger des matières**
- Des filaments faits pour des températures différentes, comme le PLA et le PETG, s'impriment ensemble si vous le voulez : l'app prévient du risque et demande.

**Un aperçu net, même en mouvement**
- Pendant qu'on le tourne, l'aperçu des couches ressemble à celui qu'on voit à l'arrêt. Avant, il sautait des couches, ce qui faisait des rayures et des trous ; maintenant, il relie d'abord les traits trop petits pour être vus.
- Il prend aussi moins de mémoire.

**Plus rapide à l'ouverture**
- Une pièce qui vient de s'ouvrir se manipule tout de suite. Le conseil sur sa posture se cherche en arrière-plan, et s'efface devant ce que vous faites.

**Une pièce plus longue que le plateau**
- « Comparer » dit tout de suite si une pièce trop grande tient posée autrement, y compris en diagonale : une barre de 33 cm entre sur un plateau de 25,6 cm.

**Peindre et couper sans attendre**
- Le pinceau « Hauteur » est immédiat, même sur une pièce détaillée. Deux touches sur un Benchy pouvaient prendre 18 secondes.
- Couper, séparer ou réunir une pièce peinte est bien plus rapide quand la peinture couvre de grandes faces : jusqu'à dix fois dans nos essais.

**Corrigé**
- La barre de peinture tient à l'écran avec de grandes lettres, et ses tailles se tapent au clavier.
- Un message ne recouvre plus le conseil ou les boutons qui apparaissent juste après lui : il remonte.
- Ouvrir un G-code avec le téléphone couché, ou sur un petit écran, pouvait afficher une erreur à la place des couches.
- Une pièce mise en miroir puis tournée d'un quart de tour s'aplatissait avec « Ajuster au plateau », et son échelle affichait 0 %.
- « Fusionner les parties » fermait l'app quand un modificateur avait absorbé la dernière partie pleine de l'objet.
- Ajouter une pièce fermait l'app quand une autre, sur le plateau, était devenue trop petite pour avoir un contour.
- Convertir par erreur une pièce en mètres pouvait bloquer l'app sans fin (« Séparer en objets », peinture). Elle refuse maintenant de dépasser 10 m, et le dit.
- Quand on couchait ou tournait une seule copie d'un objet, une autre pouvait se retrouver en l'air ou sous le plateau : chacune touche maintenant le plateau.
- La découpe fermait l'app pour une pièce peinte, en partie sous le plateau, sans couches de fond.
- Un champ laissé vide dans un réglage pouvait bloquer tous les calculs suivants : l'ancienne valeur reste.
- « Couches variables » fermait l'app quand l'objet avait une tranche de hauteur réglée sans hauteur de couche à elle.

## 0.11.0

**Ne fige plus le téléphone**
- Les grosses pièces restent fluides, même quand elles comptent des centaines de milliers de triangles : le plateau et l'aperçu répondent au doigt pendant que l'app calcule, et le téléphone aussi.
- L'aperçu des couches se simplifie pendant qu'on le tourne, puis retrouve tous ses détails dès qu'on le lâche.
- Un plantage à l'ouverture de certaines pièces est corrigé : il venait du conseil sur la meilleure posture.
- Un gros fichier STEP s'ouvre presque deux fois plus vite, montre où il en est, et peut s'annuler.
- L'app rend au téléphone la mémoire d'une découpe finie. Le projet se sauvegarde sans rien bloquer.
- Si l'app s'arrête d'elle-même, elle propose au retour un rapport à partager. Il décrit le téléphone, jamais vos fichiers.

**Tourner une pièce au doigt**
- Une pièce touchée montre ses poignées : une par direction. La pièce suit le doigt, avec l'angle en grand.
- Elle s'arrête d'elle-même quand une face est à plat sur le plateau, avec une petite vibration.
- « Déplacer » montre des flèches, « Échelle » un coin à tirer. Un doigt sur la pièce la déplace, comme avant.

**Une meilleure configuration pour les pièces creuses**
- « Comparer » reconnaît ce qui tient tout seul d'une paroi à l'autre : plus de supports au fond d'un caisson ou d'un tiroir. Sur certaines pièces, c'est des heures d'impression en moins.
- Ces endroits sont peints sur la pièce : ils se voient, et se changent avec « Peindre », puis « Supports ».
- Plus de posture en équilibre sur une arête. Une pièce se pose droite, le long de ses parois.

**L'imprimante au complet**
- « Contrôle » : chauffer, ventiler, déplacer la tête et le plateau, charger une bobine et dire ce qu'elle contient, mesurer le plateau, tout arrêter.
- « Fichiers » : imprimer un fichier déjà dans l'imprimante, relancer une ancienne impression, retrouver ses vidéos.
- Un problème de l'imprimante (plus de filament, bobine coincée…) se voit dès l'écran d'accueil, avec ce qu'il faut faire.

**L'app s'appelle maintenant Lamelle**
- Un nouveau nom et un nouveau logo. C'est la même app : la mise à jour garde vos projets, vos réglages et vos imprimantes.

**Ouvrir un G-code**
- Un fichier déjà découpé s'ouvre comme un objet : ses couches se voient, avec le temps, la matière et les filaments, puis il part vers l'imprimante. ElegooSlicer, OrcaSlicer, Bambu Studio, PrusaSlicer, Cura, Simplify3D, ideaMaker.
- Aussi les plateaux déjà découpés d'un fichier `.gcode.3mf`. Chaque G-code a son plateau, à côté des autres.
- L'app demande votre accord quand le fichier est fait pour une autre imprimante ou une autre buse.

**Textes et logos sur les objets**
- Un texte s'écrit directement sur l'objet : il suit le clavier, puis le doigt. En relief, gravé, ou à fleur dans une autre couleur.
- À plat, le long d'une surface, tout autour d'un vase, ou lettre par lettre. Onze polices, et les vôtres.
- Un dessin SVG se pose de la même façon. Un texte ou un logo peut aussi former un objet à lui seul.
- Tout reste modifiable, ici comme sur le PC. L'app prévient quand un trait est trop fin pour la buse, ou quand un texte dépasse de l'objet.

**Corrigé**
- Après une nouvelle découpe, les couleurs de l'aperçu (vitesse, temps de couche…) suivaient l'échelle de la découpe d'avant.
- Un avertissement sur la température du plateau revenait à chaque impression en PLA. C'est maintenant un simple conseil, et seulement pour une imprimante fermée.
- Un message ne cache plus le bouton « Ouvrir un fichier ».
- La sauvegarde d'Android pouvait dépasser sa limite et ne rien garder. Vos projets y ont maintenant toute la place.

## 0.10.0

**Meilleure configuration**
- À l'ouverture d'une pièce, l'app dit si une autre posture éviterait des supports. « Comparer » découpe alors pour de vrai plusieurs postures et profils, et montre le temps, la matière et les supports de chacun, en image.
- Quatre propositions : recommandée, rapide, solide, soignée. Un geste applique, un geste annule, réglages compris.
- Les supports ne sont ajoutés que si la pièce en a besoin.

**Plus simple**
- Un accueil qui propose d'ouvrir un fichier, une forme ou un projet récent ; ajout d'objets et liste des objets du plateau.
- Les réglages essentiels d'abord : qualité, remplissage, parois, supports, adhérence. Tous les autres restent à côté.
- Quatre apparences, choisies sur leur miniature : comme le téléphone, claire, sombre, et « Verre noir », des panneaux de verre fumé sur du métal noir.
- Boutons plus grands, noms lus par TalkBack, très grandes polices.
- Depuis l'aperçu, un bouton « Plateau » ramène aux objets.
- L'app dit ce qui ne va pas et propose le remède : ajouter les supports qui manquent, ranger un objet qui dépasse.

**Se met à jour toute seule**
- Les versions suivantes arrivent en Wi-Fi. L'app les vérifie, puis les installe quand le téléphone ne sert pas (Android 12 et plus), ou d'un geste. Vos objets, vos réglages et vos imprimantes restent.
- Menu › À propos › Mises à jour : ce qui change, et comment vous voulez être prévenu.

**Plusieurs plateaux dans un projet**
- Autant de plateaux que vous voulez, comme sur PC. Ce qui ne tient pas sur l'un passe sur le suivant, et un objet change de plateau en deux gestes.
- « Tout découper » les découpe à la suite, et donne le temps et le poids de l'ensemble.
- Chacun peut avoir son nom, sa surface, son ordre d'impression, le mode vase et l'ordre de ses filaments, ou être verrouillé.
- À l'ouverture d'un projet du PC : tous ses plateaux, ou un seul.

**Couper en deux, comme sur PC et plus simplement**
- Dans les trois directions, et inclinée. La coupe se voit pendant qu'on la règle.
- Les moitiés tiennent ensemble : tenons, chevilles à part, clips ou queue d'aronde. L'app choisit la taille et la place ; un doigt en ajoute ou en enlève.

**Percer, assembler, mesurer**
- « Parties » : percer un trou, ajouter de la matière, donner ses propres réglages à une zone, y forcer ou y interdire les supports. Avec une forme de l'app ou celle d'un fichier, placée au millimètre depuis le coin de l'objet.
- « Combiner » deux objets ou deux parties : réunir, soustraire, ou garder ce qu'ils ont en commun.
- « Mesurer » au doigt : arêtes, trous, faces, et l'écart ou l'angle entre deux. Une mesure se corrige, et l'objet prend la bonne taille.
- Un texte posé sur un objet en suit la surface, même ronde ou bosselée.
- « Plus » : remplacer un objet par une nouvelle version de son fichier sans perdre ses réglages, lisser, alléger, changer l'unité d'un fichier fait en pouces.

**Vos profils du PC**
- « Mes profils » : importer ceux du PC (archive ZIP, fichier JSON, configuration ElegooSlicer ou OrcaSlicer), les renommer, les supprimer, les renvoyer vers le PC.
- Changer de profil, de filament ou d'imprimante ne perd plus vos réglages sans le demander : l'app dit lesquels, et propose de les garder.

**Plus complet**
- Fichiers **STEP** et SVG, archives ZIP. Un fichier est reconnu à son contenu, même si son nom a perdu son extension en route.
- Pause, changement de filament ou G-code à la couche choisie, depuis l'aperçu.
- Réglages par hauteur : d'autres couches ou un autre remplissage entre deux hauteurs d'un objet.
- Oreilles de bordure : des disques qui tiennent les angles sur le plateau, au doigt ou à tous les angles.
- Purge entre couleurs : la quantité jetée à chaque changement, en tout ou d'un filament à l'autre.
- Objets l'un après l'autre, dans l'ordre que vous choisissez ; copies à rendre indépendantes.
- Imprimante : suivi en direct depuis l'accueil, caméra, lumière, vitesse, et reprise des bobines en place dans le projet.
- L'heure de fin, si l'impression est lancée maintenant.

**Corrigé**
- Des pièces différentes pouvaient se chevaucher après « Disposer », ou en ajoutant une pièce à côté d'autres.
- Découper de nouveau un plateau inchangé donnait un G-code vide.
- L'aperçu montrait les objets au lieu des couches après une deuxième découpe, et pouvait se fermer sur une erreur.
- L'app restait bloquée quand Android recréait son écran, par exemple après un changement de fond d'écran.
- Dans l'aperçu, le curseur des couches n'avait presque plus de place quand le téléphone est tourné sur le côté.
- Les réglages d'un objet proposaient aussi ceux qui n'ont d'effet que sur tout le plateau, et gardaient grisés ceux de ses propres supports.
- Changer la couleur d'un filament remettait à zéro les volumes de purge du projet.
- Retirer un filament au milieu de la liste décalait les couleurs des objets. L'app demande aussi par lequel le remplacer.
- Changer de buse ou d'imprimante faisait perdre la liste des bobines et leurs couleurs.

**À savoir**
- Pas encore essayée sur un vrai téléphone, ni avec une vraie impression : surveillez la première.
- Pas d'envoi à la première Centauri Carbon. Par Home Assistant, 100 Mo de G-code au plus.

## 0.9.0

Première version à installer. Android 9 ou plus récent, téléphones et tablettes 64 bits.

**Préparer**
- Import STL, 3MF, OBJ et AMF, depuis l'app ou avec « Ouvrir avec » ; plusieurs objets et exemplaires.
- Déplacer, tourner, redimensionner, poser à plat, couper, ranger et orienter automatiquement, réparer.
- Texte en relief ou gravé, supports, couture et couleurs à peindre avec le doigt, pièces et modificateurs.
- Projets 3MF, repris là où vous les avez laissés.

**Découper**
- Le moteur d'ElegooSlicer 1.5.3.5, ses profils d'imprimantes et de filaments, et tous ses réglages en français avec recherche.
- Aperçu couche par couche, temps, poids et coût du filament.
- Impressions de calibration : température, débit, avance de pression, rétraction, débit maximal.

**Imprimer**
- Par **Home Assistant** (intégration Elegoo), de partout ; ou directement en Wi-Fi : Centauri 2, Centauri Carbon 2, Klipper.
- L'app montre les bobines en place, choisit la plus proche et prévient si la matière ne correspond pas.
- Suivi de l'impression, pause, reprise et arrêt.

**À savoir**
- Pas encore essayée sur un vrai téléphone, ni avec une vraie impression : surveillez la première.
- Pas de fichiers STEP. Pas d'envoi à la première Centauri Carbon. Par Home Assistant, 100 Mo de G-code au plus.
