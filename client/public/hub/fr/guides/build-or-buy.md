# Faire, acheter, ou partir d'un socle ouvert

Une entreprise qui a dépassé ses outils se trouve devant un choix qu'on lui a presque toujours présenté avec deux options : acheter un produit du commerce ou faire développer quelque chose. Il y en a une troisième, et elle change le calcul. Ce guide met les trois côte à côte sur les huit questions qui comptent, dit quand chacune est la bonne réponse, et explique concrètement ce que « partir d'un socle » veut dire quand le socle est SORlean.

## Le choix classique, et pourquoi il laisse un goût amer

Acheter un produit du commerce est rapide et connu. Vous signez, vous paramétrez, vous formez, vous adaptez l'entreprise à l'idée que le produit se fait d'une entreprise. Les règles de votre entreprise vivent dans le code de l'éditeur, chaque personne qui a besoin d'un accès coûte une licence, et quand le produit ne fait pas quelque chose, soit vous vous en passez, soit vous payez un complément qui ne partage pas forcément les règles du produit.

Faire développer quelque chose est l'inverse. Vous obtenez exactement ce que vous avez demandé, et rien d'autre. L'équipe passe les premiers mois sur des choses dont toute entreprise a besoin depuis qu'il existe des factures : des tiers, des commandes, du stock, une comptabilité en partie double, des taxes, des permissions, un historique des changements. Ces parties sont difficiles à réussir et personne ne vous en remerciera. Puis le seul développeur qui comprend le résultat s'en va.

Les deux voies laissent un goût amer parce que toutes deux vous font payer la mauvaise chose. Avec le produit du commerce, vous payez pour toujours un logiciel qui, pour l'essentiel, ne parle pas de vous. Avec le sur mesure, vous payez une fois un logiciel qui ne parle que de vous, y compris les quatre-vingts pour cent qui n'en avaient pas besoin.

## La troisième option

Partir d'un socle ouvert : un système de référence complet, déjà construit et testé, sous une licence qui vous laisse posséder votre copie, et ne construire que la partie propre à votre entreprise. Le socle vous donne les quatre-vingts pour cent ; votre intégrateur construit les vingt.

C'est ce qu'est SORlean. Le logiciel est open source sous licence MIT. Il couvre les tiers, les ventes, les achats, le stock, la production, la comptabilité avec les états légaux de cinq pays, le personnel, les projets, une caisse, une boutique en ligne et le marketing, chaque règle étant appliquée dans une seule base de données PostgreSQL qui appartient à l'entreprise. Votre intégrateur ajoute vos produits, vos règles et vos écrans, en SQL lisible par n'importe quel autre intégrateur. La [page « pourquoi »](/fr/why) expose ce qui est là pour démarrer.

## Les trois options côte à côte

:::matrix Huit questions, trois façons de se doter d'un système de gestion
Question | Produit du commerce | Développement sur mesure | Socle ouvert (SORlean)
Délai de démarrage | semaines | mois | semaines
Coût initial | faible à moyen | élevé | moyen, délimité
Coût dans la durée | par utilisateur, grossit avec l'équipe | maintenance de votre propre code | du travail, plafonné à un employé junior par an
Adéquation à votre entreprise | vous vous adaptez à lui | exacte | cœur complet, vos spécificités ajoutées
Changements | feuille de route de l'éditeur, ou compléments | les vôtres, si le développeur est encore là | les vôtres, en SQL lisible que tout intégrateur peut reprendre
Intégrations et agents IA | par les connecteurs de l'éditeur | chacune est un développement | chaque application et chaque agent travaille sur la même base de données sous les mêmes règles
Propriété | vous louez le logiciel, vous exportez les données | vous possédez le code | vous possédez les données, les règles et le logiciel
Risque | dépendance à l'éditeur, hausses de prix, fonctions abandonnées | dépendance à une personne clé, les parties difficiles mal faites | un intégrateur à choisir, un hébergement à faire tourner
:::

Les colonnes sont volontairement courtes. La suite de ce guide développe les lignes qui décident de la plupart des choix : l'adéquation, les changements et la propriété.

## Quand le produit du commerce est le bon choix

Achetez un produit quand votre entreprise est proche du modèle du produit et que vous comptez le rester. Une entreprise qui vend des biens standard dans un seul pays, avec des prix simples, sans production et sans portail, sera bien servie par un produit mûr, et la formation, le support et la feuille de route de l'éditeur valent les licences. Achetez un produit quand personne, dans l'entreprise ou autour d'elle, ne voudra jamais lire ou changer une règle. Et achetez un produit spécialisé quand le besoin ne porte que sur une seule fonction : la facturation pour un indépendant, un service d'assistance, la paie. Un système de référence, c'est plus que ce dont ce travail a besoin.

