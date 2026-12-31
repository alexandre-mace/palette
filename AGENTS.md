# Palette

La fenêtre de ⌘ Espace, à la place de Raycast et de Spotlight : elle ouvre les apps, les pages de Réglages
et les fichiers, calcule, et cherche dans l'historique du presse-papiers (⌃⌥V), les emojis (⌃⌥E) et les icônes Lucide (⌃⌥L).
Elle traduit (⌃⌥T), prend une couleur (⌃⌥C), bloque le clavier le temps de le nettoyer, teste la connexion
et désinstalle une app avec ses fichiers.
Toute la logique est dans `PaletteKit`, que [Tray](https://github.com/alexandre-mace/tray)
embarque ; `Sources/Palette` n'est que l'app autonome. Les deux partagent les réglages et
l'historique : une seule doit tourner à la fois.

- **La fenêtre** (`PalettePanel.swift`) est un panneau qui prend le clavier sans activer l'app :
  celle du dessous reste devant et reçoit le collage. Elle se ferme dès qu'elle perd le clavier.
- **Le collage** simule ⌘V, ce qui demande le contrôle de tout le Mac. Depuis macOS 27.3, il ne s'accorde
  plus dans « Accessibilité » mais dans « Ignorer les protections du système et des apps » ; choisir
  des apps une à une ne suffit pas. Sans lui, le contenu reste dans le presse-papiers et macOS
  propose de l'accorder, une fois par lancement.
- **Les raccourcis** passent par Carbon, la seule API sans autorisation. macOS accepte d'enregistrer un
  raccourci déjà pris par une autre app, sans erreur : ⌘ Espace doit être libéré dans Raycast.
- **L'historique** est dans `~/Library/Application Support/local.palette/` : lisible par le seul
  compte, hors Time Machine, jamais envoyé. Les copies marquées confidentielles ou temporaires
  (`org.nspasteboard`) et celles des apps exclues n'y entrent pas. Un mot de passe copié depuis une
  extension de navigateur qui ne le marque pas ne se reconnaît pas.
- **La lecture du presse-papiers** peut être refusée par macOS (`NSPasteboard.accessBehavior`) : l'historique resterait
  vide, donc le menu et la fenêtre le disent.
- **Les favoris** (`Pins.swift`) : ⌘P épingle une app ou un réglage en haut de l'accueil, au-dessus des commandes.
- **Les fichiers** (`FileSearch.swift`) viennent de l'index de Spotlight (`MDQuery`), par début de mot : « contient »
  est dix fois plus lent. Leurs attributs se lisent en un lot (`MDItemsCopyAttributes`), jamais un par un. Le code source,
  `node_modules`, `vendor` et la Bibliothèque sont écartés. Une app sans autorisation reçoit tout l'index ; lire l'icône
  propre à un fichier demanderait un accès, d'où l'icône de son type. Les fichiers arrivent après le reste, sans déplacer la sélection.
- **Le calcul** (`Calculator.swift`) a son propre analyseur : `NSExpression` ferme l'app sur une saisie incomplète.
- **Le classement** (`Matcher.swift`) : le nom avant les mots-clés, le début avant le milieu. Une
  modification se juge sur de vraies recherches (« feu », « heart », « trash-2 »), pas sur les scores.
- **La désinstallation** met les fichiers à la corbeille, jamais plus loin, et n'y touche que si l'app est
  partie (`Uninstaller.swift`). macOS réserve `Containers` et `Group Containers` à l'utilisateur : même le
  Finder refuse de les jeter pour nous, donc la fenêtre les montre et il les jette à la main.
  `SystemTraces.swift` retire l'ouverture à la connexion, les programmes de fond et les autorisations
  (`tccutil` ne connaît que les apps présentes : une app vide du même identifiant la remplace un instant). Les clés du trousseau sont effacées pour de bon :
  elles ne sont donc jamais cochées d'avance. `Leftovers.swift` coche ce qui porte l'identifiant ou le nom
  exact de l'app, montre le reste sans le cocher, et écarte ce qui revient à une autre app installée. Une règle se juge sur
  de vraies apps, sans rien supprimer : `PALETTE_LEFTOVERS=/Applications/X.app swift test --filter RealApp`.
- **Une app jetée à la corbeille** (`TrashWatcher.swift`) ouvre la fenêtre sur ses restes. macOS interdit de lire la
  corbeille : on retient le numéro de fichier de chaque app, et `fsgetpath` dit où elle est partie. Une app mise à
  jour, déplacée ou effacée n'ouvre rien. L'interrupteur est dans le menu.
- **La traduction** (`Translator.swift`) est celle de macOS, sur le Mac, avec la stratégie `highFidelity` : ses
  langues sont celles déjà téléchargées, et l'autre stratégie en demande d'autres. ⌃⌥T part du texte
  sélectionné quand l'app du dessous le donne. Google n'est ouvert que sur ⇧↩.
- **Le débit** vient de `networkQuality -s` : sans `-s`, l'envoi et la réception se mesurent ensemble et
  la réception tombe de moitié.
- **Le clavier bloqué** (`KeyboardLock.swift`) demande la même autorisation que le collage, et revient seul au
  bout de deux minutes, en veille ou au changement d'écran. Les tests ne le bloquent jamais : à essayer à la main.
- **Lucide et les emojis** sont des JSON produits par `Tools/build-data.py`, à relancer pour une
  nouvelle version ; les licences sont à côté. Un emoji que macOS ne sait pas dessiner est écarté.
- **Les ressources** : `Bundle.module` ne cherche qu'à la racine de l'app, où la signature n'admet
  rien. `Catalog.resources` regarde d'abord `Contents/Resources`, où les scripts de Palette et de
  Tray copient `palette_PaletteKit.bundle`.
- **Vérifier** : `swift test`, `PALETTE_REAL=1 swift test --filter RealTools` pour la vraie traduction et le vrai débit (`SearchTests` pour le vrai index), et `PALETTE_SNAPSHOTS=<dossier> swift test --filter Snapshot` pour
  dessiner chaque écran, en clair et en sombre, avec un historique inventé.
- **Construire** : `./build-app.sh`, ou `--install` pour l'app autonome.
