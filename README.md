# OpenWorld

Un monde ouvert en 3D, sans fin, où l'on incarne une poule. Il est fait avec Godot 4.7 en GDScript.

**[Jouer dans le navigateur](https://tdebarochez.github.io/openworld/)** : la version web est reconstruite et republiée à chaque push sur `main`.

![La poule sur la place du marché de Brovade, en fin d'après-midi](docs/screenshot.jpg)

Le monde se génère au fil des déplacements : prairies, forêts, rivières, lacs, océans et montagnes, villages reliés par des routes, et repères visibles de loin. Il vit au rythme des heures, des saisons et de la météo. Tout ce qui le compose est généré par du code : le terrain, les modèles 3D et les sons. Le projet ne contient aucun asset fait à la main.

## Ce qu'on y trouve

- **Le monde** : il est découpé en zones de 128 m, construites autour du joueur. Sur ordinateur, elles sont construites en arrière-plan. Leur détail diminue avec la distance, et la portée de vue va jusqu'à 2 km.
- **Les paysages** : prairies, forêts de trois essences, aux branches fractales (la même règle répétée du tronc aux rameaux, voir `tools/make_trees.py`), simples, normales ou denses selon l'option graphique « Branches des arbres », bosquets en lisière, lacs et fleurs. Au-delà de 80 m du joueur, les arbres de chaque zone sont regroupés en un seul modèle 3D très simplifié, aux couleurs de la saison.
- **Le relief** : sur l'ensemble du monde, environ 60 % de plaines et de collines habitables, 30 % d'océans, de lacs et de rivières, et 10 % de domaines enneigés toute l'année. Océans et massifs s'étendent sur un kilomètre ou plus. Les montagnes montent en pente douce, d'environ 18° en moyenne, jusqu'à une centaine de mètres. Depuis le point de départ, un océan et un massif sont à moins d'un kilomètre.
- **Les rivières** : elles font des méandres dans les plaines et creusent leur vallée à travers les collines, d'un lac ou d'un océan à l'autre. Larges de 15 à 27 m en général, elles s'étalent en terrain bas et se resserrent entre les hauteurs ; dans les virages, une plage borde la rive intérieure et la rive extérieure est plus raide. On peut y nager. Elles naissent au pied des montagnes, sans les entailler. Les routes les franchissent sur des ponts de pierre.
- **Les chemins** : ils relient les villages voisins en suivant le relief, contournent les forêts de clairière en clairière, les lacs et les autres villages. Deux chemins qui vont du même côté se rejoignent.
- **Les villages** : chacun a un nom et une particularité (puits, fontaine ou marché). On y trouve :
  - des maisons médiévales et des chalets, des lampadaires, des bancs et des bacs à fleurs ;
  - des chats sur les bancs ;
  - des maisons où l'on entre : la porte s'ouvre avec E, le rez-de-chaussée est meublé, éclairé par ses lustres, son feu et ses fenêtres. L'intérieur n'existe que tant que la porte est ouverte ou que la poule est dedans ; une fois dedans, l'extérieur n'est plus dessiné, et un halo (clair le jour, sombre la nuit) tient lieu de porte ouverte. Les portes se referment seules quand on s'éloigne (`interiors.gd`, `tools/make_interiors.py`) ;
  - de la fumée aux cheminées, des fenêtres qui s'allument le soir et du linge qui sèche ;
  - des forges, et des moutons et des vaches dans les prés autour.
- **Les repères** : tours en ruine, moulins à vent, ponts de pierre, chapelles et menhirs. Des cabanes de pêcheur bordent les lacs ; seuls les lacs plus grands qu'une zone (16 384 m²) ont un ponton, jamais les rivières.
- **Les feux de camp** : dans des clairières en forêt, loin des villages. On les repère à leur fumée le jour et à leur lueur la nuit, et on les entend crépiter.
- **Le temps** :
  - un cycle jour/nuit, avec la Voie lactée ;
  - quatre saisons, avec chacune sa musique ;
  - des nuages répartis en trois couches, de la pluie, de la neige et des orages ;
  - de la brume au fond des vallées le matin.
- **La poule** : elle marche, court, nage, bat des ailes en l'air et plane.
- **Les bruitages** : des pas différents sur l'herbe, la neige, le sable, le bois et la pierre ; l'eau quand la poule y tombe et y nage, le vent quand elle plane ; la pluie, fine ou battante, et le tonnerre. Chaque son bref a plusieurs variantes.
- **Les vues** : première personne, troisième personne et vue isométrique. Une carte montre la région autour du joueur.

## Commandes

Touches par défaut. Elles se changent dans le menu pause (Échap), qui les garde pour les parties suivantes.

| Touche | Action |
|---|---|
| ZQSD / WASD | Se déplacer (touches physiques, donc ZQSD sur un clavier AZERTY) |
| Maj | Courir |
| E | Ouvrir ou fermer la porte d'une maison, tout près d'elle |
| Espace | Sauter (sauf dans les maisons). En l'air : battre des ailes, jusqu'à 3 fois. Dans l'eau : remonter |
| (automatique) | En chute, dès qu'on ne bat plus des ailes, on plane. Commandes inversées comme un manche d'avion : souris vers le bas, cabrer (on remonte en perdant de la vitesse, jusqu'au décrochage) ; vers le haut, piquer (on accélère en perdant de l'altitude) |
| Souris | Regarder autour de soi |
| C | Changer de vue : première personne, troisième personne, isométrique |
| M | Carte |
| 1 à 4 | Saison |
| + / - | Avancer ou reculer l'heure |
| O / Maj+O | Plus ou moins d'objets |
| P / Maj+P | Portée de vue plus ou moins grande |
| N / Maj+N | Météo |
| L | Licences |
| Échap | Menu pause : reprendre, configuration des touches, licences, options graphiques (dont l'affichage de l'overlay d'infos : zones, saison, heure, objets, portée, météo). Le jeu est en pause tant qu'il est ouvert |

Sur écran tactile, toucher l'écran fait apparaître une croix directionnelle à gauche, un bouton de saut à droite et un bouton menu en haut à droite. Ils disparaissent quelques secondes après le dernier toucher.

La position de la poule et la direction de son regard sont enregistrées chaque seconde : au lancement suivant, la partie reprend au même endroit. Sur le web, c'est le navigateur qui les garde. Pour repartir du point de départ, supprimer `position.cfg` dans le dossier de données du jeu (dans l'éditeur : Projet > Ouvrir le dossier de données utilisateur).

## Lancer le jeu

Il faut [Godot 4.7](https://godotengine.org).

1. Lancer le jeu depuis la racine du dépôt :

   ```bash
   godot --path .
   ```

   On peut aussi ouvrir `project.godot` dans l'éditeur et appuyer sur F5.

2. Pour la version web, créer d'abord le dossier de sortie :

   ```bash
   mkdir -p build/web
   ```

3. Exporter la version web. Elle utilise le moteur de rendu « Compatibility » (WebGL 2), plus léger que celui de l'ordinateur :

   ```bash
   godot --headless --path . --export-release "Web" build/web/index.html
   ```

4. Servir le dossier en local :

   ```bash
   python3 -m http.server 8060 -d build/web
   ```

5. Ouvrir http://localhost:8060.

## Tests

Chaque test est un script autonome qui affiche une ligne `… OK` en cas de succès.

1. Importer les assets, une fois :

   ```bash
   godot --headless --path . --import
   ```

2. Lancer un test, par exemple :

   ```bash
   godot --headless --path . -s tests/test_world.gd
   ```

3. Ou les lancer tous :

   ```bash
   tools/run_tests.sh
   ```

   Le script signale chaque test en échec (un `assert` raté bloque Godot au lieu de le quitter, d'où un délai maximal par test). La CI GitHub Actions (`.github/workflows/tests.yml`) le lance à chaque push et pull request.

## Budgets

### Temps de rendu sur ordinateur

Cible : 60 images par seconde, soit **16,7 ms par image**, sur un M1 Pro en 2560×1440, **toutes options graphiques désactivées**. Chaque option a ensuite son propre budget, qui s'ajoute à ces 16,7 ms.

| Élément | Mesuré (deux passages) | Budget |
|---|---|---|
| **Image sans option** | **13,3 et 15,3 ms** | **16,7 ms** |
| Nuages volumétriques | + 10,1 et 10,3 ms | + 12 ms |
| Reflets sur l'eau | + 5,9 et 7,5 ms | + 9 ms |
| Flou de mouvement | + 3,6 et 4,7 ms | + 5,5 ms |
| Ombres douces | + 3,7 et 3,9 ms | + 4,5 ms |
| Lumière à travers les feuilles | + 2,7 et 3,2 ms | + 4 ms |
| Occlusion ambiante | + 2,3 et 2,1 ms | + 3 ms |
| Rayons de lumière | + 0,8 et 1,3 ms | + 1,5 ms |
| Bruit procédural | + 0,8 et 1,1 ms | + 1,5 ms |
| Relief des surfaces | + 0,9 et 0,9 ms | + 1,5 ms |
| Branches des arbres « Denses » (sur secteur) | + 0,3 et moins de 0,1 ms | + 1,5 ms |
| Chaque autre option | moins de 0,8 ms | + 1 ms |

Le coût d'une option est le temps qu'elle ajoute quand on l'active seule, au village ou au bord d'un lac : le plus élevé des deux compte. Les rayons de lumière sont mesurés à 19 h, soleil bas, et le flou de mouvement en tournant la tête. Sauf mention « sur secteur », mesures faites sur batterie, en mode économie d'énergie ; d'un passage à l'autre, l'image entière varie d'environ 2 ms et une option d'environ 1 ms : refaire la mesure avant de conclure à un petit dépassement.

Dans l'image sans option, au village, chaque élément a aussi son budget. Son coût est le temps gagné quand on le retire ; ces coûts se recoupent (un arbre projette aussi une ombre), leur somme ne donne pas le total.

| Élément | Mesuré (deux passages) | Budget |
|---|---|---|
| Terrain | 1,9 et 2,3 ms | 3,5 ms |
| Ombres du soleil | 1,6 et 2,2 ms | 3,0 ms |
| Arbres (à branches fractales, sur secteur) | 1,6 et 2,3 ms | 2,5 ms |
| Buissons | 1,2 et 0,9 ms | 1,5 ms |
| Fleurs | 0,4 et 1,1 ms | 1,5 ms |
| Maisons | 0,5 et 0,3 ms | 0,8 ms |
| Eau | 0,5 et 0,2 ms | 0,8 ms |
| Rochers, poule, autres objets | moins de 0,4 ms | 0,5 ms |

Refaire la mesure (une fenêtre s'ouvre quelques minutes, la laisser au premier plan, écran déverrouillé) :

```bash
godot --path . -s tools/frame_budget.gd
```

La CI ne la lance pas : elle n'a pas de carte graphique.

### Temps de rendu de la version web

Cible : 40 images par seconde, soit **25 ms par image**, dans Chrome sur un M1 Pro en 2560×1440, **toutes options graphiques désactivées**. Chaque option a ensuite son propre budget, qui s'ajoute à ces 25 ms.

| Élément | Au village | Au bord d'un lac | Budget |
|---|---|---|---|
| **Image sans option** | **9,4 ms** | **6,3 ms** | **25 ms** |
| Reflets sur l'eau | + 8,1 ms | + 3,7 ms | + 10 ms |
| Nuages volumétriques | + 1,5 ms | + 6,0 ms | + 8 ms |
| Occlusion ambiante | + 0,3 ms | + 0,8 ms | + 1,5 ms |
| Textures photo | + 0,7 ms | + 0,5 ms | + 1,5 ms |
| Ombres douces | + 0,1 ms | + 0,7 ms | + 1,5 ms |
| Branches des arbres « Denses » | pas encore mesuré | pas encore mesuré | + 3 ms (provisoire) |
| Chaque autre option | moins de 0,3 ms | moins de 0,3 ms | + 0,5 ms |

Le coût d'une option est le temps qu'elle ajoute quand on l'active seule ; le plus élevé des deux lieux compte. Mesures faites sur batterie, en mode économie d'énergie (moyenne de deux passages). Les rayons de lumière et le flou de mouvement n'existent pas sur le web.

Refaire la mesure (une fenêtre Chrome s'ouvre quelques minutes, la laisser au premier plan ; il faut les modèles d'export web de Godot) :

```bash
tools/web_frame_budget.sh
```

La CI ne la lance pas non plus.

### Poids de la version web

| Données du jeu (`index.pck`) | Mesuré | Budget |
|---|---|---|
| Textures | 2,67 Mo | 28 Mo |
| Sons | 7,03 Mo | 12 Mo |
| Modèles | 5,35 Mo | 9 Mo |
| Code et reste | 0,39 Mo | 1 Mo |
| **Total** | **15,44 Mo** | **50 Mo** |

S'y ajoute, hors budget, le moteur Godot (`index.wasm`), dont le poids ne dépend que de la version de Godot : 39,5 Mo, 10,1 Mo une fois compressé.

La CI fait ce contrôle à chaque push et pull request, et échoue si un budget est dépassé. En local :

```bash
tools/web_budget.sh
```

Pour changer un budget, modifier le script (`tools/web_budget.sh` pour le poids, `tools/measure_frames.gd` pour les temps) et ce tableau.

## Générer les assets

Les modèles 3D sont produits par des scripts Blender déterministes : les relancer redonne exactement les mêmes fichiers. Toutes les couleurs viennent d'une palette commune, `assets/palette.json`.

1. Régénérer un modèle (ici les maisons) :

   ```bash
   /Applications/Blender.app/Contents/MacOS/Blender --background --python tools/make_houses.py
   ```

2. Régénérer les sons et les musiques (il faut `numpy`) :

   ```bash
   python3 tools/make_sounds.py
   ```

3. Régénérer les chants d'oiseaux :

   ```bash
   python3 tools/make_chirps.py
   ```

4. Régénérer les textures photo, avec ImageMagick, depuis les archives `1K-JPG` d'[ambientCG](https://ambientcg.com) (licence CC0) décompressées, un dossier par texture (leurs noms sont dans le script) :

   ```bash
   tools/make_photos.sh dossier_des_archives
   ```

5. Redessiner la texture de plumes, la seule qui ne vienne pas d'une photo (il faut `numpy` et `Pillow`) :

   ```bash
   python3 tools/make_feathers.py
   ```

6. Réimporter ensuite les assets dans Godot :

   ```bash
   godot --headless --path . --import
   ```

## Organisation

| Fichier | Rôle |
|---|---|
| `world.gd` | Zones, terrain, rivières, villages, routes, cabanes, repères, interface |
| `player.gd` | Déplacements, battements d'ailes, vol plané, caméras |
| `hen.gd` | Animations de la poule |
| `daynight.gd` | Heure du jour, soleil, lune, ciel, étoiles, étalonnage des couleurs |
| `seasons.gd` | Saisons : couleurs, feuillage, neige, fleurs |
| `weather.gd` | Météo, pluie, neige, orages |
| `roads.gd` | Tracé des chemins entre les villages : le moins de montées et de forêt possible |
| `erosion.gd` | Érosion hydraulique des montagnes : ravines et vallées |
| `water.gd` | Eau des océans, des lacs et des rivières : vagues de Gerstner, écume sur les crêtes, calme au bord |
| `clouds.gd` | Nuages, en volume (raymarching) ou à plat selon l'option graphique |
| `life.gd` | Vie des villages : fumée, fenêtres, linge, forges, troupeaux |
| `ambience.gd` | Sons d'ambiance selon le lieu |
| `bed.gd` | Son de fond continu (pluie, vent), sans coupure sur le web |
| `variants.gd` | Variantes d'un même son, jamais deux fois la même de suite |
| `birds.gd` | Oiseaux |
| `audio.gd` | Musique et sons du joueur |
| `map.gd` | Carte |
| `menu.gd` | Menu pause, configuration des touches, options graphiques, réglages sauvegardés |
| `resume.gd` | Position de la poule, enregistrée en continu et reprise au lancement |
| `photo.gd` | Textures photo (option graphique), projetées sur chaque matière et teintées par la palette |
| `gfx.gd` | Options graphiques : bruit, relief, rugosité, ciel HDR, ombres douces, reflets sur l'eau, lumière dans les feuilles, pollen et lucioles… |
| `motion_blur.gd` | Flou de mouvement (ordinateur seulement) |
| `credits.gd` | Écran des licences |
| `touch.gd` | Commandes tactiles |
| `tools/` | Scripts de génération des modèles et des sons |
| `tests/` | Tests |
| `assets/` | Modèles, sons et palette générés |

## Licences

Le code, les scripts de génération et les assets générés de ce dépôt sont sous licence MIT : voir [LICENSE](LICENSE).

Le moteur Godot est aussi distribué sous licence MIT. Le jeu affiche sa notice de licence, et celles des composants qu'il embarque, avec la touche L ou depuis le menu pause.