Le [guide de décision](/docs/choosing) (en anglais) de la documentation dit la même chose depuis l'autre rive : quand choisir autre chose.

## Quand le développement sur mesure est le bon choix

Développez de zéro quand l'entreprise elle-même est le logiciel : une société dont le modèle de données est l'avantage concurrentiel et n'a rien de commun avec des commandes et des factures, ou une entreprise dont les contraintes réglementaires ou techniques interdisent tout socle qu'elle n'a pas écrit. Développez quand vous avez une équipe technique qui restera, et quand les parties standard, la comptabilité, les taxes, le stock, les permissions, ne sont vraiment pas nécessaires. Cette dernière condition est plus rare qu'il n'y paraît. La plupart des entreprises qui lancent un développement sur mesure découvrent les parties standard au troisième mois.

## Quand le socle ouvert est le bon choix

Partez d'un socle quand votre entreprise a les parties standard et quelque chose qui lui est propre par-dessus. Un distributeur avec des prix par client et un portail. Un fabricant avec sa propre façon de planifier les ordres de fabrication. Un bureau de services qui facture par jalon d'une manière qu'aucun produit ne prévoit. Un commerce avec une caisse et une boutique en ligne qui doivent partager un seul stock.

Partez d'un socle quand plusieurs programmes toucheront aux mêmes données : un client web, une boutique, une application mobile pour l'entrepôt, une intégration avec un transporteur, un assistant IA. Des règles dans la base de données, cela veut dire qu'aucun d'eux ne peut en oublier une.

Partez d'un socle quand la propriété compte : quand vous voulez que les données, les règles et le logiciel soient à vous, dans une base de données standard que vous copiez en une commande, sous une licence qui vous laisse partir. Le guide [À qui appartiennent vos données d'entreprise](/fr/guides/who-owns-your-data) détaille ce que cela signifie au moment de la sortie.

Et partez d'un socle quand vous voulez utiliser l'IA pour construire et pour faire tourner. Un agent de programmation à qui l'on donne les règles du projet peut étendre le système dans le style du projet ; un agent en production à qui l'on donne une clé à périmètre limité peut travailler dans l'entreprise sous les mêmes règles qu'une personne. Les deux sont plus difficiles sur un produit que vous ne pouvez pas lire et sur un code sur mesure que personne n'a documenté.

## Ce que « partir d'un socle » veut dire, concrètement

Quatre choses, dans l'ordre où elles arrivent.

