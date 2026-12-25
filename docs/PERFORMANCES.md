# Performances

## Face au logiciel du PC

Même machine (4 cœurs, sous Linux), mêmes projets, mêmes réglages : Centauri 2, buse de 0,4 mm, « 0.20mm Standard ». Chacun démarre, ouvre
le projet, le découpe et écrit son G-code. Le meilleur de trois essais est gardé. Le G-code est le même des deux côtés : c'est vérifié à part
(voir [DIFFERENCES.md](DIFFERENCES.md)).

| Pièce | Lamelle | PC, autant de cœurs | PC, tous les cœurs | Mémoire, Lamelle | Mémoire, PC |
|---|---|---|---|---|---|
| Benchy | 5,8 s | 5,2 s | 5,0 s | 429 Mo | 215 Mo |
| Lapin de Stanford, supports en arbre | 14,8 s | 13,4 s | 11,3 s | 820 Mo | 686 Mo |
| Test complet d'Autodesk | 4,1 s | 3,7 s | 3,2 s | 382 Mo | 241 Mo |
| Vase d'un million de triangles | 8,6 s | 7,5 s | 6,6 s | 770 Mo | 429 Mo |
| Plateau de 9 Benchy | 9,5 s | 8,0 s | 7,7 s | 1006 Mo | 562 Mo |

D'où vient l'écart :

- **Un cœur reste libre, exprès.** Lamelle calcule sur tous les cœurs sauf un, pour que l'écran réponde pendant la découpe. Le PC les prend
  tous. Ici c'est un cœur sur quatre ; sur un téléphone à 8 cœurs, un sur huit.
- **Lamelle prépare aussi la vue 3D**, vignette et couches : 0,4 à 1 s ici, sans carte graphique. Le PC est mesuré sans ses fenêtres et ne la
  prépare pas.
- **Mémoire** : pour Benchy, environ 70 Mo viennent du dessin sans carte graphique de cette machine, qu'un téléphone n'utilise pas. Le reste,
  ce sont surtout les profils, gardés prêts, et la pièce telle qu'elle est à l'écran.

Pour refaire la mesure : `python3 engine/test/bench.py` (voir l'en-tête du fichier). Rien d'autre ne doit tourner sur la machine.

**Ce que ce tableau ne dit pas** : le temps sur un vrai téléphone. Il dépend du modèle, et n'a pas encore été mesuré.

## L'aperçu des couches pendant qu'on le tourne

Redessiner des centaines de milliers de traits à chaque image demande trop à un téléphone. Pendant le mouvement, l'app en dessine moins, dans
cet ordre, du moins visible au plus visible :

1. ce que l'extérieur cache n'est pas dessiné ;
2. les petits traits qui se suivent sont reliés, à moins de 0,1 mm du tracé (moins d'un point de l'écran quand on voit tout le plateau) ;
3. s'il en reste trop pour ce téléphone, une couche en remplace plusieurs, avec leurs stries dessinées dessus.

| Pièce | Tous les traits | Après 1 | Après 2 |
|---|---|---|---|
| Benchy | 76 000 | 32 000 | 14 000 |
| Lapin de Stanford | 539 000 | 166 000 | 51 000 |
| Grand pot courbe, 426 couches | 692 000 | 237 000 | 56 000 |

(Traits comptés dans le G-code.)

L'app mesure le temps de chaque image et choisit la quantité qui convient au téléphone, entre 30 000 et 1 200 000 traits. Dès qu'on lâche, tout
revient. Le test `test_a_light_picture_looks_like_the_whole_one` compare les images à l'arrêt et en mouvement : au moins 96 % des points se
ressemblent avec 150 000 traits (la quantité de départ), au moins 70 % avec 40 000 : de dessus, de face, de trois quarts et pièce ouverte.

## Ne pas figer le téléphone

- La découpe, l'ouverture d'un fichier et la sauvegarde tournent derrière l'affichage, qui passe toujours avant.
- L'image complète se dessine par morceaux d'environ 10 ms : le reste du téléphone garde la main entre deux.
- Quand il reste peu de mémoire, l'app rend celle de la dernière découpe.

À chaque version, `app/integration_test/heavy.py` ouvre, découpe et tourne une très grosse pièce sur un téléphone simulé, et mesure combien de temps
l'app reste sans répondre. Pour la 0.11.0 : jamais plus de 0,36 s, quand Android propose de fermer une app au bout de 5 s.