**Un système de référence complet dès le premier jour.** Installez SORlean, chargez votre société, et vous avez les tiers, les devis et les commandes, les livraisons et le stock, les commandes fournisseurs et les factures fournisseurs, les factures et le grand livre, la TVA, le rapprochement bancaire, les employés et les congés, les projets et les heures, une caisse et une boutique, chacun avec son flux principal testé de bout en bout. L'entreprise de démonstration, Northwind, montre tout cela avec un an d'historique ; [les douze scénarios](/#try) vous font traverser les parties qui comptent pour un dirigeant.

**Ne construire que ce qui est à vous.** La mise en place est un périmètre : votre plan comptable et vos taxes, vos produits et vos listes de prix, les champs dont vos enregistrements ont besoin, les règles qui vous sont propres, les écrans dans lesquels vos collaborateurs travaillent, les intégrations avec votre banque, votre boutique et vos fournisseurs. Beaucoup de ces éléments ne demandent aucun travail technique : les champs personnalisés sont déclarés et contrôlés par la base de données, les workflows avec approbation sont des lignes plutôt que du code, les règles de prix sont des données. Ceux qui demandent du travail, c'est une table, une règle et un test. Les [recettes de mise en place](/docs/recipes) en montrent huit courantes, de l'approbation d'un fournisseur au prêt de matériel à des clients.

**En SQL lisible par n'importe quel intégrateur.** Les règles vivent dans la base de données sous forme de fonctions et de contraintes lisibles, avec un commentaire sur chaque table et chaque colonne. Un nouvel intégrateur, ou un nouveau développeur chez le même, ouvre le schéma et voit ce que l'entreprise impose et pourquoi. Il n'y a pas d'environnement propriétaire à apprendre ni d'éditeur à qui demander. La [référence du schéma](/docs/schema) est générée depuis la base de données en service, donc elle correspond toujours à ce qui existe réellement.

**Avec des agents IA de programmation qui reçoivent les règles dès le premier jour.** Le dépôt livre ses propres instructions pour les agents de programmation : où vivent les choses, ce qui est généré, ce qui ne change jamais, ce qui demande l'approbation d'une personne, et ce que « terminé » veut dire. Claude Code, Codex, Cursor et d'autres les lisent avant leur première modification, si bien que la première contribution d'un agent ressemble déjà au reste du code : la logique en SQL, le contrat régénéré, les tests et la documentation mis à jour. Les [prompts pour agents de programmation](/docs/agent-prompts) comprennent un prompt de base, des prompts de tâche pour les travaux courants et un prompt de relecture, ainsi qu'un générateur qui écrit le premier à partir d'une description de votre entreprise. Votre intégrateur s'en sert ; votre propre personne technique pourra le faire plus tard.

## Ce que la voie du socle vous demande

Un intégrateur à choisir, et le guide [Choosing an implementer](/guides/choosing-an-implementer) (en anglais) dit comment. Un hébergement à faire tourner : une base PostgreSQL gérée et un petit serveur, sur un compte qui vous appartient, que votre intégrateur installe et surveille. Une relecture du pack de localisation par votre comptable avant que la comptabilité ne passe en production. Et un périmètre décidé avant que le travail ne commence, parce que la façon la plus courante de voir un projet déraper est de décider ce qu'il doit faire une fois le travail entamé. La [page des coûts](/fr/cost) met des chiffres sur tout cela et vous laisse les changer.

## Ce que ce guide ne couvre pas

SORlean n'est pas un service hébergé ni une suite finie à laquelle s'adapter : les écrans existent et sont testés, mais on attend de votre intégrateur qu'il façonne ou génère les écrans dont vos collaborateurs ont besoin. Il ne fait pas la paie. Les déclarations TVA, les fichiers SEPA et les factures électroniques sont produits pour que vous les transmettiez plutôt qu'envoyés. La localisation existe pour la Belgique, la France, le Royaume-Uni, le Luxembourg et les Pays-Bas. C'est d'abord une base de données, si bien qu'une organisation qui ne peut ni faire tourner ni acheter un PostgreSQL géré devrait choisir autre chose. Le FIFO est valorisé au coût moyen, il n'y a pas de planification de capacité, les kits ne sont pas éclatés à la vente, et la boutique est livrée avec un parcours de paiement de test plutôt qu'avec un prestataire de paiement. La liste complète est sur la [page des limites](/docs/limitations).

:::faq
### Un socle ouvert, n'est-ce pas juste un développement sur mesure avec une longueur d'avance ?
En un sens, oui : vous finissez propriétaire d'un système façonné pour votre entreprise. La différence, c'est ce que vous n'avez pas eu à construire ni à prouver. Une comptabilité qui s'équilibre, un stock qui se réserve, des permissions qui tiennent pour toutes les applications, un historique de chaque changement : ce sont les parties qui prennent des mois et que les projets sur mesure ratent en premier. Sur un socle, elles sont faites, testées et documentées avant que votre périmètre ne commence.

### Et si le socle ne fait pas quelque chose dont nous avons besoin ?
Alors on le construit, au même endroit et de la même façon que tout le reste, par votre intégrateur ou par un agent de programmation muni des règles du projet. Parce que le socle est ouvert et lisible, « pas encore » est un point de périmètre plutôt qu'une impasse. Si la partie manquante est centrale pour votre entreprise et loin de tout ce que fait un système de référence, un développement sur mesure peut rester la meilleure voie.

### Le logiciel gratuit veut-il dire que personne n'en est responsable ?
Le logiciel est open source et maintenu publiquement ; votre intégrateur est responsable de votre installation, de son hébergement, de ses mises à jour et des parties construites pour vous. ADSYME s'engage à ce que ce travail ne coûte jamais plus par an qu'un employé junior, avec un support de niveau senior. Si vos chemins se séparent, un autre intégrateur peut lire tout ce que le premier a fait.

### En quoi est-ce différent d'une suite qui est elle aussi open source ?
Plusieurs suites sont open source et, pour une entreprise qui entre dans leur modèle, elles sont un bon choix. La différence que revendique SORlean tient à l'endroit où vivent les règles. Dans une suite, les règles vivent dans le code de l'application, si bien qu'une deuxième application ou un agent doit être cru sur parole pour les respecter. Dans SORlean, elles vivent dans la base de données, si bien que rien de ce qui touche aux données ne peut les contourner. Le [guide de décision](/docs/choosing) compare les approches sans nommer de produits.
:::
